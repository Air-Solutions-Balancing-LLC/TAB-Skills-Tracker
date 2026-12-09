-- After the seed files, lists resume names that did not match a person.
SELECT v.name AS unmatched_resume
FROM (VALUES
  ('Adam Freeman'),
  ('Alfredo Salas'),
  ('Andrew Parziale'),
  ('Corey Crockett'),
  ('Corey Sharrow'),
  ('Daniel Lemus'),
  ('Don Beauchesne'),
  ('Dylan Conner'),
  ('Eric Olson'),
  ('Eric Watkins'),
  ('Gary St. Clair'),
  ('James Dupass'),
  ('Jef Tucker'),
  ('Jeremy Wickson'),
  ('Jimmy Anderson'),
  ('Josh Earle'),
  ('Josh Stepnick'),
  ('Kody Collins'),
  ('Kurt Paradis'),
  ('Leonardo Cruz'),
  ('Marco Gaspar'),
  ('Matt O''Brien'),
  ('Nicholas Tyler Smith'),
  ('Phillip Michels'),
  ('Shane Reich'),
  ('Thomas Ryan'),
  ('Tristan Taylor'),
  ('Vinny Fitzpatrick'),
  ('Wayne Hamilton')
) AS v(name)
WHERE NOT EXISTS (
  SELECT 1
  FROM public.app_person_resume_files f
  JOIN public.app_people p ON p.id = f.person_id
  LEFT JOIN public.technicians t ON t.id = p.tech_id
  WHERE regexp_replace(lower(coalesce(nullif(trim(p.full_name), ''), nullif(trim(t.name), ''), '')), '[^a-z0-9]+', '', 'g')
      = regexp_replace(lower(v.name), '[^a-z0-9]+', '', 'g')
);
