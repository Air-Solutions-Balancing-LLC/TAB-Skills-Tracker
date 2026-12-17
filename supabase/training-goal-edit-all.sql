-- Allow technicians, PMs, and admins to edit Training Goals
-- (goal text, start date, and target date) for a technician they can access.
-- Uses the same access check as Notes to Tech / Tech Comments.
-- Run in the Supabase SQL Editor. Safe to re-run.

CREATE OR REPLACE FUNCTION public.app_save_training_focus(
  p_tech_id bigint,
  p_focus text DEFAULT NULL,
  p_goal_start text DEFAULT NULL,
  p_goal_end text DEFAULT NULL,
  p_token text DEFAULT NULL
)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO public
AS $$
DECLARE
  v_focus text := nullif(trim(coalesce(p_focus, '')), '');
  v_start date;
  v_end date;
BEGIN
  IF p_tech_id IS NULL THEN
    RAISE EXCEPTION 'missing_tech';
  END IF;

  IF NOT public.app_can_edit_tech_notes(p_tech_id, p_token) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.technicians t
    WHERE t.id = p_tech_id
      AND t.deleted_at IS NULL
  ) THEN
    RAISE EXCEPTION 'not_found';
  END IF;

  v_start := CASE
    WHEN p_goal_start IS NULL OR trim(p_goal_start) = '' THEN NULL
    ELSE p_goal_start::date
  END;
  v_end := CASE
    WHEN p_goal_end IS NULL OR trim(p_goal_end) = '' THEN NULL
    ELSE p_goal_end::date
  END;

  UPDATE public.technicians
     SET training_focus = v_focus,
         training_goal_start = v_start,
         training_goal_end = v_end
   WHERE id = p_tech_id
     AND deleted_at IS NULL;

  RETURN json_build_object(
    'ok', true,
    'training_focus', v_focus,
    'training_goal_start', v_start,
    'training_goal_end', v_end
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.app_save_training_focus(bigint, text, text, text, text) TO anon, authenticated;
