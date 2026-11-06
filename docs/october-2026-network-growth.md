# October 2026 — network growth by track

Source: LabStack production console, queried 6 November 2026 via Atlas
(`sql/reports/monthly-growth.sql`). Month bounded in IST. Every figure below is
a measured query result, not an estimate, except where marked UNVERIFIED or
PLACEHOLDER.

Reporting window: 1–31 October 2026.

---

## Headline numbers

| Track | Figure | Confidence |
|---|---|---|
| 1. Just-in-time network | **88 labs added**, 41 of them working | Measured |
| 2. Centre-visit network | **74 labs added**, 2 radiology | Measured; 58% of intake unclassified |
| 3. Doctors | **21 onboarded** across 11 specialities | Measured, but unlocatable |
| 4. Pharma network | PLACEHOLDER — to be filled | No data source |
| 5. Dental network | PLACEHOLDER — to be filled | No data source |
| 6. Gym network | PLACEHOLDER — table is empty in production | No data source |
| 7. Vision network | **1** | Measured |

---

## 1. Just-in-time network

A lab counts as added when either thing happened in October: its record was
created, or a request reached it for the first time. 78 created, 35 first
worked, 25 both — union 88.

| Metric | Value |
|---|---|
| Labs added | **88** |
| — created in October | 78 |
| — first request work in October | 35 |
| — both | 25 |
| Still active | 87 |
| Labs that have taken at least one order | **41** |
| Labs that have never taken an order | **47** |
| Orders taken, all time through 6 Nov | 115 |
| Pincodes within 10km of these labs | **1,130** |
| — pincodes no earlier lab already reached | **417 (37%)** |
| Pincodes per lab | median 16.5, mean 21, max 77 |
| Labs that could not be geolocated | 4 |

### Monthly trend — activation is the series that moves

Labs first given request work, by month:

| Nov 25 | Dec | Jan 26 | Feb | Mar | Apr | May | Jun | Jul | Aug | Sep | Oct |
|---|---|---|---|---|---|---|---|---|---|---|---|
| 1 | 5 | 3 | 1 | 4 | 4 | 1 | 8 | 6 | **29** | **44** | **35** |

Nine months to July 2026: 33 labs activated. August–October: **108**.

Labs created, by month, for contrast — this series is driven by bulk loads and
should not be presented as onboarding:

| Nov 25 | Dec | Jan 26 | Feb | Mar | Apr | May | Jun | Jul | Aug | Sep | Oct |
|---|---|---|---|---|---|---|---|---|---|---|---|
| 4 | 62 | 2 | 7 | 60 | 11 | 115 | 199 | 30 | 77 | 134 | 78 |

### Geography — the growth is tier-3, not metro

Metro additions in October that have taken **zero** orders: Delhi 5 labs,
Bengaluru 3, Ahmedabad 2, Gurugram 2, Noida 2, Pune 2.

Towns where the newly added labs **are** taking orders: Ambikapur (2), Ajmer,
Anantapur, Balasore, Bargarh, Dindigul, Etah, Fatehabad, Gorakhpur, Gumla,
Kharagpur, Salem, Ahmednagar, Jammu, Jaunpur, Kurukshetra, Lucknow, Ludhiana,
Mau, Kothagudem.

Suggested framing: metro additions are capacity on paper; tier-3 additions are
capacity in use.

### Caveats to state, not hide

- **88 labs added is not 88 labs serving.** 47 of the 88 have never been given
  an order. Use "88 added, 41 working".
- The 115 orders run through 6 November, slightly past the month end.
- **1,130 pincodes is a floor.** 4 labs could not be placed at all, and some
  placements are clearly wrong — Noida's 2 labs resolve to 2 pincodes within
  10km where Delhi gets 87, so their coordinates are landing on an isolated
  centroid.
- City names in the source are dirty: `Bangalore` and `Bengaluru` appear as
  separate values, one row reads `,KUKATPALLY`, one reads `Andaman and Nicobar
  Islands` as a city, and two working labs have no city at all. Do not put the
  raw city table on a slide.

---

## 2. Centre-visit network

Centre-visit labs created in October, split by whether they offer imaging.

| Metric | Value |
|---|---|
| Centre-visit labs created | **74** |
| Still active | 73 |
| Declared any imaging (radiology) | **2** |
| Declared facilities but no imaging (pathology only) | 29 |
| No facilities record at all — unknowable | **43 (58%)** |
| Pincodes within 5km of the 2 radiology centres | 6 |

**The radiology figure does not support a claim.** Both of the 2 qualified on
`BMD` (bone densitometry) alone. There is no X-ray, ultrasound, CT or MRI
declared anywhere in October's intake. On the definition "radiology is
available as a service", October's answer is effectively zero.

58% of the month is unknowable because the `labFacilities` field is blank.

VERIFIED 6 Nov 2026: production's `labFacilities` uses exactly 18 keys and
spells every imaging key the same way the query matched them — `XRay`, `USG`,
`CT`, `MRI`, `Mammogram`, `TwoDEcho`, `BMD`, `TMT`, `EMG`. There is no
differently-spelled imaging key. **The figure of 2 is not an undercount.**
The other nine keys are amenities or non-imaging services (`ECG`, `PapSmear`,
`EReportsAvailable`, `WheelchairAccess`, `CarParking`, `InsuranceTieUp`,
`Ambulance`, `LiftElevator`, `ProcessOtherLabSamples`) and are correctly
excluded from the radiology definition.

### The estate this sits in

1,271 labs carry a facilities record in total. Across all of them:

| Modality | Labs declaring it |
|---|---|
| X-ray | 246 |
| Ultrasound (USG) | 233 |
| 2D Echo | 212 |
| TMT | 212 |
| CT | 108 |
| MRI | 100 |
| Mammogram | 90 |
| Bone densitometry (BMD) | 64 |
| EMG | 22 |

Labs overlap across modalities, so these do not sum. The distinct count is
**271 imaging centres, 266 of them active** — a lab declaring any one of the
nine modalities above.

So a real radiology network exists: **271 imaging centres**. **October added
2, and both on bone densitometry alone.** That is the accurate framing — not
"we have no radiology", but "radiology did not grow this month".

Recommendation: either present it as "74 centre-visit labs added, imaging
status unknown for 58%", or leave track 2 off until the field is backfilled.
Do not fold the 43 unclassified labs into either column.

---

## 3. Doctors

| Metric | Value |
|---|---|
| Doctors onboarded | **21** |
| Verified | 20 |
| Missing pincode | **20 of 21** |
| Missing city | **20 of 21** |
| With at least one speciality recorded | 21 |

By speciality (a doctor may hold more than one; 23 claims across 21 doctors):

| Speciality | Doctors |
|---|---|
| General Practice & Family Medicine | 5 |
| Internal Medicine | 3 |
| Obstetrics & Gynaecology | 3 |
| Psychiatry | 3 |
| Dermatology, Venereology & Leprosy | 2 |
| Paediatrics | 2 |
| Endocrinology | 1 |
| Ophthalmology | 1 |
| Pain Medicine | 1 |
| Psychology | 1 |
| Urology | 1 |

Monthly trend: Jul 589, Aug 198, Sep 9, **Oct 21**.

### Caveats

- **20 of 21 have no pincode and no city.** A verified doctor who cannot be
  located cannot be matched to a request or counted toward coverage. "21
  doctors onboarded" is true; "21 doctors available" is not.
- July's 589 was a bulk load, not organic onboarding. Do not chart Oct against
  Jul without saying so.

---

## 4. Pharma network — PLACEHOLDER

To be filled manually. For reference, production holds 3 pharmacy records in
total, all time, so there is no system-of-record figure to quote.

## 5. Dental network — PLACEHOLDER

To be filled manually. For reference, production holds 1 provider under the
Dentist type, all time.

## 6. Gym network — PLACEHOLDER

Atlas's wellness table (`atlas.wellness_manual`) is **empty in production** —
zero rows, all time. There is no data source behind this track yet. If gyms are
being signed somewhere outside the system, that record needs to be identified
before this track can carry a number.

---

## 7. Vision network

| Route | October |
|---|---|
| Optometrist provider type | 0 |
| Optician provider type | 0 |
| Eye care held as a doctor's speciality (Ophthalmology) | **1** |
| **Total** | **1** |

Zero optometrists or opticians have ever been created in the system.

---

## Suggested slide structure

Three tracks carry a real number; four are placeholders.

**Lead with:** 88 labs added to the just-in-time network, 41 working, reaching
1,130 pincodes — 417 of them new ground.

**Support with:** activation stepped from 6/month to 29–44/month in August and
held at 35 in October; 108 labs activated in three months against 33 in the
preceding nine.

**The honest qualifier:** growth is tier-3. Every lab added in Delhi,
Bengaluru, Ahmedabad, Gurugram, Noida and Pune in October has taken zero
orders.

**Do not claim:** centre-visit radiology growth — 2 centres, both bone
densitometry only, against an existing estate of 271 imaging centres (266
active). Nor doctor availability: 20 of 21 are unlocatable.
