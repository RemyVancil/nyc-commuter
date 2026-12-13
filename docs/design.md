# NYC Commuter Design Doc

## Core goal
Given an office location, rank every NYC neighborhood by its estimated door-to-door subway commute time, and show the results on a map.

## Non-goals
In order to keep the project scope manageable, the following are out of scope:
- No turn-by-turn directions.
- Subway only: no buses, PATH, LIRR, or ferries.
- No live delays.
- No user logins.

## Key metrics
- Median error ≤ 5 minutes against the MTA Trip Planner or Google Maps for an 8:30am weekday departure time (tested manually, using trips selected to be spread across boroughs, some with transfers).
- Ranking all neighborhoods for one office takes < 200ms on the server.
- CI runs on every PR; routing tested on hand-built graphs with known answers.
- Can be accessed on a live URL.

## Assumptions and limitations
- We'll be modeling weekday morning peak service (representing average service over a ~7-10am weekday time window).
- We're assuming straight-line walking, which might add some error compared to actual conditions.
- Elevators, accessibility, and planned service changes are being ignored for now.

## Data sources
- [MTA developer resources page](https://www.mta.info/developers)
  - Regular GTFS, not supplemented (the supplemented feed adds service changes for the next 7 calendar days).
  - Updated a few times a year.
  - Subject to [terms and conditions](https://www.mta.info/developers/terms-and-conditions).
- [GTFS documentation](https://gtfs.org/documentation/overview/)
- [NYC Open Data Neighborhood Tabulation Areas](https://data.cityofnewyork.us/City-Government/2020-Neighborhood-Tabulation-Areas-NTAs-/9nt8-h7nd/about_data)

## Routing algorithm (and alternatives)
For the purposes of this project, we'll be using Dijkstra's algorithm:
- Explores our subway map as a weighted graph (with edges representing travel time), using a priority queue to expand the node with the smallest cumulative cost.
- General-purpose greedy algorithm for handling weighted graphs, and the simplest one that meets our requirements.
- Doesn't work with negative weights, which is not a consideration here since edges are travel times, which are never negative.
- The model is a static graph with average travel times: even though time-dependent Dijkstra's could dynamically handle live delays, these are out of scope for the project, whose purpose is neighborhood rankings for a median commute rather than daily use.
- Also unsuited for more granular criteria (e.g. fewer transfers, specific departure windows) but these are outside of the project scope.

Alternative routing algorithms:
- RAPTOR: good for Pareto-optimization when criteria other than arrival time need to be considered.
- CSA: good for finding the earliest arrival time possible by querying transit schedules.

Why we're using Dijkstra's instead:
- We are reverse searching with one destination and many origins (trains go from A to B, so a search from an office has to follow edges backwards). Dijkstra's has a worst-case time complexity of O((V+E) log V) with V ≈ 500, and a single run from the office gives the time from every station at once, instead of a separate search for each of the 197 residential neighborhoods.
- RAPTOR and CSA operate on exact timetables, which is overhead we don't need for a typical commute. We're not designing for an exact departure time, so the model here is sufficient.
- Dijkstra's is simpler to implement and test, and therefore well-suited for a v1: if we decide that the model's error is too high post-validation, we can adopt a different algorithm.

## Data Model
- Nodes
- Ride edges
- Waiting
- Transfers
- Walking
- Neighborhood points
- Precompute or not

## Architecture
GTFS zip → Ingest console app → graph file → API loads it into memory → web map

No need for a database, as the data is small enough to keep in memory.

## API endpoint
We'll build out a GET endpoint for a given location (e.g. GET /api/commute?lat=X&lng=Y), with a ranking of neighborhoods being returned as a JSON.
- An example response (sorted by minutes) might be: [{"neighborhood": "Williamsburg","minutes": 21,"route": "L train to Union Square"},{"neighborhood": "Astoria","minutes": 28,"route": "N/W train to 14 St-Union Sq"}]
- Example error cases: invalid parameters, a location outside NYC.
- Example 200 OK response: location with no station within walking distance.

## Validation plan
- Build out unit tests for CI using small hand-built graphs, check against real trips and edge cases (e.g. destinations far from any station).
- Check parsing (e.g. times past midnight).
- Manual testing against existing tools (Google Maps, MTA Trip Planner) with acceptable median error (≤ 5 minutes) across 20+ examples.
- Check performance of GET endpoint and compare against success metrics.

## Future work
- CSA with real timetables.
- Live delays from the real-time feed.
- Other transit modes (e.g. buses, ferry).