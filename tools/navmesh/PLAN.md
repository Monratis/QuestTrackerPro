# Navmesh routes: plan (draft for review)

Goal: route quality comparable to the best ground-route addons, on both continents (Eastern Kingdoms, Kalimdor).
Our own mesh from the game's files; no third-party addon code or data. Addon stays MIT.

Today: 8.33 yd grid, one level per cell (tools/navgen, Levelling/Nav.lua). It cannot do floors, ways over and
under each other, narrow doors and bridges exactly.

## Parts
1. **Geometry** (first Python, reusing tools/navgen: terrain.py, objects.py): per tile, terrain triangles at full ADT
   resolution (holes cut), WMO collision, M2 collision, liquid surfaces, as a binary file. Full 3D placement (tilt too).
2. **Mesh** (Rust, tools/navmesh/, crate `rerecast`): per tile with a border, voxelize, areas (ground, road, shallow,
   swim), build polygon + detail mesh; stitch tiles. Off-mesh links: lifts, jumps down, hand links (links.py).
   Closed zone borders (gates.py) applied to the mesh.
3. **Pack** (Rust): polygons, neighbour edges, heights, areas; quantized, per tile, compressed; loaded only for tiles
   needed. Shipped as a separate optional addon `QuestTrackerPro_Nav`; without it today's grid stays.
4. **In game** (Lua): locate the polygon of a point (the addon gets no player height: choose among levels by the
   reachability and last known path), A* over polygons over several frames, funnel to a path; a coarse graph over
   tiles for long ways.
5. **Proof**: viewer (egui) with click start/goal; test of every QuestieDB NPC/object spot; same start/goal routes
   looked at in game; optional in-game trace of where the player really walked, compared with the mesh.

## Stages (each reviewed before the next)
1. Sample: Stormwind + Elwynn tiles. Mesh in the viewer, polygon count and packed size measured and extrapolated to
   the whole world; Lua search timed. Stop and report if size or speed is not workable.
2. All tiles of both continents, spot test, seams.
3. Lua runtime behind the existing ns.Nav interface, tests, perf in game.
4. Viewer polish, walk-trace feedback.

## Open risks
Data size and Lua memory; A* cost in Lua 5.1 on large areas; choosing the level without player height; tile seams;
ways only a lift or a transport makes.

## Review findings taken in (Opus, 2026-12-12)

- Budget: at most 25 MB packed for both continents (about 20 KB per ADT); redesign above 40 KB per ADT.
- Speed in game: one tile about 5 ms in total, a continent-wide way under 50 ms in total, no frame over 2 ms.
- Stage 1 tiles, one of each kind: Elwynn, Stormwind, Stranglethorn, Thousand Needles, Thunder Bluff, a coast,
  Ironforge. Measure per ADT: polygons, packed compressed bytes, build time, share of points with more than one level.
- The coarse graph (today's format) is generated from the mesh; it carries the long and the one-to-many searches.
  Polygon search only for the drawn route, inside the corridor of coarse tiles.
- Data: LoadOnDemand addon per continent, escaped binary strings (not base64), no detail mesh, read in place.
- Level without player height: keep following the current polygon; indoor flag and area name per polygon
  (IsIndoors, GetMinimapZoneText, IsSwimming); several candidates as sources and goals.
- Geometry still missing: WMO doodads (MODD), WMO liquids (MLIQ), full tilt of props; swim areas; one-way drops
  (own stage); lifts and server gates as hand links.
- Recast: cs 0.5, ch 0.2, radius 0.5, height 2.0, climb 1.0, slope 50, nvp 6, watershed; build tiles of a
  quarter ADT, pack per ADT. Check that borders of neighbouring build tiles line up.

## Runtime design (2026-12-12, after the sample passed the obstacle check)

Numbers: mesh routes cross walls/fences/trunks in 0-2% of routes against 64-87% for the grid (same pairs, judged on
the raw geometry). Sample tiles 22-79 KB packed (meshgen's own estimate) at simplification error 1.1.

- **Scope:** the mesh only draws the route (Walk.Path, the arrow and the trail). Distances, one-to-many searches and
  long ways stay on today's coarse grid (Nav.lua), untouched. Any mesh failure falls back to today's path.
- **Data:** one record per ADT: CBOR arrays (vertex deltas in voxel units 533.33/1024 yd and 0.4 yd of height, polygon
  sizes + water flag, vertex index deltas, neighbour per edge, seam links between build tiles), zlib, base64. Decoded
  by C_EncodingUtil (C code), then prefix sums in Lua. Two LoadOnDemand addons (EK, Kalimdor) in the same package,
  loaded at PLAYER_ENTERING_WORLD for the current continent. Records stay strings until a search needs the tile; a
  few decoded tiles are cached.
- **Search:** A* over polygons (portal midpoints, water x2), tiles decoded and stitched (border edges overlapping,
  heights within 1.5 yd) when the search reaches them; 2 ms a frame; then the funnel. Nav.LINKS are off-mesh links.
  Several levels under one point: all are start/goal candidates; the height of the last path followed is preferred.
- **Long ways:** beyond ~1200 yd the coarse path is found first, the mesh refines its first ~800 yd; the arrow asks
  again when it nears the end of the refined part.
- **Closed zone borders** (navgen/gates.py) are cut out of the geometry at export.
