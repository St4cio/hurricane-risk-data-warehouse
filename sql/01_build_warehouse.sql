-- ============================================================
-- Hurricane Risk Data Warehouse
-- Star-schema build on Google BigQuery (ELT pattern)
-- CIS 5430 — Databases & Data Warehousing, Cal State LA
-- ============================================================
-- Scenario: a property & casualty insurer's catastrophe-risk team
-- needs a consistent state-level view of how often and how intensely
-- hurricanes have threatened each U.S. state since 1980, to price
-- premiums and set reserves state by state.
--
-- "Exposure" = a storm observation within 150 km of a state border
-- (hazard proximity, not landfall or dollar loss).
--
-- Sources (BigQuery public datasets):
--   bigquery-public-data.noaa_hurricanes.hurricanes      (NOAA IBTrACS)
--   bigquery-public-data.geo_us_boundaries.states        (Census polygons)
--
-- Pattern: ELT — the data already lives in BigQuery, so we query the
-- public tables and do every transformation in SQL inside BigQuery.
-- ============================================================


-- ------------------------------------------------------------
-- STAGE 1: Scope the raw storm data
-- North Atlantic basin, satellite era (season >= 1980),
-- hurricane-strength observations only (Saffir-Simpson 1-5).
-- Clean up types and missing-value codes.
-- ------------------------------------------------------------
CREATE OR REPLACE TABLE warehouse.stg_storm_obs AS
SELECT
    sid                                           AS storm_id,
    NULLIF(name, 'NOT_NAMED')                     AS storm_name,  -- unnamed -> NULL, don't group as one storm
    SAFE_CAST(season AS INT64)                    AS season,      -- source season is STRING
    nature                                        AS storm_nature,
    iso_time                                      AS obs_time,
    latitude,
    longitude,
    -- missing-value codes -> NULL so AVG/MAX exclude them cleanly
    IF(usa_wind     > 0, usa_wind,     NULL)      AS wind_kt,
    IF(usa_pressure > 0, usa_pressure, NULL)      AS pressure_mb,
    usa_sshs                                      AS saffir_simpson,
    IF(dist2land >= 0, dist2land, NULL)           AS dist2land_km
FROM `bigquery-public-data.noaa_hurricanes.hurricanes`
WHERE basin = 'NA'
  AND SAFE_CAST(season AS INT64) >= 1980
  AND usa_sshs BETWEEN 1 AND 5;


-- ------------------------------------------------------------
-- STAGE 2: Derive state-level exposure (the engineered attribute)
-- The raw storm table has NO state field. We spatially join each
-- storm observation to Census state polygons with a 150 km buffer.
-- This creates the state/region exposure that every business
-- question depends on.
-- ------------------------------------------------------------
CREATE OR REPLACE TABLE warehouse.stg_storm_state AS
SELECT
    o.*,
    s.state_name,
    s.state                                       AS state_abbr
FROM warehouse.stg_storm_obs o
JOIN `bigquery-public-data.geo_us_boundaries.states` s
  ON ST_DWITHIN(
        ST_GEOGPOINT(o.longitude, o.latitude),    -- storm point
        s.state_geom,                             -- state polygon
        150000                                    -- 150 km, in meters
     );


-- ------------------------------------------------------------
-- STAGE 3: Dimension tables (CTAS)
-- ------------------------------------------------------------

-- dim_date  (Day -> Month -> Quarter -> Year roll-up)
CREATE OR REPLACE TABLE warehouse.dim_date AS
SELECT DISTINCT
    DATE(obs_time)                                AS date_key,
    EXTRACT(YEAR    FROM obs_time)                AS year,
    EXTRACT(QUARTER FROM obs_time)                AS quarter,
    EXTRACT(MONTH   FROM obs_time)                AS month,
    EXTRACT(DAY     FROM obs_time)                AS day,
    EXTRACT(MONTH FROM obs_time) BETWEEN 6 AND 11 AS is_hurricane_season  -- Jun-Nov
FROM warehouse.stg_storm_state;

-- dim_storm  (one row per storm event, not per observation)
CREATE OR REPLACE TABLE warehouse.dim_storm AS
SELECT
    storm_id                                      AS storm_key,
    ANY_VALUE(storm_name)                         AS storm_name,
    ANY_VALUE(season)                             AS season,
    ANY_VALUE(storm_nature)                        AS storm_nature,
    MAX(saffir_simpson)                           AS peak_category   -- strongest point reached
FROM warehouse.stg_storm_state
GROUP BY storm_id;

-- dim_state  (State -> Region -> Country roll-up)
CREATE OR REPLACE TABLE warehouse.dim_state AS
SELECT DISTINCT
    state_abbr                                    AS state_key,
    state_name,
    CASE
        WHEN state_abbr IN ('ME','NH','MA','RI','CT','NY')      THEN 'Northeast'
        WHEN state_abbr IN ('NJ','DE','MD','VA','DC','PA')      THEN 'Mid-Atlantic'
        WHEN state_abbr IN ('NC','SC','GA')                     THEN 'Southeast'
        WHEN state_abbr IN ('FL')                               THEN 'Florida'
        WHEN state_abbr IN ('AL','MS','LA','TX')                THEN 'Gulf Coast'
        ELSE 'Other'
    END                                           AS region,
    'USA'                                         AS country
FROM warehouse.stg_storm_state;


-- ------------------------------------------------------------
-- STAGE 4: Fact table
-- Grain: one row per (storm observation, nearby state) pair.
-- ------------------------------------------------------------
CREATE OR REPLACE TABLE warehouse.fact_storm_observation AS
SELECT
    ss.storm_id                                   AS storm_key,
    ss.state_abbr                                 AS state_key,
    DATE(ss.obs_time)                             AS date_key,
    ss.wind_kt,
    ss.pressure_mb,
    ss.saffir_simpson,
    ss.dist2land_km,
    ss.latitude,
    ss.longitude
FROM warehouse.stg_storm_state ss;
