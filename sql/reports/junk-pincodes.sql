-- Pincodes in the network data that are not pincodes.
--
-- 111111, 404040, 434343, 120001. They arrive through the same columns as
-- real coverage and are counted like real coverage: a lab claiming 404040
-- adds one to the network's reach, appears in the panel export with no city
-- beside it, and can be matched to a request that will never be collected.
--
-- WHAT COUNTS AS JUNK
--
-- Three tests, in order of how sure they are:
--
--   0. stray characters          — the digits are a perfectly good pincode,
--                                  something invisible is wrapped around them
--   1. not six digits            — anything the format rules out
--   2. leading zero              — no Indian pincode begins with 0
--   3. unknown sorting district  — the first three digits match no pincode
--                                  in atlas.pincode_directory
--
-- Test 0 earns its place. Lab 361 carries '700129' followed by U+00A0, a
-- non-breaking space, which btrim() and TRIM() both leave alone because
-- neither counts it as whitespace. Kolkata 700129 is real, but that value
-- matches nothing: not the directory, not mv_pincode_city, not the same
-- pincode on any other lab. It enters the coverage views as a pincode of its
-- own, inflates the reach by one, and reports no city. Nothing about it looks
-- wrong on screen. These are recoverable and should not be deleted — the fix
-- is to retype the field, not to clear it.
--
-- The third test is deliberately on the PREFIX and not the pincode itself.
-- The India Post file is incomplete at pincode level — it has no row for
-- 560052, which is Bengaluru, nor for 122022, which is Gurugram — so an
-- exact-match test would condemn hundreds of real places. The first three
-- digits are the sorting district, there are only a few hundred of them, and
-- a file with 19,300 pincodes spread across them covers every district that
-- exists. A prefix with no pincode at all behind it is not a district.
--
-- This is empirical rather than a hand-written table of valid ranges, so it
-- stays correct when India Post opens a new district and the CSV is updated.
-- It is also the weakest of the three: it catches 120001 (no 120 district)
-- but not a typo that lands inside a real district, like 560052 typed as
-- 560053. Nothing here can catch those; they need someone who knows the lab.
--
-- WHAT TO DO WITH THE OUTPUT
--
-- Section 3 is the working list: lab, pincode, and which field carries it.
-- Atlas cannot fix these — the LabStack database is read-only here — so they
-- are fixed in the console, against the lab record itself.
--
-- Run against production:
--   docker compose exec -T atlas-db psql -U atlas -d atlas -f - < sql/reports/junk-pincodes.sql

\pset pager off

-- ---------------------------------------------------------------------------
-- 0. Sanity check on the rule before trusting anything it says.
--
-- If the directory somehow holds few prefixes, every test below turns into a
-- false positive factory. A healthy number here is several hundred.
-- ---------------------------------------------------------------------------
SELECT count(DISTINCT left(pincode, 3)) AS sorting_districts_known,
       count(*)                         AS directory_pincodes
FROM atlas.pincode_directory;

DROP TABLE IF EXISTS valid_p3;
CREATE TEMP TABLE valid_p3 AS
  SELECT DISTINCT left(pincode, 3) AS p3 FROM atlas.pincode_directory;
CREATE UNIQUE INDEX ON valid_p3 (p3);

-- Every pincode the lab network claims, with where it came from.
DROP TABLE IF EXISTS claimed;
CREATE TEMP TABLE claimed AS
SELECT l.id AS lab_id, l."labName" AS lab_name, l.city, l.active,
       NULLIF(btrim(l.pincode), '') AS pincode,
       'Lab.pincode'::text AS field
FROM src_local."Lab" l
WHERE NULLIF(btrim(l.pincode), '') IS NOT NULL
UNION ALL
SELECT l.id, l."labName", l.city, l.active,
       NULLIF(btrim(p), ''), 'Lab.pincodesServiced'
FROM src_local."Lab" l
CROSS JOIN LATERAL unnest(COALESCE(l."pincodesServiced", ARRAY[]::text[])) AS p
WHERE NULLIF(btrim(p), '') IS NOT NULL;

DROP TABLE IF EXISTS junk;
CREATE TEMP TABLE junk AS
WITH scrubbed AS (
  SELECT c.*, regexp_replace(c.pincode, '[^0-9]', '', 'g') AS digits
  FROM claimed c
)
SELECT s.lab_id, s.lab_name, s.city, s.active, s.pincode, s.field, s.digits,
       CASE
         -- Checked first: a value whose digits are a real pincode is a
         -- formatting fault, not a wrong number, and says something different
         -- to whoever fixes it.
         WHEN s.pincode <> s.digits
          AND s.digits ~ '^[1-9][0-9]{5}$'
          AND dv.p3 IS NOT NULL                     THEN 'stray characters'
         WHEN s.digits !~ '^[0-9]{6}$'              THEN 'not six digits'
         WHEN left(s.digits, 1) = '0'               THEN 'leading zero'
         ELSE 'unknown sorting district'
       END AS why
FROM scrubbed s
LEFT JOIN valid_p3 v  ON v.p3  = left(s.pincode, 3)
LEFT JOIN valid_p3 dv ON dv.p3 = left(s.digits, 3)
WHERE s.pincode !~ '^[0-9]{6}$'
   OR left(s.pincode, 1) = '0'
   OR v.p3 IS NULL;

CREATE INDEX ON junk (lab_id);
ANALYZE junk;

-- ---------------------------------------------------------------------------
-- 1. The size of it.
-- ---------------------------------------------------------------------------
SELECT
  (SELECT count(*) FROM claimed)                     AS claimed_rows,
  (SELECT count(DISTINCT pincode) FROM claimed)      AS claimed_pincodes,
  (SELECT count(*) FROM junk)                        AS junk_rows,
  (SELECT count(DISTINCT pincode) FROM junk)         AS junk_pincodes,
  (SELECT count(DISTINCT lab_id) FROM junk)          AS labs_affected,
  (SELECT count(DISTINCT lab_id) FROM junk WHERE active) AS active_labs_affected;

-- Which test caught them, and through which field.
SELECT why, field, count(*) AS rows, count(DISTINCT pincode) AS pincodes
FROM junk GROUP BY 1, 2 ORDER BY rows DESC;

-- ---------------------------------------------------------------------------
-- 2. The junk itself, commonest first.
--
-- A pincode claimed by one lab is one lab's typo. A pincode claimed by
-- fifteen is a value somebody pastes in when they do not know the answer,
-- and that is worth fixing at the form rather than row by row.
-- ---------------------------------------------------------------------------
SELECT pincode, why,
       count(*) AS claim_rows,
       count(DISTINCT lab_id) AS labs,
       string_agg(DISTINCT lab_name, '; ' ORDER BY lab_name) FILTER (WHERE true) AS claimed_by
FROM junk
GROUP BY 1, 2
ORDER BY labs DESC, claim_rows DESC, pincode
LIMIT 60;

-- ---------------------------------------------------------------------------
-- 3. The working list: one row per thing to correct in the console.
-- ---------------------------------------------------------------------------
-- `digits` is what the value should probably be when `why` is 'stray
-- characters', and is shown for the rest so a reader can judge the typo.
SELECT lab_id, lab_name, city, active, field,
       '[' || pincode || ']' AS stored_value, digits AS digits_only, why
FROM junk
ORDER BY (why = 'stray characters') DESC, active DESC, lab_name, field, pincode
LIMIT 500;

-- ---------------------------------------------------------------------------
-- 4. What it is costing the coverage numbers.
--
-- Only pincodes that reach mv_lab_pincode_home count — a junk value on an
-- inactive lab, or one already blocked by hand, never became supply.
-- ---------------------------------------------------------------------------
SELECT
  (SELECT count(DISTINCT pincode) FROM analytics.mv_lab_pincode_home)   AS network_reach_now,
  (SELECT count(DISTINCT lph.pincode)
     FROM analytics.mv_lab_pincode_home lph
     LEFT JOIN valid_p3 v ON v.p3 = left(lph.pincode, 3)
    WHERE lph.pincode !~ '^[0-9]{6}$'
       OR left(lph.pincode, 1) = '0'
       OR v.p3 IS NULL)                                                 AS junk_in_reach,
  (SELECT count(*)
     FROM analytics.mv_lab_pincode_home lph
     LEFT JOIN valid_p3 v ON v.p3 = left(lph.pincode, 3)
    WHERE lph.pincode !~ '^[0-9]{6}$'
       OR left(lph.pincode, 1) = '0'
       OR v.p3 IS NULL)                                                 AS junk_lab_pincode_pairs;

-- ---------------------------------------------------------------------------
-- 5. The same question of the other networks, counted but not listed.
--
-- Providers and customer profiles carry pincodes too. Customer-entered ones
-- have a different owner and a different fix, so they are reported apart
-- rather than mixed into the lab list above.
-- ---------------------------------------------------------------------------
DROP TABLE IF EXISTS other_junk;
CREATE TEMP TABLE other_junk (source text, rows bigint, junk_rows bigint, junk_pincodes bigint);

DO $o$
DECLARE t text; q text;
BEGIN
  FOREACH t IN ARRAY ARRAY['Provider', 'Profile', 'Pharmacy'] LOOP
    IF to_regclass(format('src_local.%I', t)) IS NULL THEN
      INSERT INTO other_junk VALUES (t || ' (not in this environment)', NULL, NULL, NULL);
      CONTINUE;
    END IF;
    q := format($f$
      INSERT INTO other_junk
      SELECT %L, count(*) FILTER (WHERE p IS NOT NULL),
             count(*) FILTER (WHERE p IS NOT NULL AND bad),
             count(DISTINCT p) FILTER (WHERE p IS NOT NULL AND bad)
      FROM (
        SELECT NULLIF(btrim(pincode), '') AS p,
               (NULLIF(btrim(pincode), '') !~ '^[0-9]{6}$'
                OR left(NULLIF(btrim(pincode), ''), 1) = '0'
                OR NOT EXISTS (SELECT 1 FROM valid_p3 v
                                WHERE v.p3 = left(NULLIF(btrim(pincode), ''), 3))) AS bad
        FROM src_local.%I
      ) z$f$, t, t);
    EXECUTE q;
  END LOOP;
END $o$;

SELECT * FROM other_junk ORDER BY 1;

-- ---------------------------------------------------------------------------
-- 6. Did you mean?
--
-- Section 3 says a value is wrong. This says what it probably should be, which
-- is the difference between a list someone can work and a list someone files.
--
-- For each junk pincode, the pincodes in the directory one digit away from it,
-- with their cities. 253153 on RAPID DIAGNOSTICS - Rudrapur comes back as
-- 263153 Udham Singh Nagar, which is Rudrapur: the lab's own pincode, off by
-- one digit, and the city already on the lab record confirms it.
--
-- Six positions by ten digits is sixty candidates per pincode, matched against
-- an indexed column, so it is cheap. These are suggestions: compare the city to
-- the lab's own before changing anything, and prefer the ones with a single
-- neighbour, where there is nothing to choose between. A junk pincode with no
-- neighbour is not a worse typo, it just is not a one-digit one.
-- ---------------------------------------------------------------------------
WITH dir AS (
  SELECT pincode, min(city) AS city, min(state) AS state
  FROM atlas.pincode_directory GROUP BY 1
),
junk_pins AS (
  SELECT pincode, string_agg(DISTINCT lab_name, '; ' ORDER BY lab_name) AS on_labs
  FROM junk WHERE pincode ~ '^[0-9]{6}$' GROUP BY 1
)
SELECT j.pincode AS junk_pincode, n.neighbours, n.did_you_mean,
       left(j.on_labs, 60) AS on_labs
FROM junk_pins j
CROSS JOIN LATERAL (
  SELECT count(*) AS neighbours,
         string_agg(t.txt, '  |  ') FILTER (WHERE t.rn <= 3) AS did_you_mean
  FROM (
    SELECT dir.pincode || ' ' || dir.city AS txt,
           row_number() OVER (ORDER BY dir.pincode) AS rn
    FROM generate_series(1, 6) AS pos
    CROSS JOIN (SELECT unnest(ARRAY['0','1','2','3','4','5','6','7','8','9']) AS ch) d
    JOIN dir ON dir.pincode = overlay(j.pincode placing d.ch from pos for 1)
    WHERE dir.pincode <> j.pincode
  ) t
) n
WHERE n.neighbours > 0
ORDER BY n.neighbours, j.pincode
LIMIT 60;
