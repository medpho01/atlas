-- The same three questions, asked of every network that is not labs.
--
-- sql/reports/lab-gaps.sql asks three things of a lab: can we reach it, do we
-- know where it is, can anything be ordered from it. Those questions are not
-- about labs — they are what "onboarded" has to mean for any supply, and the
-- other networks are carried by a different table with different columns, so
-- the same questions need asking again rather than assuming they transfer.
--
-- Everything that is not a lab lives in Provider, discriminated by typeId
-- against ProviderType: Doctor, Dentist, Optometrist, Optician, Nurse,
-- Phlebotomist, Physiotherapist, Nutritionist and the rest. Pharmacy and
-- Store are separate tables again and are counted at the bottom.
--
-- The three tests, mapped onto Provider's columns:
--
--   REACHABLE   mobile is NOT NULL in the schema, which sounds like the
--               question is settled and is not: the column is declared NOT
--               NULL, so an empty string satisfies it. btrim to ''.
--               email is the second route.
--   PLACEABLE   pincode, or latitude/longitude. A provider with neither
--               cannot be matched to a request, cannot appear in a radius
--               search, and cannot be counted in any coverage number.
--   CREDENTIAL  isVerified, and registrationNum against a registrationBody.
--               This is the analogue of "priced" for a lab: it is what makes
--               the row usable rather than merely present. A doctor with no
--               registration number is not a doctor we can put in front of a
--               patient.
--
-- There is no Provider-side equivalent of PackagesOnLab. Nothing in the
-- source maps a doctor, dentist or optometrist to a service and a price, so
-- "what can be ordered from this provider" is NOT MEASURABLE here, and the
-- credential test is the closest honest substitute. Do not report it as if
-- it were the same thing.
--
-- Run against production:
--   docker compose exec -T atlas-db psql -U atlas -d atlas -f - < sql/reports/provider-gaps.sql

\pset pager off

-- ---------------------------------------------------------------------------
-- 1. Every network at once, one row per type.
--
-- The ordering puts the emptiest networks first, because a type with 3 rows
-- and no contact on any of them is a different conversation from a type with
-- 600 rows and a 40% gap.
-- ---------------------------------------------------------------------------
SELECT
  pt."typeName" AS network,
  count(*)                                                        AS providers,
  count(*) FILTER (WHERE NULLIF(btrim(p.mobile), '') IS NOT NULL) AS has_mobile,
  count(*) FILTER (WHERE NULLIF(btrim(p.email),  '') IS NOT NULL) AS has_email,
  count(*) FILTER (WHERE NULLIF(btrim(p.mobile), '') IS NULL
                     AND NULLIF(btrim(p.email),  '') IS NULL)     AS no_contact,
  count(*) FILTER (WHERE NULLIF(btrim(p.pincode), '') IS NULL
                     AND p.latitude IS NULL)                      AS unplaceable,
  count(*) FILTER (WHERE p."isVerified")                          AS verified,
  count(*) FILTER (WHERE NULLIF(btrim(p."registrationNum"), '') IS NOT NULL) AS has_registration,
  count(*) FILTER (WHERE NOT p."isVerified"
                     AND NULLIF(btrim(p."registrationNum"), '') IS NULL)     AS no_credential,
  count(*) FILTER (WHERE p."createdAt" + interval '5:30' >= date_trunc('month', now() + interval '5:30'))
                                                                  AS added_this_month
FROM src_local."Provider" p
JOIN src_local."ProviderType" pt ON pt.id = p."typeId"
GROUP BY 1
ORDER BY providers DESC, 1;

-- ---------------------------------------------------------------------------
-- 2. The same three gaps crossed, across all providers.
-- ---------------------------------------------------------------------------
SELECT
  count(*) AS providers,
  count(*) FILTER (WHERE NULLIF(btrim(mobile),'') IS NULL
                     AND NULLIF(btrim(email),'')  IS NULL)        AS no_contact,
  count(*) FILTER (WHERE NULLIF(btrim(pincode),'') IS NULL
                     AND latitude IS NULL)                        AS unplaceable,
  count(*) FILTER (WHERE NULLIF(btrim(mobile),'') IS NULL
                     AND NULLIF(btrim(email),'')  IS NULL
                     AND NULLIF(btrim(pincode),'') IS NULL
                     AND latitude IS NULL)                        AS neither
FROM src_local."Provider";

-- ---------------------------------------------------------------------------
-- 3. Pharmacy and Store, which are their own tables.
--
-- Counted separately and plainly. If these come back in single digits the
-- answer to "how is the pharma network doing" is that there is no pharma
-- network to measure yet, and no amount of query writing changes that.
-- ---------------------------------------------------------------------------
-- Guarded with to_regclass: Pharmacy is in the refresh list but is not
-- present in every environment, and a missing table should report as absent
-- rather than abort the run after the useful sections have printed.
DROP TABLE IF EXISTS other_supply;
CREATE TEMP TABLE other_supply (table_name text, rows bigint, placeable bigint);

DO $o$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['Pharmacy', 'Store'] LOOP
    IF to_regclass(format('src_local.%I', t)) IS NULL THEN
      INSERT INTO other_supply VALUES (t || ' (not in this environment)', NULL, NULL);
      CONTINUE;
    END IF;
    EXECUTE format(
      'INSERT INTO other_supply SELECT %L, count(*),
         count(*) FILTER (WHERE NULLIF(btrim(pincode), '''') IS NOT NULL)
       FROM src_local.%I', t, t);
  END LOOP;
END $o$;

SELECT * FROM other_supply ORDER BY 1;
