-- ============================================================
-- Hurricane Risk Data Warehouse — Analytical Queries
-- The five prioritized business questions, answered against the
-- star schema (fact_storm_observation + dim_storm/state/date).
-- ============================================================

-- ------------------------------------------------------------
-- Q1 (highest priority): Which states have had the highest
-- frequency and intensity of storm exposure since 1980, and how
-- do the regions compare? (Sets each state's exposure baseline.)
-- ------------------------------------------------------------
SELECT
    st.region,
    st.state_name,
    COUNT(DISTINCT f.storm_key)        AS distinct_storms,     -- frequency
    ROUND(AVG(f.wind_kt), 1)           AS avg_wind_kt,         -- intensity
    MAX(f.wind_kt)                     AS max_wind_kt,
    ROUND(AVG(f.saffir_simpson), 2)    AS avg_category
FROM warehouse.fact_storm_observation f
JOIN warehouse.dim_state st ON f.state_key = st.state_key
GROUP BY st.region, st.state_name
ORDER BY distinct_storms DESC, avg_wind_kt DESC;


-- ------------------------------------------------------------
-- Q2: How has average storm intensity (peak sustained wind)
-- trended by region over time? (Slice by region, trend by year.)
-- ------------------------------------------------------------
SELECT
    st.region,
    d.year,
    ROUND(AVG(f.wind_kt), 1)           AS avg_wind_kt,
    COUNT(DISTINCT f.storm_key)        AS distinct_storms
FROM warehouse.fact_storm_observation f
JOIN warehouse.dim_state st ON f.state_key = st.state_key
JOIN warehouse.dim_date  d  ON f.date_key  = d.date_key
GROUP BY st.region, d.year
ORDER BY st.region, d.year;


-- ------------------------------------------------------------
-- Q3: Which states show the steepest rise in exposure, measured
-- by rolling 10-year averages? (Signal for reserve growth.)
-- ------------------------------------------------------------
WITH yearly AS (
    SELECT
        f.state_key,
        d.year,
        COUNT(DISTINCT f.storm_key) AS storms
    FROM warehouse.fact_storm_observation f
    JOIN warehouse.dim_date d ON f.date_key = d.date_key
    GROUP BY f.state_key, d.year
)
SELECT
    st.state_name,
    y.year,
    y.storms,
    ROUND(AVG(y.storms) OVER (
        PARTITION BY y.state_key
        ORDER BY y.year
        ROWS BETWEEN 9 PRECEDING AND CURRENT ROW   -- rolling 10-year avg
    ), 2)                              AS rolling_10yr_avg
FROM yearly y
JOIN warehouse.dim_state st ON y.state_key = st.state_key
ORDER BY st.state_name, y.year;


-- ------------------------------------------------------------
-- Q4: How does storm intensity vary with distance to land, and
-- does the relationship differ between regions (e.g., FL vs NE)?
-- (Dice: region x distance band.)
-- ------------------------------------------------------------
SELECT
    st.region,
    CASE
        WHEN f.dist2land_km <  50 THEN '0-50 km'
        WHEN f.dist2land_km < 150 THEN '50-150 km'
        ELSE '150+ km'
    END                                AS distance_band,
    ROUND(AVG(f.wind_kt), 1)           AS avg_wind_kt,
    COUNT(*)                           AS observations
FROM warehouse.fact_storm_observation f
JOIN warehouse.dim_state st ON f.state_key = st.state_key
WHERE f.dist2land_km IS NOT NULL
GROUP BY st.region, distance_band
ORDER BY st.region, distance_band;


-- ------------------------------------------------------------
-- Q5: Which states/regions have exposure disproportionate to
-- their historical baseline? (Early warning for reserve adj.)
-- Compares each state's recent decade vs its long-run average.
-- ------------------------------------------------------------
WITH per_state_year AS (
    SELECT f.state_key, d.year, COUNT(DISTINCT f.storm_key) AS storms
    FROM warehouse.fact_storm_observation f
    JOIN warehouse.dim_date d ON f.date_key = d.date_key
    GROUP BY f.state_key, d.year
),
baselines AS (
    SELECT
        state_key,
        AVG(storms)                                               AS long_run_avg,
        AVG(IF(year >= 2014, storms, NULL))                       AS recent_decade_avg
    FROM per_state_year
    GROUP BY state_key
)
SELECT
    st.state_name,
    st.region,
    ROUND(b.long_run_avg, 2)           AS long_run_avg,
    ROUND(b.recent_decade_avg, 2)      AS recent_decade_avg,
    ROUND(b.recent_decade_avg - b.long_run_avg, 2) AS exposure_delta
FROM baselines b
JOIN warehouse.dim_state st ON b.state_key = st.state_key
ORDER BY exposure_delta DESC;
