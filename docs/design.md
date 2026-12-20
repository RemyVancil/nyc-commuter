# NYC Commuter Design Doc

## Core goal
Given an office location, rank every NYC neighborhood (minus Staten Island) by its estimated door-to-door subway commute time, and show the results on a map.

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
- We'll be modeling weekday morning peak service (representing average service over a 7-10am weekday time window).
- Times are scheduled, not actual. Real delays make actual commutes longer than our estimates, but we're modeling for an average case rather than daily use.
- Walking distance is straight-line distance x 1.25, since we don't have street routing. This likely underestimates walks around highways, water, and parks.
- Riders are assumed to arrive at random. This overestimates the first wait for a rider who checks the schedule for an infrequent train, but again we are modeling an average case.
- Each route's wait is separate. We don't combine J/Z, or express variants with their regular routes. This overestimates the wait where a rider could take either train (by about 2 minutes at the stops checked so far). See [Key decisions](#key-decisions).
- Each neighborhood is represented by its centroid. We cap walks at 1,500m (a little under a mile), which leaves 38 of the 181 neighborhoods (30 of them in Queens) with no subway within walking distance. These are shown as such rather than ranked.
- Staten Island is out of scope for v1 since we are not modeling ferries or buses.
- Elevators, accessibility, and planned service changes are being ignored for now.

## Data sources
- [MTA developer resources page](https://www.mta.info/developers)
  - Regular GTFS, not supplemented (the supplemented feed adds service changes for the next 7 calendar days).
  - Feed version used for the numbers in this doc: `20261028-fall-2026-pick-with-long-term-supplements`.
  - Updated a few times a year.
  - Subject to [terms and conditions](https://www.mta.info/developers/terms-and-conditions).
- [GTFS documentation](https://gtfs.org/documentation/overview/)
- [NYC Open Data Neighborhood Tabulation Areas](https://data.cityofnewyork.us/City-Government/2020-Neighborhood-Tabulation-Areas-NTAs-/9nt8-h7nd/about_data) (downloaded 2026-12-05)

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
- We are reverse searching with one destination and many origins (trains go from A to B, so a search from an office has to follow edges backwards). A single run from the office gives the time from every station at once, instead of a separate search for each of the 181 residential neighborhoods.
- Dijkstra's has a worst-case time complexity of O((V+E) log V). Excluding Staten Island, V ≈ 2,760 (950 hubs + 1,629 route nodes + 181 residential neighborhood points) and E ≈ 13,900 (1,597 ride + 3,258 board/exit + 8,178 transfer + about 900 walking), so the graph is small.
- RAPTOR and CSA operate on exact timetables, which is overhead we don't need for a typical commute. We're not designing for an exact departure time, so the model here is sufficient.
- Dijkstra's is simpler to implement and test, and therefore well-suited for a v1: if we decide that the model's error is too high post-validation, we can adopt a different algorithm.

## Data Model
- Nodes
  - (station, route, direction)
  - Dijkstra only sees nodes and edge weights. If a cost depends on the train you took and its direction, then that information has to live in the node.
  - State expansion: making the nodes richer allows us to put every cost on an edge.
  - The (station, route) pairing allows us to charge for switches (e.g. from the 1 to the 2). With station nodes alone, we can't model that transfer time.
  - Without direction, both directions of a route would share one node. The algorithm could then turn around for free, and trains in both directions would count towards the same wait.
  - There are also two street hub nodes per station, representing the places where a commuter enters or leaves the station. Each entrance and exit hub connects to every route node at its station, but not to each other, as this would create a bug where Dijkstra attempts to use these hubs to skip transfer time (since going to a hub is free).
- Ride edges
  - (Sᵢ, r, d) → (Sᵢ₊₁, r, d)
  - Built from consecutive stops on each trip.
  - Express patterns and branches show up automatically as edges that skip stations.
  - The weight is the median scheduled time.
- Waiting
  - (T / n) / 2, where T is the window length and n is the number of trains.
  - Charged only when boarding a train (from the street and on transfers). Travel from an entrance hub to a route node, or from a route node to an exit hub, costs 1 minute of walk time.
- Transfers
  - Each transfers.txt row (S → T) expands into direct edges from every route node at S to every route node at T. This includes switching direction on the same route, which some trips between branches need (e.g. Lefferts Blvd to Howard Beach on the A).
  - The weight is min_transfer_time(S → T) + wait(new route at T).
  - Our default transfer time is 180 seconds, which is the most common value in the data set. We need it because 10 stations serve several routes but have no same-station row in transfers.txt.
- Walking
  - Walking edges connect points to entrance hubs only, rather than to every route node.
  - Assume a walk speed of 3mph (average for an adult on flat ground, though high foot traffic and higher-than-average walk speeds in NYC might offset this).
  - 1.25x detour factor.
  - Max walk of 1,500 meters after the detour factor (1,200 meters in a straight line, or about 19 minutes).
  - Also assume a 1 minute street-to-platform time to account for stairs, turnstiles, etc.
  - Neighborhoods very close to the office location should account for this by performing a direct walk check, rather than assuming that the commuter has to go in the subway.
- Neighborhood points
  - Use a single geometric centroid rather than a weighted centroid or sample points for v1.
  - Filter to NTAType = 0 (residential) outside Staten Island.
- Precompute or not
  - The office can be anywhere, so we can't precompute every result. We could precompute a table of times from every neighborhood to every station (181 x 475, or about 86,000 values), but one Dijkstra run over a graph this small should fit well within our 200ms target, so we don't need the extra step.

## Key decisions
The queries behind these are in [exploration/gtfs.sql](exploration/gtfs.sql).

### Waiting: if I reach the platform at a random time, how long do I wait on average?
- **Decision:** Take half the average gap, estimated as window length / number of trains. This assumes trains are spread evenly throughout the window.
- **Options considered:** Half the average gap between consecutive trains, or random arrival, where we account for variance and the increased likelihood of arriving at the platform during a longer gap.
- **Why this one:** The gap-based formulas give too optimistic an estimate for trains that only run for part of the window, since they only look at the intervals between trains. For example, the Z only serves 104 St from 7:27 to 8:18, but its average gap makes it look frequent for the whole window. They are also undefined when there is only one train.
- **Why not random arrival for the J:** The J skips 104 St while the Z serves it. The math correctly accounts for that long gap, but in real life a rider would just take the Z.
- **What would change it:** This model gives a misleading answer if the gaps between trains are very uneven. In the current feed they are not (the median correction is about 0.2 minutes), but we'd switch if validation showed wait times running consistently low on routes with uneven gaps.

### J/Z skip-stop service
- **Decision:** Keep J and Z separate, accept the error, and note it as a limitation.
- **Options considered:** Estimating the wait per (platform, direction) across all routes, or merging J and Z.
- **Why this one:** Without validation data, it is hard to justify custom grouping rules for J and Z given the limited number of routes affected. Reachability is not broken even in the worst case.
- **What would change it:** Validation showing estimates running unusually high for J/Z.

### Express variants (6X, 7X, FX)
- **Decision:** Keep separate route nodes for each variant, accept the error, and note it as a limitation.
- **Options considered:** Merging the nodes of a route and its express variant.
- **Why this one:** We risk overestimating the wait by a few minutes, but this is less significant than incorrectly counting the express's trains at stops it skips.
- **What would change it:** Validation showing estimates running unusually high at stops served by both a route and its express variant.

### Staten Island
- **Decision:** Filter out Staten Island neighborhoods and the Staten Island Railway.
- **Options considered:** Including Staten Island Railway data and adding a synthetic transfer edge with fixed values between St. George Terminal and Whitehall Terminal.
- **Why this one:** Keeps the subway-only assumption consistent and avoids introducing a hardcoded link that isn't in GTFS. The alternative might not even be accurate without including bus lines, which balloons scope.
- **What would change it:** Adding other public transit feeds in a v2.

### "Other Special Areas" (NTAType 6)
- **Decision:** Filter to NTAType = 0 only.
- **Options considered:** Keeping type 6 but tagging it in the UI as an optional case, or merging type 6 polygons into neighboring residential areas.
- **Why this one:** Has the least overhead, limits scope, and avoids distorting rankings.
- **What would change it:** Deeper research (such as census data) showing that some of these areas have enough residents to be worth including.

## Architecture
GTFS zip + NTA GeoJSON → Ingest console app → graph file + neighborhood shapes file → API loads them into memory → web map

**No database.** The data is small enough to keep in memory.

**Ingest vs. API.** Ingest is a separate console app because the feed changes only a few times a year, so parsing it offline keeps API startup fast. A malformed feed just fails during import instead of taking down the live site.

**Graph file.** The graph is stored as plain JSON: nodes, edges, and metadata such as the feed version. It's easy to inspect and debug. It's not as fast or compact as a binary format, but at about 2,800 nodes this is not a concern.

**Neighborhood shapes.** Ingest also writes a trimmed `neighborhoods.geojson`, which has two uses:
- The map draws it. The browser downloads it once as a static file, and each API response carries `nta2020` codes and times, which the map matches to the shapes. This keeps responses small.
- The API uses it to check whether an office is inside the area we cover. For this reason the file keeps every area type outside Staten Island, not just residential ones: an office can be in the Brooklyn Navy Yard or at JFK even though we don't rank those areas.

The raw file is 4.6 MB. Dropping unused fields and Staten Island and rounding coordinates to 5 decimal places (about 1 meter) brings it to about 2.1 MB, or 0.4 MB gzipped. That's small enough to skip simplifying the shapes for v1, which also avoids the risk of creating gaps between neighbors.

**Request flow.** Given a location: validate the location, find nearby stations, run Dijkstra, sort all the neighborhoods, and return JSON.

**Shared state.** The graph is loaded once and only read after that, so requests can share it without a lock. Stations, rides, transfers, waits, neighborhood points, and their walks to stations are the same for every request; only the office location differs. Accordingly, the office's walking edges don't go in the graph. Instead, each request runs a single Dijkstra search that starts from every exit hub within walking distance of the office, with each hub's starting cost set to its walk time. The distances and priority queue belong to the request.
- We can't just start from the closest station, because it may not be on the best line: a station 4 minutes away can give longer commutes overall than one 5 minutes away.
- We don't want to add the office to the shared graph, because simultaneous requests could overwrite each other's edges. We would need to lock the graph and run requests one at a time.

**Project layout.** Core holds the graph and routing, and Ingest and Api both depend on it. Core shouldn't know about GTFS or HTTP because that's not its job: it just needs to handle the data it is given. This makes unit testing simpler and means that Core doesn't need to change when the upstream data format does.

## API endpoint
We'll build out a GET endpoint for a given location (e.g. GET /api/commute?lat=X&lng=Y), with a ranking of neighborhoods being returned as JSON.
- An example response (sorted by minutes) might be:
  ```json
  [
    { "nta2020": "BK0102", "neighborhood": "Williamsburg", "minutes": 21, "route": "L train to Union Square" },
    { "nta2020": "QN0103", "neighborhood": "Astoria (Central)", "minutes": 28, "route": "N train to 14 St-Union Sq" }
  ]
  ```
- Note that since we're returning the route, we'll need to record each path taken.
- Example error cases: invalid parameters, a location outside NYC (including Staten Island for now).
- Cases that still return 200 OK: an office with no station within walking distance, or a neighborhood that can't be reached, in which case we return "minutes": null to communicate the limitation.

## Validation plan
- Build out unit tests for CI using small hand-built graphs, and check edge cases (e.g. neighborhoods far from any station).
- Check parsing (e.g. times past midnight).
- Manual testing against existing tools (Google Maps, MTA Trip Planner) with acceptable median error (≤ 5 minutes) across 20+ examples. Test against future weekdays, and include some J/Z and 6/6X trips, since those decisions depend on the results.
- Check performance of GET endpoint and compare against success metrics.

## Future work
- CSA with real timetables.
- Live delays from the real-time feed.
- Other transit modes (e.g. buses, ferry).
