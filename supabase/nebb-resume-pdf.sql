-- Resume PDFs on the NEBB Certified report.
-- Run in Supabase -> SQL Editor (safe to re-run).
-- View/Download in the app appends the person's NEBB certificate when one is stored.

CREATE TABLE IF NOT EXISTS public.app_person_resume_files (
  person_id       bigint PRIMARY KEY REFERENCES public.app_people(id) ON DELETE CASCADE,
  file_name       text NOT NULL,
  mime_type       text NOT NULL DEFAULT 'application/pdf',
  content_base64  text NOT NULL,
  updated_at      timestamptz NOT NULL DEFAULT now()
);

CREATE OR REPLACE FUNCTION public.app_admin_save_resume_pdf(
  p_person_id bigint,
  p_file_name text,
  p_content_base64 text,
  p_token text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO public
AS $$
BEGIN
  IF NOT app_is_admin() AND NOT app_pm_can_manage_nebb_person(p_person_id, p_token) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  IF p_person_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.app_people WHERE id = p_person_id) THEN
    RAISE EXCEPTION 'Person not found';
  END IF;
  IF p_content_base64 IS NULL OR trim(p_content_base64) = '' THEN
    RAISE EXCEPTION 'PDF content is required';
  END IF;
  IF length(p_content_base64) > 12000000 THEN
    RAISE EXCEPTION 'PDF is too large';
  END IF;
  IF lower(coalesce(p_file_name,'')) !~ '\.pdf$' THEN
    RAISE EXCEPTION 'Only PDF files are allowed';
  END IF;
  IF left(regexp_replace(trim(p_content_base64), '\s', '', 'g'), 5) NOT IN ('JVBER') THEN
    RAISE EXCEPTION 'Only valid PDF files are allowed';
  END IF;

  INSERT INTO public.app_person_resume_files (person_id, file_name, mime_type, content_base64, updated_at)
  VALUES (
    p_person_id,
    COALESCE(NULLIF(trim(p_file_name), ''), 'resume.pdf'),
    'application/pdf',
    p_content_base64,
    now()
  )
  ON CONFLICT (person_id) DO UPDATE
    SET file_name      = EXCLUDED.file_name,
        mime_type      = EXCLUDED.mime_type,
        content_base64 = EXCLUDED.content_base64,
        updated_at     = now();
END;
$$;

CREATE OR REPLACE FUNCTION public.app_admin_get_resume_pdf(
  p_person_id bigint,
  p_token text DEFAULT NULL
)
RETURNS json
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO public
AS $$
DECLARE
  v_result json;
BEGIN
  IF NOT app_is_admin() AND NOT app_pm_can_manage_nebb_person(p_person_id, p_token) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  SELECT row_to_json(x)
  INTO v_result
  FROM (
    SELECT
      f.person_id,
      f.file_name,
      f.mime_type,
      f.content_base64,
      f.updated_at
    FROM public.app_person_resume_files f
    WHERE f.person_id = p_person_id
  ) x;

  RETURN COALESCE(v_result, '{}'::json);
END;
$$;

CREATE OR REPLACE FUNCTION public.app_admin_nebb_certified_report()
RETURNS json
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO public
AS $$
DECLARE
  v_result json;
BEGIN
  IF NOT app_is_admin() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  SELECT coalesce(json_agg(row_to_json(x) ORDER BY x.name, x.region NULLS LAST), '[]'::json)
  INTO v_result
  FROM (
    SELECT
      p.id AS person_id,
      coalesce(p.full_name, t.name, p.email) AS name,
      p.role,
      coalesce(CASE WHEN p.role='technician' THEN t.region ELSE p.region END, '') AS region,
      CASE
        WHEN p.role='technician' THEN t.nebb_status
        ELSE p.nebb_status
      END AS nebb_status,
      CASE
        WHEN p.role='technician' THEN t.cert_expires_on
        ELSE p.cert_expires_on
      END AS cert_expires_on,
      CASE
        WHEN p.role='technician' THEN coalesce(t.cecs_complete,false)
        ELSE coalesce(p.cecs_complete,false)
      END AS cecs_complete,
      CASE
        WHEN p.role='technician' THEN coalesce(t.nebb_site_updated,false)
        ELSE coalesce(p.nebb_site_updated,false)
      END AS nebb_site_updated,
      CASE
        WHEN (CASE WHEN p.role='technician' THEN t.cert_expires_on ELSE p.cert_expires_on END) IS NULL THEN NULL
        ELSE ((CASE WHEN p.role='technician' THEN t.cert_expires_on ELSE p.cert_expires_on END) - current_date)::int
      END AS days_until_expiry,
      EXISTS (
        SELECT 1 FROM public.app_person_cert_files f
        WHERE f.person_id = p.id
      ) AS has_cert_file,
      EXISTS (
        SELECT 1 FROM public.app_person_resume_files r
        WHERE r.person_id = p.id
      ) AS has_resume_file
    FROM public.app_people p
    LEFT JOIN public.technicians t ON t.id = p.tech_id
    WHERE (p.role <> 'technician' OR t.deleted_at IS NULL)
      AND (
        lower(coalesce(CASE WHEN p.role='technician' THEN t.nebb_status ELSE p.nebb_status END,'')) LIKE '%cp%'
        OR lower(coalesce(CASE WHEN p.role='technician' THEN t.nebb_status ELSE p.nebb_status END,'')) LIKE '%ct%'
      )
  ) x;

  RETURN v_result;
END;
$$;

CREATE OR REPLACE FUNCTION public.app_pm_nebb_certified_report(p_token text)
RETURNS json
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO public
AS $$
DECLARE
  v_region text := app_pm_session_region(p_token);
  v_result json;
BEGIN
  IF v_region IS NULL THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  SELECT coalesce(json_agg(row_to_json(x) ORDER BY x.name, x.region NULLS LAST), '[]'::json)
  INTO v_result
  FROM (
    SELECT
      p.id AS person_id,
      coalesce(p.full_name, t.name, p.email) AS name,
      p.role,
      coalesce(CASE WHEN p.role='technician' THEN t.region ELSE p.region END, '') AS region,
      CASE
        WHEN p.role='technician' THEN t.nebb_status
        ELSE p.nebb_status
      END AS nebb_status,
      CASE
        WHEN p.role='technician' THEN t.cert_expires_on
        ELSE p.cert_expires_on
      END AS cert_expires_on,
      CASE
        WHEN p.role='technician' THEN coalesce(t.cecs_complete,false)
        ELSE coalesce(p.cecs_complete,false)
      END AS cecs_complete,
      CASE
        WHEN p.role='technician' THEN coalesce(t.nebb_site_updated,false)
        ELSE coalesce(p.nebb_site_updated,false)
      END AS nebb_site_updated,
      CASE
        WHEN (CASE WHEN p.role='technician' THEN t.cert_expires_on ELSE p.cert_expires_on END) IS NULL THEN NULL
        ELSE ((CASE WHEN p.role='technician' THEN t.cert_expires_on ELSE p.cert_expires_on END) - current_date)::int
      END AS days_until_expiry,
      EXISTS (
        SELECT 1 FROM public.app_person_cert_files f
        WHERE f.person_id = p.id
      ) AS has_cert_file,
      EXISTS (
        SELECT 1 FROM public.app_person_resume_files r
        WHERE r.person_id = p.id
      ) AS has_resume_file
    FROM public.app_people p
    LEFT JOIN public.technicians t ON t.id = p.tech_id
    WHERE (p.role <> 'technician' OR t.deleted_at IS NULL)
      AND (
        lower(coalesce(CASE WHEN p.role='technician' THEN t.nebb_status ELSE p.nebb_status END,'')) LIKE '%cp%'
        OR lower(coalesce(CASE WHEN p.role='technician' THEN t.nebb_status ELSE p.nebb_status END,'')) LIKE '%ct%'
      )
      AND (
        v_region = 'ALL'
        OR coalesce(CASE WHEN p.role='technician' THEN t.region ELSE p.region END, '') = v_region
      )
  ) x;

  RETURN v_result;
END;
$$;

GRANT EXECUTE ON FUNCTION public.app_admin_save_resume_pdf(bigint, text, text, text) TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.app_admin_get_resume_pdf(bigint, text) TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.app_admin_nebb_certified_report() TO authenticated;
GRANT EXECUTE ON FUNCTION public.app_pm_nebb_certified_report(text) TO anon, authenticated;
