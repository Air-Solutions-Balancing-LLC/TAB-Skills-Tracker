-- Merge a Note to Tech or Tech Comment into Training Goals.
-- The goal start date becomes the day that note or comment was added.
-- The note or comment stays where it is.
-- Run in the Supabase SQL Editor. Safe to re-run.

CREATE OR REPLACE FUNCTION public.app_merge_into_training_goal(
  p_tech_id bigint,
  p_kind text,
  p_entry_id bigint,
  p_token text DEFAULT NULL
)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO public
AS $$
DECLARE
  v_body text;
  v_created timestamptz;
  v_added date;
  v_existing text;
  v_piece text;
  v_merged text;
  v_end date;
BEGIN
  IF p_tech_id IS NULL OR p_entry_id IS NULL THEN
    RAISE EXCEPTION 'missing_entry';
  END IF;

  IF NOT public.app_can_edit_tech_notes(p_tech_id, p_token) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  IF p_kind = 'note' THEN
    SELECT e.body, e.created_at
      INTO v_body, v_created
    FROM public.tech_note_entries e
    WHERE e.id = p_entry_id
      AND e.tech_id = p_tech_id
      AND e.deleted_at IS NULL;
  ELSIF p_kind = 'comment' THEN
    SELECT e.body, e.created_at
      INTO v_body, v_created
    FROM public.tech_comment_entries e
    WHERE e.id = p_entry_id
      AND e.tech_id = p_tech_id
      AND e.deleted_at IS NULL;
  ELSE
    RAISE EXCEPTION 'bad_kind';
  END IF;

  v_piece := nullif(trim(coalesce(v_body, '')), '');
  IF v_piece IS NULL OR v_created IS NULL THEN
    RAISE EXCEPTION 'not_found';
  END IF;

  -- Same calendar day shown on the note ("Last note · …"), which uses the UTC date.
  v_added := (v_created AT TIME ZONE 'UTC')::date;

  SELECT nullif(trim(coalesce(t.training_focus, '')), ''), t.training_goal_end
    INTO v_existing, v_end
  FROM public.technicians t
  WHERE t.id = p_tech_id
    AND t.deleted_at IS NULL;

  IF v_existing IS NULL THEN
    v_merged := v_piece;
  ELSIF v_existing = v_piece
     OR position(E'\n\n' || v_piece IN E'\n\n' || v_existing) > 0 THEN
    v_merged := v_existing;
  ELSE
    v_merged := v_existing || E'\n\n' || v_piece;
  END IF;

  IF length(v_merged) > 2000 THEN
    RAISE EXCEPTION 'Training goal is too long to add this text.';
  END IF;

  UPDATE public.technicians
     SET training_focus = v_merged,
         training_goal_start = v_added
   WHERE id = p_tech_id
     AND deleted_at IS NULL;

  RETURN json_build_object(
    'ok', true,
    'training_focus', v_merged,
    'training_goal_start', v_added,
    'training_goal_end', v_end
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.app_merge_into_training_goal(bigint, text, bigint, text) TO anon, authenticated;
