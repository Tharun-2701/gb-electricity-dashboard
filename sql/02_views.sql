-- Reporting views. Dates and hours are UK local time (Europe/London).
DROP VIEW IF EXISTS energy.v_load_check, energy.v_monthly_summary,
    energy.v_daily_generation, energy.v_date, energy.v_half_hour;

-- One row per half hour: price, carbon intensity and generation mix.
CREATE VIEW energy.v_half_hour AS
WITH mix AS (
    SELECT period_start,
           sum(pct) FILTER (WHERE fuel = 'wind')                      AS wind_pct,
           sum(pct) FILTER (WHERE fuel = 'solar')                     AS solar_pct,
           sum(pct) FILTER (WHERE fuel IN ('wind', 'solar', 'hydro')) AS wind_solar_hydro_pct,
           sum(pct) FILTER (WHERE fuel = 'gas')                       AS gas_pct
    FROM energy.generation_mix
    GROUP BY period_start
), periods AS (
    SELECT period_start FROM mix
    UNION SELECT period_start FROM energy.carbon_intensity
    UNION SELECT period_start FROM energy.market_price
)
SELECT p.period_start,
       (p.period_start AT TIME ZONE 'Europe/London')::date                   AS local_date,
       extract(hour FROM p.period_start AT TIME ZONE 'Europe/London')::int   AS local_hour,
       CASE WHEN mp.volume_mwh > 0 THEN mp.price_gbp_mwh END                 AS price_gbp_mwh,
       ci.actual_gco2                                                        AS carbon_gco2_kwh,
       m.wind_pct, m.solar_pct, m.wind_solar_hydro_pct, m.gas_pct,
       CASE WHEN m.wind_pct < 10 THEN '0-10%'
            WHEN m.wind_pct < 20 THEN '10-20%'
            WHEN m.wind_pct < 30 THEN '20-30%'
            WHEN m.wind_pct < 40 THEN '30-40%'
            WHEN m.wind_pct < 50 THEN '40-50%'
            WHEN m.wind_pct >= 50 THEN '50%+' END                            AS wind_band
FROM periods p
LEFT JOIN mix m                      USING (period_start)
LEFT JOIN energy.carbon_intensity ci USING (period_start)
LEFT JOIN energy.market_price mp     USING (period_start);

-- One row per calendar day.
CREATE VIEW energy.v_date AS
SELECT d::date                             AS date,
       date_trunc('month', d)::date        AS month_start,
       extract(year FROM d)::int           AS year
FROM (SELECT min(local_date) AS lo, max(local_date) AS hi FROM energy.v_half_hour) r,
     generate_series(r.lo::timestamp, r.hi::timestamp, interval '1 day') AS d;

-- Energy per day and fuel. MW is a half-hour average, so MWh = MW * 0.5.
CREATE VIEW energy.v_daily_generation AS
SELECT (g.period_start AT TIME ZONE 'Europe/London')::date AS local_date,
       coalesce(f.fuel_name, g.fuel_code)                  AS fuel_name,
       coalesce(f.category, 'Unmapped')                    AS category,
       sum(g.mw) * 0.5 / 1000                              AS gwh
FROM energy.generation g
LEFT JOIN energy.fuel f USING (fuel_code)
GROUP BY 1, 2, 3;

CREATE VIEW energy.v_monthly_summary AS
WITH h AS (
    SELECT date_trunc('month', local_date)::date AS month_start,
           avg(price_gbp_mwh)        AS avg_price_gbp_mwh,
           avg(carbon_gco2_kwh)      AS avg_carbon_gco2_kwh,
           avg(wind_solar_hydro_pct) AS avg_wind_solar_hydro_pct,
           count(DISTINCT local_date) AS days
    FROM energy.v_half_hour GROUP BY 1
), g AS (
    SELECT date_trunc('month', local_date)::date AS month_start,
           sum(gwh)                                       AS total_gwh,
           sum(gwh) FILTER (WHERE category = 'Wind')      AS wind_gwh,
           sum(gwh) FILTER (WHERE category = 'Gas')       AS gas_gwh
    FROM energy.v_daily_generation GROUP BY 1
)
SELECT month_start, days, round(total_gwh, 1) AS total_gwh, round(wind_gwh, 1) AS wind_gwh,
       round(gas_gwh, 1) AS gas_gwh, round(avg_price_gbp_mwh, 2) AS avg_price_gbp_mwh,
       round(avg_carbon_gco2_kwh, 1) AS avg_carbon_gco2_kwh,
       round(avg_wind_solar_hydro_pct, 1) AS avg_wind_solar_hydro_pct
FROM h FULL JOIN g USING (month_start)
ORDER BY month_start;

-- Data quality: half hours present per day against the number expected
-- (46 or 50 on clock-change days, otherwise 48). low_readings counts half hours
-- when total generation is implausibly low (under 15 GW), which happens when the
-- Elexon feed drops out. Those values are kept as published.
-- Returns only days with a gap or a low reading.
CREATE VIEW energy.v_load_check AS
WITH expected AS (
    SELECT date, (extract(epoch FROM (date + 1)::timestamp AT TIME ZONE 'Europe/London'
                                   - date::timestamp AT TIME ZONE 'Europe/London') / 1800)::int AS expected
    FROM energy.v_date
), h AS (
    SELECT local_date AS date, count(price_gbp_mwh) AS price, count(carbon_gco2_kwh) AS carbon,
           count(wind_pct) AS mix
    FROM energy.v_half_hour GROUP BY 1
), g AS (
    SELECT (period_start AT TIME ZONE 'Europe/London')::date AS date,
           count(*) AS generation, count(*) FILTER (WHERE total_mw < 15000) AS low_readings
    FROM (SELECT period_start, sum(mw) AS total_mw FROM energy.generation GROUP BY 1) t
    GROUP BY 1
)
SELECT e.date, e.expected, coalesce(g.generation, 0) AS generation,
       coalesce(h.price, 0) AS price, coalesce(h.carbon, 0) AS carbon, coalesce(h.mix, 0) AS mix,
       coalesce(g.low_readings, 0) AS low_readings
FROM expected e LEFT JOIN h USING (date) LEFT JOIN g USING (date)
WHERE (coalesce(g.generation, 0), coalesce(h.price, 0), coalesce(h.carbon, 0), coalesce(h.mix, 0))
      IS DISTINCT FROM (e.expected::bigint, e.expected::bigint, e.expected::bigint, e.expected::bigint)
   OR g.low_readings > 0
ORDER BY e.date;
