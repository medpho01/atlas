-- Stop counting pincodes that are not pincodes.
--
-- Run sql/reports/junk-pincodes.sql first and read it. This script acts on
-- what that report found; it is the "and clean" half, and it is deliberately
-- the smallest thing that works.
--
-- WHAT IT DOES
--
-- Writes one row per (lab, junk pincode) into atlas.lab_pincode_block, which
-- already exists for exactly this: "the mapping says this lab serves this
-- pincode and the console disagrees, so somebody checked and recorded the
-- truth". analytics.mv_lab_pincode_home consults it on every rebuild, so the
-- junk stops being supply at the next refresh.
--
-- WHY THIS AND NOT A BETTER-LOOKING FIX
--
-- The obvious move is to filter junk inside mv_lab_pincode_home itself. That
-- means DROP MATERIALIZED VIEW ... CASCADE on production, which takes every
-- view built on top of it down with it, and they are not all re-created in
-- one file. This writes rows into a table the view already reads. Nothing is
-- dropped, nothing is rebuilt, and undoing it is a DELETE.
--
-- It also does not touch the LabStack database, which is read-only here and
-- is where the actual values live. This stops Atlas reporting them. It does
-- not fix them. Section 3 of the report is the list for the console, and
-- until that is worked the next lab to paste the same list will arrive with
-- the same pincodes.
--
-- WHAT IT DELIBERATELY LEAVES ALONE
--
-- 'stray characters' rows. Lab 361's pincode is Kolkata 700129 with a
-- non-breaking space stuck to it — a real pincode wearing a costume. Blocking
-- it would delete real coverage to tidy up a formatting fault. Those are
-- listed for the console and nothing else.
--
-- Run against production:
--   docker compose exec -T atlas-db psql -U atlas -d atlas -f - < sql/fix-junk-pincodes.sql
--
-- THEN REBUILD. Writing the rows changes nothing on its own — the views hold
-- their old contents until they are rebuilt, and refresh-views.sh does NOT
-- rebuild these: its list stops at mv_public_network_* and the readiness
-- views. The two that read lab_pincode_block are rebuilt in refresh-data.sh
-- phase 4.6, which runs at 3 AM. So either wait for tonight, or run phase
-- 4.6's chain by hand, in this order:
--
--   docker compose exec -T atlas-db psql -U atlas -d atlas <<'SQL'
--   REFRESH MATERIALIZED VIEW analytics.mv_lab_pincode_home;
--   REFRESH MATERIALIZED VIEW analytics.mv_lab_pincode_served;
--   REFRESH MATERIALIZED VIEW analytics.mv_request_state;
--   SELECT atlas.refresh_request_quote();
--   SQL
--
-- On stdin, not psql -c. psql -c runs a multi-statement string as ONE
-- implicit transaction, which breaks this two ways. A failure in the last
-- statement rolls back the three before it, so a refresh that printed
-- REFRESH MATERIALIZED VIEW is undone. And it holds one transaction open
-- across all four, which keeps a postgres_fdw snapshot open on the LabStack
-- replica for the whole run — long enough for the standby to kill the
-- connection with "terminating connection due to conflict with recovery"
-- when WAL replay needs to remove rows that snapshot still sees. That
-- arrives as FATAL, so it is not catchable, and refresh_request_quote()'s
-- own WHEN OTHERS handler never gets a turn.
--
-- From stdin psql is in autocommit, so each statement is its own
-- transaction: each remote snapshot lives only as long as the statement
-- that needs it, and a failure at the end keeps the work before it.
--
-- The order is not cosmetic. mv_lab_pincode_home and mv_lab_pincode_served
-- each consult the block table; mv_request_state reads mv_lab_pincode_home,
-- and refresh_request_quote() reads mv_request_state. Rebuild one out of turn
-- and it is built on the previous contents of the one below it.
-- analytics.v_order_task reads mv_lab_pincode_home too but is a plain view,
-- so it follows on its own.
--
-- To undo:
--   DELETE FROM atlas.lab_pincode_block WHERE reason LIKE 'junk pincode%';

\pset pager off
\set ON_ERROR_STOP on

BEGIN;

CREATE TEMP TABLE valid_p3 ON COMMIT DROP AS
  SELECT DISTINCT left(pincode, 3) AS p3 FROM atlas.pincode_directory;
CREATE UNIQUE INDEX ON valid_p3 (p3);

-- Refuse to run against a directory that cannot support the test. Every
-- decision below is "no pincode in India Post starts with these three
-- digits", which is worthless if India Post is barely loaded.
DO $g$
DECLARE n int;
BEGIN
  SELECT count(*) INTO n FROM valid_p3;
  IF n < 300 THEN
    RAISE EXCEPTION 'Only % sorting districts in atlas.pincode_directory — expected 400+. Refusing to block anything on that basis.', n;
  END IF;
END $g$;

-- The junk, per lab. Same rule as the report, minus the recoverable cases.
CREATE TEMP TABLE to_block ON COMMIT DROP AS
WITH claimed AS (
  SELECT l.id AS lab_id, NULLIF(btrim(l.pincode), '') AS pincode
  FROM src_local."Lab" l
  WHERE NULLIF(btrim(l.pincode), '') IS NOT NULL
  UNION
  SELECT l.id, NULLIF(btrim(p), '')
  FROM src_local."Lab" l
  CROSS JOIN LATERAL unnest(COALESCE(l."pincodesServiced", ARRAY[]::text[])) AS p
  WHERE NULLIF(btrim(p), '') IS NOT NULL
),
scrubbed AS (
  SELECT c.*, regexp_replace(c.pincode, '[^0-9]', '', 'g') AS digits FROM claimed c
)
SELECT s.lab_id, s.pincode,
       CASE
         WHEN s.digits !~ '^[0-9]{6}$' THEN 'junk pincode: not six digits'
         WHEN left(s.digits, 1) = '0'  THEN 'junk pincode: leading zero'
         ELSE 'junk pincode: no sorting district ' || left(s.digits, 3)
       END AS reason
FROM scrubbed s
LEFT JOIN valid_p3 v  ON v.p3  = left(s.pincode, 3)
LEFT JOIN valid_p3 dv ON dv.p3 = left(s.digits, 3)
WHERE (s.pincode !~ '^[0-9]{6}$' OR left(s.pincode, 1) = '0' OR v.p3 IS NULL)
  -- Recoverable formatting, not a wrong number. Left for the console.
  AND NOT (s.pincode <> s.digits AND s.digits ~ '^[1-9][0-9]{5}$' AND dv.p3 IS NOT NULL);

SELECT count(*) AS pairs_to_block, count(DISTINCT pincode) AS distinct_pincodes,
       count(DISTINCT lab_id) AS labs
FROM to_block;

INSERT INTO atlas.lab_pincode_block (lab_id, pincode, reason)
SELECT lab_id, pincode, reason FROM to_block
ON CONFLICT (lab_id, pincode) DO NOTHING;

-- What the block table holds now, by where each row came from.
SELECT COALESCE(split_part(reason, ':', 1), '(no reason)') AS source, count(*)
FROM atlas.lab_pincode_block GROUP BY 1 ORDER BY 2 DESC;

COMMIT;

-- The view still has its old contents until it is rebuilt; this is what the
-- rebuild will remove.
SELECT count(DISTINCT lph.pincode) AS pincodes_leaving_network_reach
FROM analytics.mv_lab_pincode_home lph
JOIN atlas.lab_pincode_block b ON b.lab_id = lph.lab_id AND b.pincode = lph.pincode
WHERE b.reason LIKE 'junk pincode%'
  AND NOT EXISTS (
    SELECT 1 FROM analytics.mv_lab_pincode_home o
     WHERE o.pincode = lph.pincode
       AND NOT EXISTS (SELECT 1 FROM atlas.lab_pincode_block b2
                        WHERE b2.lab_id = o.lab_id AND b2.pincode = o.pincode));
