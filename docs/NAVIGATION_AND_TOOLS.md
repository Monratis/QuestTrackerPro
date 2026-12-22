# Navigation, Data Pipelines, Testing, and Releases

## 1. Navigation & Route Planning Architecture (`Levelling/`)

Quest Tracker Pro implements its own terrain-aware routing without third-party routing libraries:

### Two-Layer Pathfinding (`Nav.lua` + `Mesh.lua` -> `Walk.lua`)

| Layer | Files | Coverage & Data Format | Runtime Role |
|---|---|---|---|
| **Coarse Terrain Graph** | `Levelling/Nav.lua`, `Data/NavEK.lua` (`[0]`), `Data/NavKalimdor.lua` (`[1]`) | 533.33 yd ADT tile clusters (`64x64` cells of `8.33 yd`, `8x8` subcells of `66.67 yd`), crossing nodes, and hand-authored links (bridges/tunnels/lifts). Base64 zlib blob read in place via `string.byte` with zero per-node table allocation. | Fast continent-scale Dijkstra (`BUDGET = 1 ms/frame`; a way to be drawn goes before queued travel-time searches and gets `PATH_BUDGET = 4 ms` out of combat), one-to-many distance matrix (`Walk.SecondsMany`), and fallback path when mesh fails (`UNKNOWN = 1.3x` straight-line fallback). |
| **Fine 3D Polygon Navmesh** | `Levelling/Mesh.lua`, `Nav/QuestTrackerPro_Nav_EK`, `Nav/QuestTrackerPro_Nav_Kalimdor` | Per-ADT CBOR + zlib records inside `_G.QuestTrackerPro_MeshData`, loaded out-of-combat via `LoadAddOn`, decoded by `C_EncodingUtil.DecompressString` + `DeserializeCBOR`. Caches `KEEP = 9` decoded tiles (LRU). | Shapes the drawn path around walls, fences, trees, doorways, and multi-floor bridges (`A*` up to `MAX_EXPANDED = 30000` polys at `BUDGET = 3 ms/frame`, 1 ms in combat, then string-pulled funnel). Falls back cleanly to `Nav.lua` on failure or `/qtp maps off`. |

### Travel Compositor & Route Optimizer

- **`Caves.lua` (`Data/CavesData.lua`):** Models indoor mines/caves/crypts as rotated 2D rectangles + walkable entrances, plus lift-accessed mesas (Thunder Bluff). Routes to the cave entrance first, then inside; uses `IsIndoors()` to distinguish standing inside a cave from standing on the hill above it.
- **`Flight.lua` (`Data/FlightData.lua` + `Tracker/FlightMasters.lua`):** Computes `Flight.Trip(from, to, speed)` across taxi legs known by the character (`QuestTrackerProDB.flightNodes`).
- **`Hearth.lua`:** Tracks Hearthstone bind coords (learned on `HEARTHSTONE_BOUND`, cast arrival, or DB innkeeper lookup) plus class/profession teleports (Astral Recall, mage/druid teleports, engineering transporters).
- **`Walk.lua`:** Combines `Nav`, `Mesh`, `Caves`, `Flight`, `Hearth`, and boat/zeppelin leg timings into `Walk.Path` and `Walk.SecondsMany`.
- **`Route.lua`:**
  - Clusters spawn points into `GRID = 100 yd` cells (busiest `3x3` block, per zone, up to `SPOTS = 4` per zone / `SPOTS_ALL = 12`).
  - Merges stops within `MERGE = 150 yd`.
  - Enforces turn-in-after-objectives precedence.
  - Solves optimal open-path tour via Held-Karp DP up to `EXACT = 9` stops, or nearest-first + single-stop move heuristic up to `LIMIT = 24` stops.
  - Keeps plans stable until `Route.Forget()` or walking `> REPLAN = 200 yd` (cooldown `20s`, only replacing if new cost `< 0.85 * old`).
- **`Repair.lua`:** Injects repair stops when gear is yellow (`Level() == 1`) or prioritizes nearest repair NPC above all steps when gear is broken (`Level() == 2`).
- **`Arrow.lua` / `ArrowPanel.lua` / `RouteMap.lua` / `Trail.lua`:** Renders the active target, handles `Arrow.Pin` / skip, draws minimap dot beads and WorldMap dashed multi-step trails.

---

## 2. Offline Data Generators (`tools/`)

Never hand-edit files in `Data/` or `Nav/`. Regenerate them with the scripts below (most terrain/mesh tools read local WoW Forever CASC extractions cached outside the repo):

| Generator | Output | Notes |
|---|---|---|
| `tools/navgen/extract.py` -> `terrain.py` -> `roads.py` -> `borders.py`/`gates.py` -> `links.py` -> `approach.py` -> `build.py` | `Data/NavEK.lua`, `Data/NavKalimdor.lua` | Python + NumPy pipeline. `audit.py`, `check_walls.py`, `probes.py`, `candidates.py`, `crop.py`, `comps_png.py`, `preview.py` verify reachability against QuestieDB spawns. |
| `tools/navgen/caves.py` | `Data/CavesData.lua` | Extracts WMO `MOGI` indoor groups (`0x2000`) and `MOPT`/`MOPV`/`MOPR` portals. |
| `tools/navgen/flights.py` | `Data/FlightData.lua` | Extracts taxi nodes and direct flight legs. |
| `tools/navgen/transports.py` | Numbers for `Walk.lua` | Extracts `TaxiPathNode.db2` boat/zeppelin schedules via `db2.py`. |
| `tools/navmesh/export.py` -> Rust `tools/navmesh/meshgen` (`rerecast`) -> `pack.py` / `world.py` -> `prune.py` -> `emit.py` | `Nav/QuestTrackerPro_Nav_EK/`, `Nav/QuestTrackerPro_Nav_Kalimdor/` | Build Rust binary (`cargo build --release` in `tools/navmesh/meshgen/`). `export.py` writes `.geo` (`QGEO`), `meshgen` builds Recast polys, `pack.py` writes CBOR+zlib, `prune.py` cuts the ground nobody can walk to (keeps `<cache>/packed_full`), `emit.py` emits LoadOnDemand Lua chunks. Debug visually with `draw.py`, `overlay.py`, `viewer.py`. |
| `tools/gen_trainer.lua <whatsTrainingDir> <commit>` | `Data/TrainerData.lua` | Converts Sveng's MIT `WhatsTraining` Forever spell data into lazy per-class functions. |
| `tools/forever_drops.js` | `Data/ForeverDrops.lua` | Browser DevTools console script run on `wowhead.com/forever` (`localStorage` resumable, throttled 7-9s/item). |
| `tools/gen_places.py [AddOnsDir]` | `Data/PlacesData.lua` (gitignored) | Extracts fallback objective spots from `Polestar_Guides_*`. |
| `tools/gen_levelup_art.py`, `tools/media/arrow.py`, `tools/media/uparrow.py` | `Media/*.tga` | Pillow scripts generating white alpha-masked TGA textures. |

---

## 3. Automated Checks & Unit Tests

### `tools/check.lua`

Run from the repository root before every deploy, commit, or release:

```sh
lua tools/check.lua          # full suite (4 stages)
lua tools/check.lua --fast   # stages 1-3 only (skips unit tests)
```

What each stage verifies:
1. **`[1/4] Syntax`**: Every `.lua` file listed in `QuestTrackerPro.toc` exists and compiles (`load`), and `libs/` files match `../shared/` byte-for-byte (when `../shared/` is present).
2. **`[2/4] Lua 5.1 syntax`**: Lexes strings/comments properly and rejects `&`, `|`, `~`, `<<`, `>>`, `//`, `goto`, `::`; invokes `luac -l -l -p` to enforce `<= 60` upvalues and `<= 175` alive locals per function.
3. **`[3/4] Locale keys and format placeholders`**: Loads `Core/Locales.lua` for `enUS` and all translations, verifies every `L.KEY` used in code exists in `enUS`, no extra keys exist in translations, and every translation preserves `enUS` placeholder count/type compatibility.
4. **`[4/4] Unit tests`**: Runs every `tests/test_*.lua` (48 suites) and requires exit code `0` with `"finished"` in stdout.

### How Unit Tests Work (`tests/files.lua`)

Tests run in standalone Lua without a WoW client:

```lua
local addonfile = dofile(ROOT .. "/tests/files.lua")(ROOT)
local chunk, err = addonfile("Route.lua")   -- resolves bare filename via QuestTrackerPro.toc
```

- **Special alias:** `addonfile("QuestTracker.lua")` loads **all `Tracker/*.lua` files in `.toc` order** and returns a single runner function executing them sequentially with the same `(addonName, ns)` args.
- Tests stub minimal WoW globals (`_G.CreateFrame`, `_G.GetTime`, `_G.C_QuestLog`, `_G.LibQuestieDB`, etc.) and pass a local `ns` table.
- Modules expose deterministic test seams where needed (e.g., `ns.Route._test`, `ns.Mesh._test`, synchronous `Nav.PathNow`, `Mesh.PathNow`).
- **Rule of thumb:** Any fix for an in-game Lua error or edge case should get a reproducing test in `tests/test_*.lua`.

---

## 4. Git Hooks, CI, Packaging, and Versioning

- **Git hooks (`.githooks/`):** Enable once per clone with `git config core.hooksPath .githooks`. Both `pre-commit` and `pre-push` run `tools/check.lua`.
- **CI (`.github/workflows/package-and-release.yml`):**
  - `lint` job: runs `luac -p` (Lua 5.4) on every `.lua` in `QuestTrackerPro.toc`, then runs `lua tools/check.lua`.
  - `package` job (needs `lint`): runs `BigWigsMods/packager@v2` using `.pkgmeta`.
  - Pushing to `main` builds without CurseForge upload; pushing a `v*` tag uploads to CurseForge (`project-id: 1842465`, secret `CURSE` -> `CF_API_KEY`).
- **`.pkgmeta` Packaging Rules:**
  - `package-as: QuestTrackerPro`, `enable-toc-creation: no`.
  - `move-folders:` promotes `Nav/QuestTrackerPro_Nav_EK` and `Nav/QuestTrackerPro_Nav_Kalimdor` to top-level addon folders inside the release archive!
  - `ignore:` excludes `.github`, `.gitignore`, `.pkgmeta`, `AGENTS.md`, `CURSEFORGE.md`, `dist`, `docs`, `images`, `tests`, `tools`, `.githooks`.
- **Versioning:** Bump only the 4th segment by `+1` per release (`1.0.0.171` -> `1.0.0.172`), update `## Version:` in `QuestTrackerPro.toc`, prepend `## <version>` bullets to `CHANGELOG.md`, and format commit messages as `<version>: <short summary>`.
