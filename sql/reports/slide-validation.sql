-- Validating the "Network Snapshot: Today, Gaps, Next" slide.
--
-- Every figure on the slide is restated here as a `claim`, next to what the
-- database actually returns. Anything where the two columns disagree is a
-- number to fix before the deck goes out.
--
--   docker compose exec -T atlas-db psql -U atlas -d atlas -f /atlas-sql/reports/slide-validation.sql
--
-- Read-only. Safe to run against production.
--
-- Two notes on definitions, because the slide uses one word for several
-- populations and the mismatch is itself a finding:
--
--   "labs" means partnered labs (387) in one row and directory labs (2,132)
--   in another. Both counts are below.
--
--   "Orange labs" is the amber quality band (health_score_v2 50-74), not a
--   lab called Orange. Red is < 50, green >= 75, scored over labs with at
--   least one order.

\pset footer off
\timing off

\echo '=============== HEADER STRIP ==============='
SELECT metric, claim, actual,
       CASE WHEN claim = actual THEN 'ok' ELSE 'CHECK' END AS verdict
FROM (
  SELECT 'Pincodes covered'        AS metric, 10370 AS claim,
         (SELECT COUNT(*)::int FROM analytics.mv_pincode_summary WHERE providers_total > 0) AS actual
  UNION ALL SELECT 'India pincodes (denominator)', 19300,
         (SELECT COUNT(*)::int FROM atlas.pincode_directory)
  UNION ALL SELECT 'Home-sample pincodes', 9103,
         (SELECT COUNT(*)::int FROM analytics.mv_pincode_summary WHERE home_sample > 0)
  UNION ALL SELECT 'Centre-visit pincodes', 4906,
         (SELECT COUNT(*)::int FROM analytics.mv_pincode_summary WHERE center_visit > 0)
  UNION ALL SELECT 'Phlebos', 6257,
         (SELECT COUNT(*)::int FROM analytics.mv_phlebos_derived)
  UNION ALL SELECT 'Phlebo pincodes', 1787,
         (SELECT COUNT(DISTINCT derived_pincode)::int FROM analytics.mv_phlebos_derived
           WHERE derived_pincode IS NOT NULL)
  UNION ALL SELECT 'Phlebo cities', 695,
         (SELECT COUNT(DISTINCT lower(derived_city))::int FROM analytics.mv_phlebos_derived
           WHERE derived_city IS NOT NULL AND derived_city <> '')
  UNION ALL SELECT 'Nurses', 953,
         (SELECT COUNT(*)::int FROM analytics.mv_nurses_derived)
  UNION ALL SELECT 'Nurse cities', 336,
         (SELECT COUNT(DISTINCT lower(derived_city))::int FROM analytics.mv_nurses_derived
           WHERE derived_city IS NOT NULL AND derived_city <> '')
  UNION ALL SELECT 'Centres (centre-visit)', 2296,
         (SELECT COUNT(*)::int FROM analytics.mv_provider_unified WHERE kind = 'LAB' AND active)
  UNION ALL SELECT 'Hospitals', 536,
         (SELECT COUNT(*)::int FROM analytics.mv_provider_unified WHERE kind = 'HOSPITAL' AND active)
) t;

\echo ''
\echo '--- the 54% headline, recomputed'
SELECT (SELECT COUNT(*) FROM analytics.mv_pincode_summary WHERE providers_total > 0) AS covered,
       (SELECT COUNT(*) FROM atlas.pincode_directory)                                AS india,
       ROUND(100.0 * (SELECT COUNT(*) FROM analytics.mv_pincode_summary WHERE providers_total > 0)
                   / NULLIF((SELECT COUNT(*) FROM atlas.pincode_directory), 0), 1)    AS pct_claim_54;

\echo ''
\echo '=============== COVERAGE DEPTH ==============='
\echo 'Slide: 4,720 with 5+ (50%) | 2,727 with 2-4 (29%) | 1,998 single (21%) | 57 none'
\echo 'Those four sum to 9,502, but the header claims 10,370 covered. Watch the base.'
WITH b AS (
  SELECT CASE WHEN providers_total = 0 THEN '0 providers'
              WHEN providers_total = 1 THEN '1 provider'
              WHEN providers_total BETWEEN 2 AND 4 THEN '2-4 providers'
              ELSE '5+ providers' END AS bucket,
         MIN(providers_total) AS ord,
         COUNT(*)             AS pincodes,
         COUNT(*) FILTER (WHERE providers_total > 0) AS covered_rows
    FROM analytics.mv_pincode_summary
   GROUP BY 1)
SELECT bucket, pincodes,
       ROUND(100.0 * pincodes / SUM(pincodes) OVER (), 1)                      AS pct_of_all_rows,
       ROUND(100.0 * pincodes / NULLIF(SUM(covered_rows) OVER (), 0), 1)       AS pct_of_covered
  FROM b ORDER BY ord;

\echo ''
\echo '--- single-provider pincodes that have demand (slide: 36), and unserved requests (slide: 465)'
SELECT COUNT(*) FILTER (WHERE providers_total = 1 AND requests_l90d > 0)       AS single_with_demand,
       COUNT(*) FILTER (WHERE providers_total = 0 AND requests_l90d > 0)       AS zero_with_demand,
       COALESCE(SUM(unserviceable_requests), 0)                                AS unserved_requests_total
  FROM analytics.mv_pincode_summary;

\echo ''
\echo '=============== CITY READINESS ==============='
\echo 'Slide: 475 cities scored, average 56; Bengaluru 67, Hyderabad 60, Delhi 56, Pune 40'
SELECT COUNT(*) AS cities_scored, ROUND(AVG(score), 1) AS avg_score,
       MIN(score) AS worst, MAX(score) AS best
  FROM analytics.mv_city_readiness WHERE score IS NOT NULL;

SELECT city, score, band, category, providers, pincodes_covered, total_pincodes
  FROM analytics.mv_city_readiness
 WHERE lower(city) IN ('bengaluru','bangalore','hyderabad','delhi','new delhi','pune','mumbai','chennai','kolkata')
 ORDER BY score DESC NULLS LAST;

\echo ''
\echo '--- band spread: the slide says 0 of 18 metros are launch-ready and 210 cities need work'
SELECT band, COUNT(*) AS cities, ROUND(AVG(score), 1) AS avg_score
  FROM analytics.mv_city_readiness GROUP BY 1 ORDER BY 3 DESC NULLS LAST;

\echo ''
\echo '=============== LAB PARTNERS ==============='
\echo 'Slide: 387 labs (header says 388) | Thyrocare 3,529, Healthians 2,254, Redcliffe 2,215'
SELECT 'active labs in directory'        AS population, COUNT(*)::int AS n FROM src_local."Lab" WHERE active
UNION ALL
SELECT 'labs with a home service area',  COUNT(DISTINCT lab_id)::int FROM analytics.mv_lab_pincode_home
UNION ALL
SELECT 'labs with >=1 order',            COUNT(*)::int FROM analytics.mv_lab_quality_v2 WHERE orders_total > 0;

\echo ''
\echo '--- widest home-sample reach, by distinct pincodes claimed'
SELECT COALESCE(q.chain_name, q.lab_name, 'lab ' || h.lab_id::text) AS lab,
       COUNT(DISTINCT h.pincode)                                    AS pincodes_claimed
  FROM analytics.mv_lab_pincode_home h
  LEFT JOIN analytics.mv_lab_quality_v2 q ON q.lab_id = h.lab_id
 GROUP BY 1 ORDER BY 2 DESC LIMIT 12;

\echo ''
\echo '=============== LAB QUALITY ==============='
\echo 'Slide: 200 labs scored, 144 flagged red. Red is health_score_v2 < 50.'
SELECT COUNT(*)                                             AS labs_scored,
       COUNT(*) FILTER (WHERE health_score_v2 <  50)         AS red,
       COUNT(*) FILTER (WHERE health_score_v2 BETWEEN 50 AND 74) AS amber_orange,
       COUNT(*) FILTER (WHERE health_score_v2 >= 75)         AS green
  FROM analytics.mv_lab_quality_v2 WHERE orders_total > 0;

\echo ''
\echo '--- the three labs named on the slide (42.5% / 22% / 15.7% cancellations)'
SELECT lab_name, chain_name, city, orders_total, ROUND(cancel_pct, 1) AS cancel_pct,
       ROUND(health_score_v2, 1) AS health_score,
       CASE WHEN health_score_v2 < 50 THEN 'RED'
            WHEN health_score_v2 < 75 THEN 'orange' ELSE 'green' END AS band
  FROM analytics.mv_lab_quality_v2
 WHERE orders_total > 0
   AND (lab_name ILIKE '%good health%' OR chain_name ILIKE '%healthian%'
        OR lab_name ILIKE '%healthian%' OR chain_name ILIKE '%thyrocare%'
        OR lab_name ILIKE '%thyrocare%' OR chain_name ILIKE '%redcliffe%')
 ORDER BY orders_total DESC LIMIT 20;

\echo ''
\echo '--- DOES THE PLAN CONTRADICT ITSELF? reach of the labs we would drop'
\echo 'If the widest-reach labs are red, "drop red labs" removes the 54% headline.'
WITH reach AS (
  SELECT h.lab_id, COUNT(DISTINCT h.pincode) AS pins
    FROM analytics.mv_lab_pincode_home h GROUP BY 1)
SELECT CASE WHEN q.health_score_v2 < 50 THEN 'RED (slide says drop)'
            WHEN q.health_score_v2 < 75 THEN 'orange' ELSE 'green' END AS band,
       COUNT(*)                                   AS labs,
       SUM(r.pins)                                AS pincode_claims,
       SUM(q.orders_l90d)                         AS orders_l90d
  FROM analytics.mv_lab_quality_v2 q
  JOIN reach r ON r.lab_id = q.lab_id
 WHERE q.orders_total > 0
 GROUP BY 1 ORDER BY 3 DESC;

\echo ''
\echo '=============== HOME CARE GAP PINCODES ==============='
\echo 'Slide: Bengaluru 560100 / 560102 and Ranga Reddy 509228 have no hospital, phlebo or nurse'
SELECT d.pincode, d.city, d.district, d.state,
       COALESCE(s.providers_total, 0) AS providers, COALESCE(s.phlebos, 0) AS phlebos,
       COALESCE(s.nurses, 0) AS nurses, COALESCE(s.requests_l90d, 0) AS requests_l90d
  FROM atlas.pincode_directory d
  LEFT JOIN analytics.mv_pincode_summary s ON s.pincode = d.pincode
 WHERE d.pincode IN ('560100','560102','509228');

\echo ''
\echo '--- is the whole city really empty, or is this a tagging artifact?'
SELECT 'Bengaluru' AS city,
       SUM(COALESCE(s.phlebos,0)) AS phlebos, SUM(COALESCE(s.nurses,0)) AS nurses,
       SUM(COALESCE(s.providers_total,0)) AS providers
  FROM atlas.pincode_directory d
  LEFT JOIN analytics.mv_pincode_summary s ON s.pincode = d.pincode
 WHERE d.pincode LIKE '560%';

\echo ''
\echo '=============== DATA HYGIENE ==============='
\echo 'Slide: 2,132 labs with no service area | 281 of 290 providers missing pincode'
\echo '       242 bad pincodes | 19 labs claim 500+ pincodes'
SELECT 'labs with NO home service area' AS metric, 2132 AS claim,
       (SELECT COUNT(*)::int FROM src_local."Lab" l
         WHERE NOT EXISTS (SELECT 1 FROM analytics.mv_lab_pincode_home h WHERE h.lab_id = l.id)) AS actual
UNION ALL
SELECT 'labs claiming 500+ pincodes', 19,
       (SELECT COUNT(*)::int FROM (SELECT lab_id FROM analytics.mv_lab_pincode_home
          GROUP BY 1 HAVING COUNT(DISTINCT pincode) >= 500) x)
UNION ALL
SELECT 'providers with no pincode', 281,
       (SELECT COUNT(*)::int FROM analytics.mv_provider_unified
         WHERE pincode IS NULL OR btrim(pincode) = '')
UNION ALL
SELECT 'provider rows in total', 290,
       (SELECT COUNT(*)::int FROM analytics.mv_provider_unified)
UNION ALL
SELECT 'pincodes not in the directory', 242,
       (SELECT COUNT(DISTINCT p.pincode)::int FROM (
          SELECT pincode FROM analytics.mv_provider_unified WHERE pincode IS NOT NULL
          UNION SELECT pincode FROM analytics.mv_lab_pincode_home) p
         WHERE p.pincode IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM atlas.pincode_directory d WHERE d.pincode = p.pincode));

\echo ''
\echo '--- HOW MUCH OF THE HEADLINE RESTS ON THE BIGGEST CLAIMERS?'
\echo 'If a few labs each claim thousands of pincodes, coverage is their claim, not our network.'
WITH per_lab AS (
  SELECT lab_id, COUNT(DISTINCT pincode) AS pins
    FROM analytics.mv_lab_pincode_home GROUP BY 1),
top10 AS (SELECT lab_id FROM per_lab ORDER BY pins DESC LIMIT 10)
SELECT (SELECT COUNT(DISTINCT pincode) FROM analytics.mv_lab_pincode_home)          AS home_pincodes_all_labs,
       (SELECT COUNT(DISTINCT pincode) FROM analytics.mv_lab_pincode_home
         WHERE lab_id IN (SELECT lab_id FROM top10))                                 AS covered_by_top10,
       (SELECT COUNT(DISTINCT pincode) FROM analytics.mv_lab_pincode_home
         WHERE lab_id NOT IN (SELECT lab_id FROM top10))                             AS covered_without_top10,
       (SELECT MAX(pins) FROM per_lab)                                               AS biggest_single_claim;
