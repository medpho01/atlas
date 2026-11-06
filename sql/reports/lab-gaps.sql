-- Labs that cannot actually be used: no one to call, or nothing to order.
--
-- Two separate gaps, counted separately and then crossed, because they have
-- different owners. A lab with no contact is an onboarding gap; a lab with no
-- price list is a commercial gap. The labs with both are the ones that exist
-- in the network count and nowhere else.
--
-- What counts as a contact. Four places hold one, and a lab is contactable if
-- any of them is filled:
--   pocs                     jsonb[] of named people — the real contact record
--   labCommunicationMobile   the centre's own number
--   labCommunicationEmail    where reports and orders are sent
--   labCommunicationEmailCCs secondary recipients
--
-- Read the labCommunication* names, NOT labCenterEmail / labCenterMobile /
-- labCenterEmailCCs. The source renamed those fields; src_local still carries
-- the old columns because its tables are created once with CREATE TABLE IF
-- NOT EXISTS ... (LIKE src.X) and never rebuilt, and the nightly refresh
-- builds its column list from src, so the old ones are never written. They
-- exist, they are NULL on every row, and reading them raises no error — a
-- query against them simply reports the whole network as uncontactable.
-- A poc row with a name but no phone and no email is NOT a contact: you cannot
-- reach it. That distinction is counted on its own below, because it is the
-- most common shape of a half-finished onboarding.
--
-- What counts as a test or package. Labs are priced through PackagesOnLab
-- (labId, packageId, labCost) — that row is what makes a package orderable at
-- that lab. Individual tests (Master) hang off packages via _MasterToPackage,
-- so a lab reaches tests only through its packages. There is no lab-to-test
-- table; "no tests mapped" therefore means either no packages at all, or
-- packages that are themselves empty of masters.
--
-- Run against production:
--   docker compose exec -T atlas-db psql -U atlas -d atlas -f - < sql/reports/lab-gaps.sql
-- Reads src_local (the nightly snapshot). Swap src_local for src to read the
-- source live; it is slower and crosses the FDW for every row.

\timing on
\pset pager off

-- ---------------------------------------------------------------------------
-- 0. Orientation guard for _MasterToPackage.
--
-- Prisma names implicit join columns A and B alphabetically by model, so A
-- should be Master and B should be Package. If that is wrong every test count
-- below is wrong, so check it rather than trust it: both numbers must be 0.
-- ---------------------------------------------------------------------------
SELECT
  (SELECT count(*) FROM src_local."_MasterToPackage" m
     LEFT JOIN src_local."Master"  x ON x.id = m."A" WHERE x.id IS NULL) AS orphan_a_should_be_master,
  (SELECT count(*) FROM src_local."_MasterToPackage" m
     LEFT JOIN src_local."Package" p ON p.id = m."B" WHERE p.id IS NULL) AS orphan_b_should_be_package;

-- ---------------------------------------------------------------------------
-- 1. One row per lab, with every gap flagged.
-- ---------------------------------------------------------------------------
DROP TABLE IF EXISTS lab_gap;
CREATE TEMP TABLE lab_gap AS
WITH poc AS (
  SELECT l.id AS lab_id,
         count(*) AS poc_rows,
         -- A poc you can actually reach: a phone or an email, not just a name.
         count(*) FILTER (
           WHERE NULLIF(btrim(COALESCE(p->>'pocMobileNo','')), '') IS NOT NULL
              OR NULLIF(btrim(COALESCE(p->>'pocAltMobileNo','')), '') IS NOT NULL
              OR NULLIF(btrim(COALESCE(p->>'pocEmailID','')), '') IS NOT NULL
         ) AS poc_reachable
  FROM src_local."Lab" l
  CROSS JOIN LATERAL unnest(l.pocs) AS p
  GROUP BY 1
),
pkg AS (
  SELECT "labId" AS lab_id, count(*) AS packages_mapped
  FROM src_local."PackagesOnLab" GROUP BY 1
),
tst AS (
  SELECT pol."labId" AS lab_id, count(DISTINCT m."A") AS tests_mapped
  FROM src_local."PackagesOnLab" pol
  JOIN src_local."_MasterToPackage" m ON m."B" = pol."packageId"
  GROUP BY 1
)
SELECT
  l.id   AS lab_id,
  l."labName" AS lab_name,
  l.city,
  l.state,
  l.active,
  l."centerType"::text AS centre_type,
  l."createdAt" + interval '5:30' AS created_ist,
  COALESCE(poc.poc_rows, 0)       AS poc_rows,
  COALESCE(poc.poc_reachable, 0)  AS poc_reachable,
  NULLIF(btrim(l."labCommunicationMobile"), '') IS NOT NULL AS has_centre_mobile,
  NULLIF(btrim(l."labCommunicationEmail"),  '') IS NOT NULL AS has_centre_email,
  COALESCE(array_length(l."labCommunicationEmailCCs", 1), 0) > 0 AS has_email_ccs,
  COALESCE(pkg.packages_mapped, 0) AS packages_mapped,
  COALESCE(tst.tests_mapped, 0)    AS tests_mapped,
  -- The two headline gaps.
  (COALESCE(poc.poc_reachable, 0) = 0
     AND NULLIF(btrim(l."labCommunicationMobile"), '') IS NULL
     AND NULLIF(btrim(l."labCommunicationEmail"),  '') IS NULL
     AND COALESCE(array_length(l."labCommunicationEmailCCs", 1), 0) = 0) AS no_contact,
  (COALESCE(pkg.packages_mapped, 0) = 0) AS no_packages,
  (COALESCE(tst.tests_mapped, 0)    = 0) AS no_tests
FROM src_local."Lab" l
LEFT JOIN poc ON poc.lab_id = l.id
LEFT JOIN pkg ON pkg.lab_id = l.id
LEFT JOIN tst ON tst.lab_id = l.id;

CREATE INDEX ON lab_gap (no_contact, no_packages);
ANALYZE lab_gap;

-- ---------------------------------------------------------------------------
-- 2. The headline. This is the answer to the question.
-- ---------------------------------------------------------------------------
SELECT
  count(*)                                                        AS labs_total,
  count(*) FILTER (WHERE active)                                  AS active_total,
  count(*) FILTER (WHERE no_contact)                              AS no_contact,
  count(*) FILTER (WHERE no_contact AND active)                   AS no_contact_active,
  count(*) FILTER (WHERE no_packages)                             AS no_packages,
  count(*) FILTER (WHERE no_packages AND active)                  AS no_packages_active,
  count(*) FILTER (WHERE no_tests)                                AS no_tests,
  count(*) FILTER (WHERE no_contact AND no_packages)              AS neither_contact_nor_packages,
  count(*) FILTER (WHERE no_contact AND no_packages AND active)   AS neither_and_active
FROM lab_gap;

-- The four quadrants, so the single number above has a shape.
SELECT
  CASE WHEN no_contact  THEN 'no contact'  ELSE 'contactable' END AS contact,
  CASE WHEN no_packages THEN 'no packages' ELSE 'priced'      END AS catalogue,
  count(*) AS labs,
  count(*) FILTER (WHERE active) AS active
FROM lab_gap
GROUP BY 1, 2
ORDER BY 1, 2;

-- ---------------------------------------------------------------------------
-- 3. Which part of the contact record is missing.
--
-- "No contact" and "no usable contact" are different populations, and the gap
-- between them is labs where someone typed a name and stopped.
-- ---------------------------------------------------------------------------
SELECT
  count(*) FILTER (WHERE poc_rows = 0)                          AS no_poc_record_at_all,
  count(*) FILTER (WHERE poc_rows > 0 AND poc_reachable = 0)    AS poc_named_but_unreachable,
  count(*) FILTER (WHERE poc_reachable > 0)                     AS poc_reachable,
  count(*) FILTER (WHERE has_centre_mobile)                     AS has_centre_mobile,
  count(*) FILTER (WHERE has_centre_email)                      AS has_centre_email,
  count(*) FILTER (WHERE NOT has_centre_mobile
                     AND NOT has_centre_email
                     AND poc_reachable = 0)                     AS unreachable_by_any_route
FROM lab_gap;

-- ---------------------------------------------------------------------------
-- 4. Priced but no tests behind the prices.
--
-- A lab with packages but zero masters is priced against packages that are
-- empty — it looks orderable in the catalogue and is not.
-- ---------------------------------------------------------------------------
SELECT count(*) AS priced_but_no_tests
FROM lab_gap
WHERE packages_mapped > 0 AND tests_mapped = 0;

-- ---------------------------------------------------------------------------
-- 5. Where the dead weight sits, so it can be assigned to someone.
-- ---------------------------------------------------------------------------
SELECT COALESCE(NULLIF(btrim(city), ''), '(no city)') AS city,
       count(*) AS dead_labs,
       count(*) FILTER (WHERE active) AS active
FROM lab_gap
WHERE no_contact AND no_packages
GROUP BY 1
ORDER BY dead_labs DESC, city
LIMIT 25;

-- Age of the gap: a lab onboarded last week is a work in progress, one from
-- last year is not.
SELECT to_char(date_trunc('month', created_ist), 'YYYY-MM') AS created_month,
       count(*) AS dead_labs
FROM lab_gap
WHERE no_contact AND no_packages
GROUP BY 1
ORDER BY 1 DESC
LIMIT 18;

-- ---------------------------------------------------------------------------
-- 6. The working list. Active labs with both gaps, oldest first.
-- ---------------------------------------------------------------------------
SELECT lab_id, lab_name, city, state, centre_type,
       created_ist::date AS created,
       poc_rows, packages_mapped, tests_mapped
FROM lab_gap
WHERE no_contact AND no_packages AND active
ORDER BY created_ist
LIMIT 100;
