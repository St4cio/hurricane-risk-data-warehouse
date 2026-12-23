# Hurricane Risk Data Warehouse

**SQL · Google BigQuery · Dimensional Modeling (Star Schema) · ELT · Geospatial Joins**

A state-level hurricane-exposure data warehouse built to support **catastrophe-risk pricing and reserving** for a property & casualty insurer. The project takes raw NOAA storm-track data, engineers a state-level exposure attribute through a geospatial join, models it into a **star schema** in BigQuery, and answers five prioritized business questions about where hurricane risk is highest and rising.

> Course project for CIS 5430 (Databases & Data Warehousing), Cal State LA. Group project — my focus was the business-requirements analysis (scenario, target users, and the five prioritized business questions) and contributing to the warehouse design and queries.

---

## Business problem

A property & casualty insurer's catastrophe-risk team must set hurricane premiums and reserves **state by state**. Hurricane exposure is not uniform along the Atlantic and Gulf coasts, and it has not been stable over time — so pricing on outdated or averaged assumptions risks **under-reserving where exposure is rising and overpricing where it is not**. The team had no consistent state-level view of how often and how intensely hurricanes have threatened each state since 1980.

**Goal:** track hurricane frequency, intensity, and proximity by state since 1980 (the satellite era) so actuaries and underwriters can price and reserve from one consistent, auditable source of hazard data.

*"Exposure" here = a storm observation within 150 km of a state border — a measure of hazard proximity, not landfall or dollar loss.*

## What this project does

1. **Extracts & scopes** NOAA hurricane-track data (North Atlantic basin, 1980–2023, hurricane-strength observations only) from a BigQuery public dataset.
2. **Engineers state-level exposure** — the raw storm data has *no* state field, so storm coordinates are **spatially joined** to U.S. Census state-boundary polygons with a 150 km proximity buffer (`ST_DWITHIN`). This creates an attribute that doesn't exist in the source.
3. **Models a star schema** — a central fact table (`fact_storm_observation`) surrounded by three dimensions (`dim_storm`, `dim_state`, `dim_date`) with roll-up hierarchies (State→Region→Country, Day→Month→Quarter→Year).
4. **Answers five prioritized business questions** with SQL — frequency/intensity baselines, intensity trends, rolling 10-year exposure growth, intensity vs. distance-to-land, and exposure vs. historical baseline.

---

## Architecture (ELT, cloud-native)

The source data already lives natively in BigQuery, so this follows the **ELT** pattern (Extract-Load-Transform), not classic ETL: "extract and load" is simply querying the public tables, and **all transformations happen in SQL inside BigQuery** — the standard approach for a cloud warehouse. The pipeline has four stages:

1. **Filter & clean** — scope to `basin = 'NA'` and `season >= 1980`; cast the STRING season to INT; convert placeholder codes (`NOT_NAMED` → NULL, non-positive wind/pressure → NULL) so aggregates stay correct.
2. **Derive geography** — spatial join to Census polygons (`ST_DWITHIN(..., 150000)`) to produce state-level exposure.
3. **Build dimensions** — `CREATE TABLE AS SELECT` for `dim_date`, `dim_storm`, `dim_state`.
4. **Build the fact table** — grain: **one row per (storm observation, nearby state) pair**.

## Star schema

![Star Schema](docs/star_schema.png)

| Table | Role | Grain / notes |
|---|---|---|
| `fact_storm_observation` | Fact | One row per (observation, nearby state); measures: wind, pressure, category, distance-to-land |
| `dim_storm` | Dimension | One row per storm event (not per observation); peak category |
| `dim_state` | Dimension | State → Region → Country roll-up |
| `dim_date` | Dimension | Day → Month → Quarter → Year, hurricane-season flag |

## The five business questions (SQL)

Answered in `sql/02_business_questions.sql`:

1. **Baseline** — which states have the highest frequency and intensity of exposure since 1980, and how do the regions compare? *(highest priority — sets the baseline)*
2. **Trend** — how has average storm intensity trended by region over time?
3. **Rising risk** — which states show the steepest rise in exposure (rolling 10-year averages)? *(signals where reserves should grow)*
4. **Distance** — how does intensity vary with distance-to-land, and does it differ by region (e.g., FL vs. NE)?
5. **Early warning** — which states have exposure disproportionate to their historical baseline? *(flag for reserve adjustment)*

## Data sources

- **NOAA Hurricane Tracks** — `bigquery-public-data.noaa_hurricanes.hurricanes` (IBTrACS; 716K rows globally). One row per 6-hourly storm observation.
- **US Census State Boundaries** — `bigquery-public-data.geo_us_boundaries.states` (GEOGRAPHY polygons), used to derive which states each storm threatened.

## Data-quality handling

- **Era consistency** — pre-1980 records came from ship/landfall reports (lower confidence), so the build filters to `season >= 1980` (satellite era).
- **Type & code cleanup** — `SAFE_CAST` the STRING season; `NOT_NAMED` → NULL so unnamed storms aren't grouped as one.
- **Missing values** — zero/negative wind, pressure, and distance codes are converted to NULL before aggregation, so `AVG`/`MAX` exclude them rather than propagating bad values.

---

## Repository structure

```
hurricane-risk-data-warehouse/
├── sql/
│   ├── 01_build_warehouse.sql    # ELT: scope, spatial join, dimensions, fact table
│   └── 02_business_questions.sql # the 5 prioritized analytical queries
├── docs/
│   └── star_schema.png           # schema diagram
└── README.md
```

## Notes

- This warehouse covers **hazard only** — no policy, insured-value, or claims data — so it supports *relative* risk comparison, not dollar-loss estimation.
- The SQL targets **Google BigQuery** (uses `ST_DWITHIN`, `ST_GEOGPOINT`, `SAFE_CAST`, and standard window functions). The modeling approach transfers directly to any dimensional warehouse.
- Full written report (business definition, ETL detail, and results) was produced for the course; this repo focuses on the warehouse design and queries.
