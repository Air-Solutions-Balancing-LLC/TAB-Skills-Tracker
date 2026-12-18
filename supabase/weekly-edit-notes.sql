-- Weekly Evaluations: edit Comment and Next Week's Action Plan on an existing row.
-- Allows Admins, PMs/APMs (including All Regions), and valid share-link sessions.
-- Run in Supabase -> SQL Editor. Safe to re-run.

CREATE OR REPLACE FUNCTION public.app_weekly_edit_notes(
  p_session_token text,
  p_link_token text,
  p_update_id bigint,
  p_comment text,
  p_action_plan text
)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO public
AS $$
DECLARE
  v_region text;
  v_row_region text;
  v_is_admin boolean := false;
  v_comment text := nullif(trim(coalesce(p_comment, '')), '');
  v_plan text := nullif(trim(coalesce(p_action_plan, '')), '');
BEGIN
  BEGIN
    v_is_admin := public.app_is_admin();
  EXCEPTION WHEN OTHERS THEN
    v_is_admin := false;
  END;

  IF nullif(trim(coalesce(p_session_token, '')), '') IS NOT NULL THEN
    v_region := app_weekly_session_region(p_session_token);
  END IF;
  IF v_region IS NULL AND nullif(trim(coalesce(p_link_token, '')), '') IS NOT NULL THEN
    SELECT l.region INTO v_region
    FROM public.weekly_update_links l
    WHERE l.token = trim(p_link_token)
    LIMIT 1;
  END IF;

  IF NOT v_is_admin AND v_region IS NULL THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  SELECT w.region INTO v_row_region
  FROM public.weekly_updates w
  WHERE w.id = p_update_id;

  IF v_row_region IS NULL THEN
    RAISE EXCEPTION 'Update not found';
  END IF;

  IF NOT v_is_admin AND v_region <> 'ALL' AND v_row_region IS DISTINCT FROM v_region THEN
    RAISE EXCEPTION 'Update not found';
  END IF;

  UPDATE public.weekly_updates
  SET comment = v_comment,
      action_plan = v_plan
  WHERE id = p_update_id;

  RETURN app_weekly_payload(v_row_region, true, NULL);
END;
$$;

GRANT EXECUTE ON FUNCTION public.app_weekly_edit_notes(text, text, bigint, text, text) TO anon, authenticated;
