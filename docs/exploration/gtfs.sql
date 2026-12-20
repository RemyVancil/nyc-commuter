-- Design decisions based on these findings are in ../design.md (see "Key decisions").

---------------------------------------------------
-- QUESTION: How many parent stations are there? --
---------------------------------------------------
-- 496 parent stations.
-- 992 platforms.
-- The platform count being double that of the parent stations makes sense, since this indicates direction of travel.
-- Platform IDs are per direction, not per line (e.g. 120N serves the 1, 2, and 3 at 96 St), so a platform alone is not enough for a graph node: it also needs the route.
SELECT location_type, COUNT(*) AS n
FROM stops
GROUP BY location_type
ORDER BY location_type;

--------------------------------------------------
-- QUESTION: Which service_ids run on weekdays? --
--------------------------------------------------
-- calendar.txt indicates regular service for all given days in the date range.
-- calendar_dates.txt flags exceptions (removed weekday service on several holidays, replaced with a Sunday or Saturday schedule).
-- service_ids are Saturday, Sunday, or Weekday.
-- Important for specific travel days, but this project is scoped to a median weekday case.
SELECT * FROM calendar;
SELECT * FROM read_csv(getvariable('gtfs') || 'calendar_dates.txt');

----------------------------------------------------------------------------
-- QUESTION: How many (station, route) pairs have weekday 7-10am service? --
----------------------------------------------------------------------------
-- 925 station route pairs.
-- 496 stations served.
-- Splitting by direction increases this to 1671 (see the next query).
-- Note that 6X, 7X, and FX (express variants) and Staten Island railway appear as separate entries.
-- Normal routes and their express variants get separate route nodes (see Key decisions in design.md).
-- The tradeoff is that separate nodes will overestimate the wait where both stop and you can take either.
-- Merged nodes risk combining the express's frequency with stops the express skips.
SELECT COUNT(*) AS station_route_pairs,
       COUNT(DISTINCT parent_station) AS stations_served
FROM (
  SELECT DISTINCT s.parent_station, t.route_id
  FROM stop_times st
  JOIN trips t ON t.trip_id = st.trip_id      -- which route and service day is this trip?
  JOIN stops s ON s.stop_id = st.stop_id      -- platform -> its parent station
  WHERE t.service_id = 'Weekday'
    AND secs(st.departure_time) BETWEEN 7 * 3600 AND 10 * 3600
);

-- Replacing the parent stations with platform IDs, we get 1671 (platform, route) pairs (a little under twice the station route pairs) and 989 platforms served.
-- Without the Staten Island Railway: 1629 pairs across 475 stations.
SELECT COUNT(*) AS stop_route_pairs,
       COUNT(DISTINCT stop_id) AS stops_served
FROM (
  SELECT DISTINCT s.stop_id, t.route_id
  FROM stop_times st
  JOIN trips t ON t.trip_id = st.trip_id
  JOIN stops s ON s.stop_id = st.stop_id
  WHERE t.service_id = 'Weekday'
    AND secs(st.departure_time) BETWEEN 7 * 3600 AND 10 * 3600
);

-----------------------------------------------------------
-- QUESTION: How much does 14 St -> 34 St on the 1 vary? --
-----------------------------------------------------------
-- Across 40 trips, minimum, median, mean, and max of 4.5 minutes.
-- Not a lot of variance here, but of course a timetable is an idealized version of what a train does and does not account for real-world movements.
-- Seems like median vs mean for ride edges doesn't make much of a difference.
-- Accuracy target should be described as "scheduled baseline travel time", not real-world runtime.
-- We probably should make sure we perform our validation against a future weekday to avoid conflicts with real-life delays
SELECT COUNT(*) AS trips, MIN(mins), MEDIAN(mins), AVG(mins), MAX(mins)
FROM (
  SELECT (secs(b.arrival_time) - secs(a.departure_time)) / 60.0 AS mins
  FROM stop_times a
  JOIN stop_times b
    ON b.trip_id = a.trip_id                              -- same physical train...
   AND b.stop_sequence::INT > a.stop_sequence::INT        -- ...at a later stop
  JOIN trips t ON t.trip_id = a.trip_id
  WHERE a.stop_id = '132N' AND b.stop_id = '128N'         -- 14 St -> 34 St-Penn, northbound
    AND t.route_id = '1' AND t.service_id = 'Weekday'
    AND secs(a.departure_time) BETWEEN 7 * 3600 AND 10 * 3600
);

-----------------------------------------------------------------------------
-- QUESTION: How much does an express 96 St -> Times Square on the 2 vary? --
-----------------------------------------------------------------------------
-- Across 30 trips, min of 7 minutes, med of 7.5, avg of 7.35, and max of 8.
-- Within 7–10am, the run time stays at 7–8 minutes, so one median across the window is fine.
SELECT COUNT(*) AS trips, MIN(mins), MEDIAN(mins), AVG(mins), MAX(mins)
FROM (
  SELECT (secs(b.arrival_time) - secs(a.departure_time)) / 60.0 AS mins
  FROM stop_times a
  JOIN stop_times b
    ON b.trip_id = a.trip_id                              -- same physical train...
   AND b.stop_sequence::INT > a.stop_sequence::INT        -- ...at a later stop
  JOIN trips t ON t.trip_id = a.trip_id
  WHERE a.stop_id = '120S' AND b.stop_id = '127S'         -- 96 St -> Times Square, southbound
    AND t.route_id = '2' AND t.service_id = 'Weekday'
    AND secs(a.departure_time) BETWEEN 7 * 3600 AND 10 * 3600
);

-- When querying for different times of day, looks like we still have mins and maxs mostly clustered around 7-8 minutes, EXCEPT for very late hours (~12am-4am)
SELECT hr, COUNT(*) AS trips, MIN(mins) AS min_mins, MEDIAN(mins) AS med_mins, ROUND(AVG(mins), 2) AS avg_mins, MAX(mins) AS max_mins
FROM (
  SELECT
    secs(a.departure_time) // 3600 AS hr,
    (secs(b.arrival_time) - secs(a.departure_time)) / 60.0 AS mins
  FROM stop_times a
  JOIN stop_times b
    ON b.trip_id = a.trip_id
   AND b.stop_sequence::INT > a.stop_sequence::INT
  JOIN trips t ON t.trip_id = a.trip_id
  WHERE a.stop_id = '120S'
    AND b.stop_id = '127S'
    AND t.route_id = '2'
    AND t.service_id = 'Weekday'
)
GROUP BY hr
ORDER BY hr;

--------------------------------------------------------
-- QUESTION: How regular are the gaps between trains? --
--------------------------------------------------------
-- Across 29 rows:
-- Minimum gap of 3.5 minutes
-- Median gap of 6.5
-- Mean gap of 6.1034
-- Max gap of 9.5
-- SD of 1.43
-- Naive wait time is 3.05, while random wait is 3.22
-- (The variance to mean correction is σ² / (2μ), where σ is the standard deviation of the gaps, and μ the average gap, 1.43² / (2 × 6.1) ≈ 0.17 here)
WITH deps AS (
  SELECT secs(st.departure_time) AS dep
  FROM stop_times st
  JOIN trips t ON t.trip_id = st.trip_id
  WHERE st.stop_id = '120S' AND t.route_id = '2' AND t.service_id = 'Weekday'
    AND secs(st.departure_time) BETWEEN 7 * 3600 AND 10 * 3600
),
gaps AS (
  SELECT (dep - LAG(dep) OVER (ORDER BY dep)) / 60.0 AS gap
  FROM deps
)
SELECT COUNT(gap) AS n, MIN(gap), MEDIAN(gap), AVG(gap) AS mean_gap, MAX(gap),
       STDDEV_POP(gap)                    AS sd,
       AVG(gap) / 2                       AS naive_wait,
       AVG(gap * gap) / (2 * AVG(gap))    AS random_arrival_wait
FROM gaps;

-- Same question as above, but a less-frequently operating line (the Z).
-- Across 5 rows:
-- Minimum gap of 9.5 minutes
-- Median gap of 10
-- Mean gap of 10.2
-- Max gap of 11
-- SD of .509
-- Naive wait time is 5.1, while random wait is 5.11
-- (.509² / (2 × 10.2) ≈ 0.0127)
-- So it looks like there is very little difference between naive wait and random arrival for our purposes.
-- There may be more of a difference later, but for the peak commute hours we're modeling I don't see much of a difference.
WITH deps AS (
  SELECT secs(st.departure_time) AS dep
  FROM stop_times st
  JOIN trips t ON t.trip_id = st.trip_id
  WHERE st.stop_id = 'J27S' AND t.route_id = 'Z' AND t.service_id = 'Weekday'
    AND secs(st.departure_time) BETWEEN 7 * 3600 AND 10 * 3600
),
gaps AS (
  SELECT (dep - LAG(dep) OVER (ORDER BY dep)) / 60.0 AS gap
  FROM deps
)
SELECT COUNT(gap) AS n, MIN(gap), MEDIAN(gap), AVG(gap) AS mean_gap, MAX(gap),
       STDDEV_POP(gap)                    AS sd,
       AVG(gap) / 2                       AS naive_wait,
       AVG(gap * gap) / (2 * AVG(gap))    AS random_arrival_wait
FROM gaps;

-- Checking every line at once
-- 1536 pairs
-- 0.205 median_correction
-- 0.442 p90_correction
-- 12.447 worst
-- Worst at J @ J14S
WITH d AS (
  SELECT st.stop_id, t.route_id, secs(st.departure_time) AS dep
  FROM stop_times st JOIN trips t ON t.trip_id = st.trip_id
  WHERE t.service_id = 'Weekday' AND secs(st.departure_time) BETWEEN 7 * 3600 AND 10 * 3600
),
g AS (
  SELECT stop_id, route_id,
         (dep - LAG(dep) OVER (PARTITION BY stop_id, route_id ORDER BY dep)) / 60.0 AS gap
  FROM d
),
s AS (
  SELECT stop_id, route_id, AVG(gap) / 2 AS naive, AVG(gap * gap) / (2 * AVG(gap)) AS rnd
  FROM g GROUP BY ALL HAVING COUNT(gap) >= 3
)
SELECT COUNT(*) AS pairs,
       MEDIAN(rnd - naive)                              AS median_correction,
       quantile_cont(rnd - naive, 0.9)                  AS p90_correction,
       MAX(rnd - naive)                                 AS worst,
       arg_max(route_id || ' @ ' || stop_id, rnd - naive) AS worst_at
FROM s;

-- Given that the worst case is the J line at J14S, let's look at every train at that platform between 6 and 11am + its route
-- Interestingly, the J serves this station through 7:15, then the Z takes over from 7:27 to 8:18, then the J is back.
-- The J still runs in between, it just skips this stop.
SELECT st.departure_time, t.route_id
FROM stop_times st JOIN trips t ON t.trip_id = st.trip_id
WHERE st.stop_id = 'J14S' AND t.service_id = 'Weekday'
  AND secs(st.departure_time) BETWEEN 6 * 3600 AND 11 * 3600
ORDER BY 1;

-------------------------------
-- What is in transfers.txt? --
-------------------------------
-- Within one station vs. between connected stations
-- Same station: 463
-- Not same station: 150
-- Transfer IDs are parent stations (confirmed below), so each row expands into edges between the route nodes at those stations
SELECT from_stop_id = to_stop_id AS same_station, COUNT(*) AS n
FROM transfers GROUP BY ALL;

-- Examples between stations, with names
-- Looks like 14 St on the 1 connects to both 14 St D19 and 6 Av L02, forming a single complex
SELECT f.stop_name AS from_name, x.from_stop_id, t.stop_name AS to_name, x.to_stop_id, x.min_transfer_time
FROM transfers x
JOIN stops f ON f.stop_id = x.from_stop_id
JOIN stops t ON t.stop_id = x.to_stop_id
WHERE x.from_stop_id <> x.to_stop_id
ORDER BY f.stop_name
LIMIT 20;

-- Rows are directed, but every pair is listed both ways, so I can load them as directed edges as-is.
-- This query shows all 613 rows reference parent stations (location_type = 1)...
SELECT s.location_type, COUNT(*) FROM transfers x
LEFT JOIN stops s ON s.stop_id = x.from_stop_id GROUP BY ALL;

-- ...while this one returns 0
SELECT COUNT(*) AS missing_reverse FROM transfers x
WHERE x.from_stop_id <> x.to_stop_id
  AND NOT EXISTS (SELECT 1 FROM transfers y
                  WHERE y.from_stop_id = x.to_stop_id AND y.to_stop_id = x.from_stop_id);

-----------------------------------------
-- How are transfer times distributed? --
-----------------------------------------
-- 000 secs : 59 (probably means that two lines share an island platform or require almost no walking to transfer between them)
-- 090 secs : 4
-- 180 secs : 504
-- 240 secs : 2
-- 300 secs : 40
-- 420 secs : 4
-- Big takeaway: need to read the transfer time for each station from this file instead of assuming 180 seconds flat (though that can still be used as a default case).
SELECT min_transfer_time::INT AS secs, COUNT(*) AS n
FROM transfers GROUP BY ALL ORDER BY secs;

-----------------------------
-- Staten Island edge case --
-----------------------------
-- A separate rail network on the graph, and with the ferry being out of scope, it is unreachable from a Manhattan office.
SELECT DISTINCT x.* FROM transfers x
JOIN stops p ON p.parent_station = x.from_stop_id
JOIN stop_times st ON st.stop_id = p.stop_id
JOIN trips t ON t.trip_id = st.trip_id
WHERE t.route_id = 'SI' AND x.from_stop_id <> x.to_stop_id;   -- 0 rows = isolated network

-------------------------------------------------
-- What kinds of neighborhood areas are there? --
-------------------------------------------------
-- ntatype 0 : 197 (Residential)
-- ntatype 5 : 1 (Rikers Island)
-- ntatype 6 : 8 (Other special areas, e.g. Brooklyn Navy Yard)
-- ntatype 7 : 14 (Cemetery)
-- ntatype 8 : 2 (Airport)
-- ntatype 9 : 40 (Park)
SELECT ntatype, COUNT(*) AS n, any_value(ntaname) AS example
FROM neighborhoods
GROUP BY ntatype
ORDER BY ntatype;

SELECT ntaname FROM neighborhoods
WHERE ntatype = '6';
