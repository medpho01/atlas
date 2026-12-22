-- Did the junk block actually take effect?
--
-- Three numbers, one line. Run it before and after a rebuild, and after the
-- 3 AM run, to see whether the block is in the views or only in the table.
--
--   block_rows          133 once sql/fix-junk-pincodes.sql has been run.
--                       This is the table, and it commits on its own, so it
--                       stays at 133 whether or not any rebuild succeeded.
--   junk_still_in_reach 45 means the views still hold the junk: either no
--                       rebuild has run or it was rolled back. 0 means the
--                       block is live.
--   reach               10,953 before, about 10,908 after.
--
-- Deliberately free of '!' so bash history expansion cannot mangle it, which
-- is also why this is a file rather than a psql -c one-liner:
--   docker compose exec -T atlas-db psql -U atlas -d atlas -f - < sql/reports/junk-pincodes-check.sql

WITH v AS (SELECT DISTINCT left(pincode, 3) AS p3 FROM atlas.pincode_directory)
SELECT
  (SELECT count(*) FROM atlas.lab_pincode_block
    WHERE reason LIKE 'junk pincode%')                   AS block_rows,
  count(DISTINCT lph.pincode)                            AS junk_still_in_reach,
  (SELECT count(DISTINCT pincode)
     FROM analytics.mv_lab_pincode_home)                 AS reach
FROM analytics.mv_lab_pincode_home lph
LEFT JOIN v ON v.p3 = left(lph.pincode, 3)
WHERE NOT (lph.pincode ~ '^[0-9]{6}$')
   OR left(lph.pincode, 1) = '0'
   OR v.p3 IS NULL;
