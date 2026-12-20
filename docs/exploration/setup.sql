-- Loads the MTA subway GTFS feed and the NYC neighborhood (NTA) boundaries into DuckDB views so the exploration queries in gtfs.sql can be run against them.
--
--   1. Download the data:
--        - MTA regular subway GTFS (zip, not the "supplemented" feed): https://www.mta.info/developers
--        - Unzip it into a folder.
--        - 2020 Neighborhood Tabulation Areas as GeoJSON: https://data.cityofnewyork.us (dataset 9nt8-h7nd)
--   2. Point the two variables below at your local copies.
--   3. Start DuckDB from this folder with the views preloaded:
--        duckdb -init setup.sql
--      then paste queries from gtfs.sql, or run the whole file non-interactively:
--        duckdb -init setup.sql -f gtfs.sql

SET VARIABLE gtfs = 'C:/Users/rforr/dev/nyc-commuter-resources/gtfs_subway/';
SET VARIABLE nta = 'C:/Users/rforr/dev/nyc-commuter-resources/2020_Neighborhood_Tabulation_Areas_(NTAs)_20261205.geojson';

CREATE VIEW stops         AS SELECT * FROM read_csv(getvariable('gtfs') || 'stops.txt',      all_varchar = true);
CREATE VIEW trips         AS SELECT * FROM read_csv(getvariable('gtfs') || 'trips.txt',      all_varchar = true);
CREATE VIEW stop_times    AS SELECT * FROM read_csv(getvariable('gtfs') || 'stop_times.txt', all_varchar = true);
CREATE VIEW calendar      AS SELECT * FROM read_csv(getvariable('gtfs') || 'calendar.txt',   all_varchar = true);
CREATE VIEW transfers     AS SELECT * FROM read_csv(getvariable('gtfs') || 'transfers.txt',  all_varchar = true);
CREATE VIEW neighborhoods AS SELECT * FROM read_json(getvariable('nta'));

-- "25:14:00" -> seconds since midnight (90840). Works past 24:00, unlike a TIME type.
CREATE MACRO secs(t) AS
  split_part(t, ':', 1)::INT * 3600 + split_part(t, ':', 2)::INT * 60 + split_part(t, ':', 3)::INT;