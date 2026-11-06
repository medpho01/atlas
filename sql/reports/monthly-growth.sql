-- ===========================================================================
-- monthly-growth.sql — the seven network tracks, grown over one month.
--
-- Reads only. Nothing here writes to the source database.
--
-- Set the month at the top. Bounds are IST: every "createdAt" in the source is
-- `timestamp without time zone` holding UTC, so without the +5:30 the last five
-- and a half hours of the month fall into the next one.
--
-- Tracks 4 (Pharma) and 5 (Dental) are deliberately left as placeholders —
-- the source has one pharmacy row and five dental providers, which is not a
-- network. They print their raw count so the placeholder is at least anchored.
--
-- Radius logic: a lab's point is its own latitude/longitude when that agrees
-- with its own pincode (within 25km, per atlas.geo_agrees), and the pincode
-- centroid otherwise — the source contradicts itself often enough that the
-- pincode has to be able to win. Pincodes "served" are every pincode in
-- atlas.pincode_directory inside the radius; the bbox prefilter is what keeps
-- it off a full cross join.
-- ===========================================================================

\set m_start '2026-10-01'
\set m_end   '2026-11-01'
\pset footer off
\timing off

\echo ''
\echo '############ MONTH ############'
SELECT :'m_start'::date AS month_start, (:'m_end'::date - 1) AS month_end;

-- ---------------------------------------------------------------------------
-- Shared: where every lab is, and how we know.
-- ---------------------------------------------------------------------------
DROP TABLE IF EXISTS lab_point;
CREATE TEMP TABLE lab_point AS
SELECT l.id AS lab_id,
       l."labName" AS lab_name,
       l.city,
       l.pincode,
       l.active,
       l."createdAt" + interval '5:30' AS created_ist,
       CASE WHEN atlas.geo_agrees(l.latitude, l.longitude, pd.latitude, pd.longitude)
            THEN l.latitude ELSE pd.latitude END AS lat,
       CASE WHEN atlas.geo_agrees(l.latitude, l.longitude, pd.latitude, pd.longitude)
            THEN l.longitude ELSE pd.longitude END AS lon,
       CASE WHEN atlas.geo_agrees(l.latitude, l.longitude, pd.latitude, pd.longitude)
            THEN 'own' WHEN pd.latitude IS NOT NULL THEN 'pincode' ELSE 'none' END AS geo_source
FROM src_local."Lab" l
LEFT JOIN atlas.pincode_directory pd ON pd.pincode = NULLIF(btrim(l.pincode), '');
CREATE INDEX ON lab_point (lab_id);

-- ===========================================================================
-- 1. JUST-IN-TIME NETWORK
--
--    A lab is new to the network this month if either thing happened: its
--    row was created, or a request reached it for the first time. The union,
--    not the intersection.
--
--    Both routes are real onboarding and neither contains the other. A lab
--    created in October that has not been given work yet is capacity added;
--    a lab created in June that first received a request in October is a
--    relationship that only started in October, and nothing about the June
--    row says so. Taking only the first route misses 10 labs, only the
--    second misses 53, and the intersection — which is what "created in
--    October AND first order in October" literally asks for — misses 63.
--
--    The route column keeps the three apart, because they are not equally
--    good news and a single total hides which kind of growth it was.
--
--    The placeholder lab is excluded: an order parked there has no lab yet.
--
--    Request-born means Request.convertedOrderId. Order.requestId looks like
--    the better link and is NULL on all 90,356 orders in production, so it
--    is not one.
-- ===========================================================================
DROP TABLE IF EXISTS jit_lab;
CREATE TEMP TABLE jit_lab AS
WITH first_work AS (
  SELECT lab_id, min(order_created_at) AS first_order_at, count(*) AS orders_ever
  FROM analytics.v_request_order
  WHERE lab_id IS NOT NULL AND NOT on_placeholder
  GROUP BY 1
)
SELECT lp.lab_id,
       fw.first_order_at,
       COALESCE(fw.orders_ever, 0) AS orders_ever,
       lp.lab_name, lp.city, lp.pincode, lp.active, lp.lat, lp.lon, lp.geo_source,
       lp.created_ist,
       (lp.created_ist >= :'m_start'::date
        AND lp.created_ist < :'m_end'::date) AS created_this_month,
       (fw.first_order_at >= :'m_start'::date
        AND fw.first_order_at < :'m_end'::date) AS first_work_this_month,
       CASE
         WHEN lp.created_ist >= :'m_start'::date AND lp.created_ist < :'m_end'::date
          AND fw.first_order_at >= :'m_start'::date AND fw.first_order_at < :'m_end'::date
           THEN 'created and first work'
         -- Not "no work yet": a lab created inside the month whose first
         -- request arrived after it is working, just not within the window.
         -- Reporting those as idle understated October's working count by
         -- six labs and forty-six orders.
         WHEN lp.created_ist >= :'m_start'::date AND lp.created_ist < :'m_end'::date
          AND fw.first_order_at IS NOT NULL
           THEN 'created, first work after the month'
         WHEN lp.created_ist >= :'m_start'::date AND lp.created_ist < :'m_end'::date
           THEN 'created, never worked'
         ELSE 'existing lab, first work'
       END AS route
FROM lab_point lp
LEFT JOIN first_work fw ON fw.lab_id = lp.lab_id
WHERE (lp.created_ist     >= :'m_start'::date AND lp.created_ist     < :'m_end'::date)
   OR (fw.first_order_at  >= :'m_start'::date AND fw.first_order_at  < :'m_end'::date);

DROP TABLE IF EXISTS jit_pin;
CREATE TEMP TABLE jit_pin AS
SELECT DISTINCT j.lab_id, pd.pincode
FROM jit_lab j
JOIN atlas.pincode_directory pd
  ON pd.latitude  BETWEEN j.lat - (10 / 111.0) AND j.lat + (10 / 111.0)
 AND pd.longitude BETWEEN j.lon - (10 / (111.0 * cos(radians(j.lat))))
                      AND j.lon + (10 / (111.0 * cos(radians(j.lat))))
 AND atlas.km_between(j.lat, j.lon, pd.latitude, pd.longitude) <= 10
WHERE j.lat IS NOT NULL;

\echo ''
\echo '############ 1. JIT NETWORK — labs added this month (created OR first request work) ############'
SELECT count(*)                                           AS labs_added,
       count(*) FILTER (WHERE created_this_month)         AS created_this_month,
       count(*) FILTER (WHERE first_work_this_month)      AS first_work_this_month,
       count(*) FILTER (WHERE active)                     AS still_active,
       count(*) FILTER (WHERE geo_source = 'none')        AS cannot_be_placed,
       sum(orders_ever)                                   AS orders_all_time,
       count(*) FILTER (WHERE orders_ever > 0)            AS labs_that_worked,
       (SELECT count(DISTINCT pincode) FROM jit_pin)      AS pincodes_within_10km
FROM jit_lab;

\echo '-- which route each lab came in by. The routes are mutually exclusive. --'
SELECT route,
       count(*)                                  AS labs,
       count(*) FILTER (WHERE active)            AS active,
       sum(orders_ever)                          AS orders_ever,
       count(*) FILTER (WHERE orders_ever = 0)   AS never_worked
FROM jit_lab GROUP BY 1 ORDER BY 2 DESC;

\echo '-- depth: how many pincodes each new lab opens up (10km) --'
SELECT min(n) AS min, percentile_cont(0.5) WITHIN GROUP (ORDER BY n) AS median,
       round(avg(n)) AS mean, max(n) AS max
FROM (SELECT lab_id, count(*) AS n FROM jit_pin GROUP BY 1) t;

\echo '-- by city --'
SELECT COALESCE(NULLIF(btrim(j.city), ''), '(blank)') AS city,
       count(DISTINCT j.lab_id)    AS labs,
       count(DISTINCT p.pincode)   AS pincodes_10km
FROM jit_lab j LEFT JOIN jit_pin p ON p.lab_id = j.lab_id
GROUP BY 1 ORDER BY 2 DESC, 1 LIMIT 25;

\echo '-- how much of this is genuinely new ground: pincodes no earlier lab reached --'
SELECT count(DISTINCT p.pincode) AS pincodes_total,
       count(DISTINCT p.pincode) FILTER (
         WHERE NOT EXISTS (SELECT 1 FROM analytics.mv_lab_pincode_served s
                           WHERE s.pincode = p.pincode AND s.lab_id NOT IN (SELECT lab_id FROM jit_lab))
       ) AS pincodes_newly_reached
FROM jit_pin p;

-- ===========================================================================
-- 2. CENTRE-VISIT NETWORK (radiology)
--    Centre-visit labs created this month that offer imaging. Radiology is
--    read off labFacilities, the only signal there is. Labs with no
--    facilities record at all are counted separately rather than folded in —
--    the field is blank on most of the estate, so folding them either way
--    would be an invention.
-- ===========================================================================
DROP TABLE IF EXISTS cv_lab;
CREATE TEMP TABLE cv_lab AS
SELECT lp.*, l."labFacilities" AS facilities,
       (l."labFacilities" IS NOT NULL AND l."labFacilities" <> '{}'::jsonb) AS has_facilities_record,
       EXISTS (
         SELECT 1 FROM jsonb_each_text(COALESCE(l."labFacilities", '{}'::jsonb)) f(k, v)
         WHERE f.k IN ('XRay','USG','CT','MRI','Mammogram','TwoDEcho','BMD','TMT','EMG')
           AND lower(f.v) IN ('true','t','yes','1')
       ) AS is_radiology
FROM src_local."Lab" l
JOIN lab_point lp ON lp.lab_id = l.id
WHERE l."centerVisit" IS TRUE
  AND lp.created_ist >= :'m_start'::date
  AND lp.created_ist <  :'m_end'::date;

DROP TABLE IF EXISTS cv_pin;
CREATE TEMP TABLE cv_pin AS
SELECT DISTINCT c.lab_id, pd.pincode
FROM cv_lab c
JOIN atlas.pincode_directory pd
  ON pd.latitude  BETWEEN c.lat - (5 / 111.0) AND c.lat + (5 / 111.0)
 AND pd.longitude BETWEEN c.lon - (5 / (111.0 * cos(radians(c.lat))))
                      AND c.lon + (5 / (111.0 * cos(radians(c.lat))))
 AND atlas.km_between(c.lat, c.lon, pd.latitude, pd.longitude) <= 5
WHERE c.lat IS NOT NULL AND c.is_radiology;

\echo ''
\echo '############ 2. CENTRE VISIT — created this month ############'
SELECT count(*)                                         AS centre_visit_labs,
       count(*) FILTER (WHERE is_radiology)             AS radiology,
       count(*) FILTER (WHERE has_facilities_record
                          AND NOT is_radiology)         AS pathology_only,
       count(*) FILTER (WHERE NOT has_facilities_record) AS unclassified_no_record,
       count(*) FILTER (WHERE active)                   AS still_active
FROM cv_lab;

\echo '-- pincodes the new radiology centres serve (5km) --'
SELECT (SELECT count(DISTINCT pincode) FROM cv_pin) AS pincodes_within_5km,
       (SELECT percentile_cont(0.5) WITHIN GROUP (ORDER BY n)
          FROM (SELECT count(*) n FROM cv_pin GROUP BY lab_id) t) AS median_per_centre;

\echo '-- which imaging, on the ones that declared any --'
SELECT f.k AS facility, count(*) AS centres
FROM cv_lab c, jsonb_each_text(COALESCE(c.facilities, '{}'::jsonb)) f(k, v)
WHERE lower(f.v) IN ('true','t','yes','1')
GROUP BY 1 ORDER BY 2 DESC;

\echo '-- by city --'
SELECT COALESCE(NULLIF(btrim(city), ''), '(blank)') AS city,
       count(*) AS centre_visit, count(*) FILTER (WHERE is_radiology) AS radiology
FROM cv_lab GROUP BY 1 ORDER BY 2 DESC, 1 LIMIT 25;

-- ===========================================================================
-- 3. DOCTORS, BY SPECIALITY
--    Speciality lives on a join table, and a doctor can carry more than one,
--    so the speciality rows sum to more than the headcount. The headline is
--    the distinct count; the breakdown is per speciality claim.
-- ===========================================================================
DROP TABLE IF EXISTS doc_new;
CREATE TEMP TABLE doc_new AS
SELECT p.id AS provider_id, p.name, p.city, p.pincode,
       p."isVerified" AS verified
FROM src_local."Provider" p
JOIN src_local."ProviderType" pt ON pt.id = p."typeId"
WHERE pt."typeName" = 'Doctor'
  AND p."createdAt" + interval '5:30' >= :'m_start'::date
  AND p."createdAt" + interval '5:30' <  :'m_end'::date;

\echo ''
\echo '############ 3. DOCTORS — created this month ############'
SELECT count(*) AS doctors,
       count(*) FILTER (WHERE verified) AS verified,
       count(*) FILTER (WHERE NULLIF(btrim(pincode), '') IS NULL) AS missing_pincode,
       count(*) FILTER (WHERE NULLIF(btrim(city), '')    IS NULL) AS missing_city,
       (SELECT count(DISTINCT d.provider_id) FROM doc_new d
         WHERE NOT EXISTS (SELECT 1 FROM src."_ProviderToSpeciality" ps WHERE ps."A" = d.provider_id)
       ) AS no_speciality_recorded
FROM doc_new;

\echo '-- by speciality (a doctor may hold several) --'
SELECT COALESCE(btrim(s.name), '(unnamed)') AS speciality, count(DISTINCT d.provider_id) AS doctors
FROM doc_new d
JOIN src."_ProviderToSpeciality" ps ON ps."A" = d.provider_id
JOIN src."Speciality" s ON s.id = ps."B"
GROUP BY 1 ORDER BY 2 DESC, 1;

-- ===========================================================================
-- 4. PHARMA NETWORK — placeholder.
-- 5. DENTAL NETWORK — placeholder.
--    Printed only so the slide's placeholder is anchored to something.
-- ===========================================================================
\echo ''
\echo '############ 4 & 5. PHARMA / DENTAL — placeholders, raw anchors only ############'
SELECT 'pharmacy rows, all time'  AS anchor, count(*)::text AS value FROM src."Pharmacy"
UNION ALL
SELECT 'dental providers by speciality, all time',
       count(DISTINCT ps."A")::text
  FROM src."_ProviderToSpeciality" ps JOIN src."Speciality" s ON s.id = ps."B"
 WHERE s.name ILIKE '%dent%'
UNION ALL
SELECT 'providers under the Dentist type, all time',
       count(*)::text
  FROM src_local."Provider" p JOIN src_local."ProviderType" pt ON pt.id = p."typeId"
 WHERE pt."typeName" = 'Dentist';

-- ===========================================================================
-- 6. GYM NETWORK
--    Atlas's own table (atlas.wellness_manual), since the console does not
--    model gyms. 'live' is onboarded; 'identified' is pipeline, not supply.
-- ===========================================================================
\echo ''
\echo '############ 6. GYM NETWORK — added this month ############'
SELECT kind,
       count(*)                                  AS added,
       count(*) FILTER (WHERE status = 'live')   AS live,
       count(*) FILTER (WHERE status = 'identified') AS identified,
       count(DISTINCT NULLIF(btrim(pincode), '')) AS pincodes
FROM atlas.wellness_manual
WHERE created_at >= (:'m_start'::date)::timestamptz
  AND created_at <  (:'m_end'::date)::timestamptz
GROUP BY 1 ORDER BY 2 DESC;

\echo '-- running total, so the month has something to sit against --'
SELECT kind, count(*) AS all_time, count(*) FILTER (WHERE status = 'live') AS live
FROM atlas.wellness_manual GROUP BY 1 ORDER BY 2 DESC;

-- ===========================================================================
-- 7. VISION NETWORK
--    Two routes into it: the Optometrist/Optician provider types, and eye
--    care held as a speciality by a doctor. Both counted, kept apart,
--    because they are different kinds of supply.
--
--    The speciality is matched on a pattern, not a literal. The Speciality
--    master has been renamed at least once — 'Ophthalmologist' became
--    'Ophthalmology', 'Dentist' became a Dentistry wording — and an exact
--    match silently returned zero through the rename, which reads as "we
--    onboarded nobody" rather than "the query missed them".
-- ===========================================================================
\echo ''
\echo '############ 7. VISION NETWORK — created this month ############'
SELECT pt."typeName" AS route, count(*) AS providers,
       count(*) FILTER (WHERE p."isVerified") AS verified,
       count(DISTINCT NULLIF(btrim(p.pincode), '')) AS pincodes
FROM src_local."Provider" p
JOIN src_local."ProviderType" pt ON pt.id = p."typeId"
WHERE pt."typeName" IN ('Optometrist', 'Optician')
  AND p."createdAt" + interval '5:30' >= :'m_start'::date
  AND p."createdAt" + interval '5:30' <  :'m_end'::date
GROUP BY 1
UNION ALL
SELECT 'eye care (speciality)', count(DISTINCT p.id),
       count(DISTINCT p.id) FILTER (WHERE p."isVerified"),
       count(DISTINCT NULLIF(btrim(p.pincode), ''))
FROM src_local."Provider" p
JOIN src."_ProviderToSpeciality" ps ON ps."A" = p.id
JOIN src."Speciality" s ON s.id = ps."B"
WHERE s.name ILIKE '%ophthalm%' OR s.name ILIKE '%optom%'
  AND p."createdAt" + interval '5:30' >= :'m_start'::date
  AND p."createdAt" + interval '5:30' <  :'m_end'::date;

-- ===========================================================================
-- Trend — twelve months, in date order. Sorting the formatted month label is
-- how you get August before July.
-- ===========================================================================
\echo ''
\echo '############ TREND — 12 months to the reporting month ############'
WITH months AS (
  SELECT generate_series(date_trunc('month', :'m_start'::date) - interval '11 months',
                         date_trunc('month', :'m_start'::date), interval '1 month')::date AS m
),
fw AS (
  SELECT lab_id, min(order_created_at) AS first_order_at
  FROM analytics.v_request_order
  WHERE lab_id IS NOT NULL AND NOT on_placeholder GROUP BY 1
),
-- First work on its own, because this is the series that moves. Creation
-- volume is driven by bulk loads; a request actually reaching a lab for the
-- first time is work the network team did.
first_work AS (
  SELECT date_trunc('month', first_order_at)::date AS m, count(*) AS n FROM fw GROUP BY 1
),
-- The union, month by month — the monthly form of track 1's headline. UNION
-- dedupes within a month, so a lab created and first worked in the same month
-- counts once. A lab created in June and first worked in October counts in
-- both: those are two different additions to the network, and the June row
-- does not tell you the October one happened. So this column deliberately
-- does not sum to a distinct lab count over the year.
jit AS (
  SELECT m, count(*) AS n FROM (
    SELECT lab_id, date_trunc('month', created_ist)::date AS m FROM lab_point
    UNION
    SELECT lab_id, date_trunc('month', first_order_at)::date AS m FROM fw
  ) u GROUP BY 1
),
labs AS (
  SELECT date_trunc('month', created_ist)::date AS m, count(*) AS n
  FROM lab_point GROUP BY 1
),
docs AS (
  SELECT date_trunc('month', p."createdAt" + interval '5:30')::date AS m, count(*) AS n
  FROM src_local."Provider" p JOIN src_local."ProviderType" pt ON pt.id = p."typeId"
  WHERE pt."typeName" = 'Doctor' GROUP BY 1
)
SELECT to_char(months.m, 'Mon YYYY')  AS month,
       COALESCE(jit.n, 0)             AS jit_labs_added,
       COALESCE(labs.n, 0)            AS labs_created,
       COALESCE(first_work.n, 0)      AS labs_first_request_work,
       COALESCE(docs.n, 0)            AS doctors_created
FROM months
LEFT JOIN jit        ON jit.m        = months.m
LEFT JOIN labs       ON labs.m       = months.m
LEFT JOIN first_work ON first_work.m = months.m
LEFT JOIN docs       ON docs.m       = months.m
ORDER BY months.m;
