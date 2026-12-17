-- Lead techs get the same PM dashboard as a project manager, limited to
-- regions where their name is saved on a technician's Lead Tech field.
-- Run in the Supabase SQL Editor after supabase/access-check.sql and azure-login.sql.
-- Safe to re-run.

CREATE OR REPLACE FUNCTION public.app_norm_name(p_text text)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT trim(regexp_replace(lower(coalesce(p_text, '')), '[^a-z0-9]+', ' ', 'g'));
$$;

CREATE OR REPLACE FUNCTION public.app_lead_regions()
RETURNS text[]
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO public
AS $$
  WITH me AS (
    SELECT public.app_norm_name(t.name) AS n
    FROM public.technicians t
    WHERE t.deleted_at IS NULL
      AND t.email IS NOT NULL
      AND lower(trim(t.email)) = public.app_current_email()
      AND public.app_norm_name(t.name) <> ''
    UNION
    SELECT public.app_norm_name(p.full_name) AS n
    FROM public.app_people p
    WHERE p.email = public.app_current_email()
      AND public.app_norm_name(p.full_name) <> ''
  )
  SELECT coalesce((
    SELECT array_agg(DISTINCT other.region ORDER BY other.region)
    FROM public.technicians other
    JOIN me ON public.app_norm_name(other.lead_tech) = me.n
    WHERE other.deleted_at IS NULL
      AND other.region IS NOT NULL
      AND btrim(other.region) <> ''
  ), ARRAY[]::text[]);
$$;

CREATE OR REPLACE FUNCTION public.app_access_status()
RETURNS json
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO public
AS $$
DECLARE
  v_email    text := app_current_email();
  v_role     text;
  v_can_tech boolean;
  v_regions  text[];
  v_is_lead  boolean;
BEGIN
  IF v_email IS NULL OR NOT app_allowed_email(v_email) THEN
    RETURN json_build_object(
      'has_access', false,
      'registry_role', null,
      'can_tech_login', false,
      'is_lead_tech', false,
      'lead_regions', '[]'::json
    );
  END IF;

  SELECT p.role
  INTO v_role
  FROM public.app_people p
  WHERE p.email = v_email
  ORDER BY CASE p.role WHEN 'admin' THEN 1 WHEN 'pm' THEN 2 ELSE 3 END
  LIMIT 1;

  SELECT EXISTS (
    SELECT 1
    FROM public.technicians t
    WHERE t.email IS NOT NULL
      AND lower(trim(t.email)) = v_email
      AND t.deleted_at IS NULL
  ) INTO v_can_tech;

  v_regions := public.app_lead_regions();
  v_is_lead := coalesce(array_length(v_regions, 1), 0) > 0;

  RETURN json_build_object(
    'has_access', (v_role IN ('admin', 'pm') OR v_can_tech),
    'registry_role', v_role,
    'can_tech_login', v_can_tech,
    'is_lead_tech', v_is_lead,
    'lead_regions', to_json(v_regions)
  );
END;
$$;

-- Admins and PMs can still open any region. A lead tech can open only a region
-- where technicians list them as Lead Tech.
CREATE OR REPLACE FUNCTION public.app_pm_azure_login(p_region text)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO public, extensions
AS $$
DECLARE
  v_email text := app_current_email();
  v_role  text;
  v_token text;
BEGIN
  IF v_email IS NULL OR NOT app_allowed_email(v_email) THEN
    RETURN NULL;
  END IF;

  IF p_region IS NULL OR btrim(p_region) = '' THEN
    RETURN NULL;
  END IF;

  SELECT p.role
  INTO v_role
  FROM public.app_people p
  WHERE p.email = v_email
  ORDER BY CASE p.role WHEN 'admin' THEN 1 WHEN 'pm' THEN 2 ELSE 3 END
  LIMIT 1;

  IF v_role IN ('admin', 'pm') THEN
    NULL;
  ELSIF p_region <> 'ALL' AND p_region = ANY (public.app_lead_regions()) THEN
    NULL;
  ELSE
    RETURN NULL;
  END IF;

  v_token := encode(gen_random_bytes(32), 'hex');

  INSERT INTO sessions (token, role, region, tech_id, expires_at)
  VALUES (v_token, 'pm', p_region, NULL, now() + interval '12 hours');

  RETURN v_token;
END;
$$;

GRANT EXECUTE ON FUNCTION public.app_norm_name(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.app_lead_regions() TO authenticated;
GRANT EXECUTE ON FUNCTION public.app_access_status() TO authenticated;
GRANT EXECUTE ON FUNCTION public.app_pm_azure_login(text) TO authenticated;
