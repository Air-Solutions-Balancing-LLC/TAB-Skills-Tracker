-- Post-Bootcamp Assessment Report.
-- Identical to the Pre-Bootcamp Assessment Report, for the Post-Bootcamp checklist.
-- Run in Supabase -> SQL Editor. Safe to re-run.
-- Copies the current Pre-Bootcamp tasks into a Post-Bootcamp section (separate ratings).

ALTER TABLE public.technicians
  ADD COLUMN IF NOT EXISTS post_bootcamp_updated_at timestamptz;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.skill_sections WHERE skey = 'post_bootcamp') THEN
    UPDATE public.skill_sections
    SET sort_order = sort_order + 1
    WHERE sort_order > COALESCE((SELECT sort_order FROM public.skill_sections WHERE skey = 'pre_bootcamp'), 2);
  END IF;
END $$;

INSERT INTO public.skill_sections (skey, label, emoji, color, avg_field, sort_order, section_type, checklist_mode)
SELECT
  'post_bootcamp',
  'Post-Bootcamp',
  '📋',
  '#0F6E56',
  NULL,
  COALESCE((SELECT sort_order FROM public.skill_sections WHERE skey = 'pre_bootcamp'), 2) + 1,
  'checklist',
  'rated'
WHERE NOT EXISTS (SELECT 1 FROM public.skill_sections WHERE skey = 'post_bootcamp');

UPDATE public.skill_sections
SET label = 'Post-Bootcamp',
    emoji = '📋',
    color = '#0F6E56',
    avg_field = NULL,
    section_type = 'checklist',
    checklist_mode = 'rated',
    active = true
WHERE skey = 'post_bootcamp';

INSERT INTO public.skills (skill_code, section_id, category, name, sort_order, active)
SELECT 'post_' || sk.skill_code, post.id, sk.category, sk.name, sk.sort_order, true
FROM public.skills sk
JOIN public.skill_sections pre ON pre.id = sk.section_id AND pre.skey = 'pre_bootcamp' AND sk.active
JOIN public.skill_sections post ON post.skey = 'post_bootcamp'
WHERE NOT EXISTS (
  SELECT 1 FROM public.skills existing WHERE existing.skill_code = 'post_' || sk.skill_code
);

UPDATE public.skills dst
SET section_id = post.id,
    category = sk.category,
    name = sk.name,
    sort_order = sk.sort_order,
    active = true
FROM public.skills sk
JOIN public.skill_sections pre ON pre.id = sk.section_id AND pre.skey = 'pre_bootcamp' AND sk.active
JOIN public.skill_sections post ON post.skey = 'post_bootcamp'
WHERE dst.skill_code = 'post_' || sk.skill_code;

UPDATE public.skills sk
SET active = false
WHERE sk.section_id = (SELECT id FROM public.skill_sections WHERE skey = 'post_bootcamp')
  AND sk.skill_code NOT IN (
    SELECT 'post_' || src.skill_code
    FROM public.skills src
    JOIN public.skill_sections pre ON pre.id = src.section_id
    WHERE pre.skey = 'pre_bootcamp'
      AND src.active
  );

-- Stamp the checklist that was actually rated.
CREATE OR REPLACE FUNCTION public.app_checklist_rate(p_token text, p_skill_code text, p_level int)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO public
AS $$
DECLARE
  v_tech_id   bigint := app_session_tech_id(p_token);
  v_code      text := NULLIF(trim(p_skill_code), '');
  v_skey      text;
  v_completed jsonb;
BEGIN
  IF v_tech_id IS NULL THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  IF v_code IS NULL THEN
    RAISE EXCEPTION 'Task code is required';
  END IF;

  IF p_level IS NULL OR p_level < 0 OR p_level > 3 THEN
    RAISE EXCEPTION 'Invalid rating level';
  END IF;

  SELECT sec.skey INTO v_skey
  FROM public.skills sk
  JOIN public.skill_sections sec ON sec.id = sk.section_id
  WHERE sk.skill_code = v_code
    AND sk.active
    AND sec.active
    AND sec.section_type = 'checklist'
    AND sec.checklist_mode = 'rated';

  IF v_skey IS NULL THEN
    RAISE EXCEPTION 'Invalid rated checklist task';
  END IF;

  IF p_level = 0 THEN
    UPDATE public.technicians
    SET checklist_completed = COALESCE(checklist_completed, '{}'::jsonb) - v_code,
        pre_bootcamp_updated_at = CASE WHEN v_skey = 'pre_bootcamp' THEN now() ELSE pre_bootcamp_updated_at END,
        post_bootcamp_updated_at = CASE WHEN v_skey = 'post_bootcamp' THEN now() ELSE post_bootcamp_updated_at END
    WHERE id = v_tech_id AND deleted_at IS NULL
    RETURNING checklist_completed INTO v_completed;
  ELSE
    UPDATE public.technicians
    SET checklist_completed = COALESCE(checklist_completed, '{}'::jsonb) || jsonb_build_object(v_code, p_level),
        pre_bootcamp_updated_at = CASE WHEN v_skey = 'pre_bootcamp' THEN now() ELSE pre_bootcamp_updated_at END,
        post_bootcamp_updated_at = CASE WHEN v_skey = 'post_bootcamp' THEN now() ELSE post_bootcamp_updated_at END
    WHERE id = v_tech_id AND deleted_at IS NULL
    RETURNING checklist_completed INTO v_completed;
  END IF;

  RETURN COALESCE(v_completed, '{}'::jsonb);
END;
$$;

GRANT EXECUTE ON FUNCTION public.app_checklist_rate(text, text, int) TO authenticated;

CREATE OR REPLACE FUNCTION public.app_admin_post_bootcamp_report()
RETURNS json
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO public
AS $$
DECLARE
  v_result json;
  v_total  int;
  v_today  date := (timezone('America/New_York', now()))::date;
BEGIN
  IF NOT app_is_admin() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  SELECT count(*)::int INTO v_total
  FROM public.skills sk
  JOIN public.skill_sections sec ON sec.id = sk.section_id
  WHERE sec.skey = 'post_bootcamp'
    AND sk.active
    AND sec.active;

  SELECT coalesce(json_agg(row_to_json(x) ORDER BY x.name, x.region NULLS LAST), '[]'::json)
  INTO v_result
  FROM (
    SELECT
      t.id AS tech_id,
      t.name,
      t.region,
      t.start_date,
      t.bootcamp_start_date,
      CASE
        WHEN t.start_date IS NULL THEN NULL
        ELSE (v_today - t.start_date::date)::int
      END AS days_employed,
      CASE
        WHEN coalesce(v_total, 0) = 0 THEN 0
        ELSE (
          SELECT round(
            (
              SELECT coalesce(sum(
                CASE
                  WHEN jsonb_typeof(t.checklist_completed -> sk.skill_code) = 'number' THEN
                    CASE (t.checklist_completed ->> sk.skill_code)::int
                      WHEN 1 THEN 35
                      WHEN 2 THEN 90
                      WHEN 3 THEN 100
                      ELSE 0
                    END
                  WHEN (t.checklist_completed ->> sk.skill_code) = 'true' THEN 90
                  ELSE 0
                END
              ), 0)
              FROM public.skills sk
              JOIN public.skill_sections sec ON sec.id = sk.section_id
              WHERE sec.skey = 'post_bootcamp'
                AND sk.active
                AND sec.active
            )::numeric / v_total
          )::int
        )
      END AS progress_pct,
      public.app_last_assessment_date(t.id) AS last_assessment_date,
      (t.post_bootcamp_updated_at AT TIME ZONE 'America/New_York')::date AS last_update_date,
      CASE
        WHEN t.post_bootcamp_updated_at IS NULL THEN NULL
        ELSE (v_today - (t.post_bootcamp_updated_at AT TIME ZONE 'America/New_York')::date)::int
      END AS days_since_update
    FROM public.technicians t
    JOIN public.app_people p ON p.tech_id = t.id AND p.role = 'technician'
    WHERE t.deleted_at IS NULL
      AND jsonb_typeof(t.required_categories) = 'array'
      AND t.required_categories @> '["post_bootcamp"]'::jsonb
  ) x;

  RETURN v_result;
END;
$$;

GRANT EXECUTE ON FUNCTION public.app_admin_post_bootcamp_report() TO authenticated;
