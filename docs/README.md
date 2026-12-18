# Quest Tracker Pro — AI Developer Guide

Start here before reading or editing code. This folder gives AI agents full architectural, runtime, tooling, and platform context for **Quest Tracker Pro** (`QuestTrackerPro`) so you do not have to rediscover invariants by trial and error.

> **Language rule:** All documentation, code, comments, `CHANGELOG.md`, `README.md`, and commit messages stay in **English**. Check local `AGENTS.md` (if present) for user-specific chat language and local deploy paths.

## Project Identity

- **Addon:** `QuestTrackerPro` — a quest tracker, levelling guide, route planner, gear/trainer helper, and dungeon GPS addon for **WoW Forever** (`## Interface: 16001`).
- **Hard dependency:** `QuestieDB` (`_G.LibQuestieDB`, contract version `5`).
- **Optional integrations:** `WhoWonThat`, `MonraBagSystem`, `ForeverDungeonJournal`, `OpenMap`, `DungeonNav`, `Questie`, `Pawn`, `GearQuestForever`, `Auctionator`, `Auc-Advanced`, `TradeSkillMaster`, `AuctionDB`, `NaowhForever`, `ForeverLedger`, `BootyBayBroker`, `Plater`, `GatherMate2` (+ `GatherMate2_Data`), `Mastercraft`, `TomTom`, UI skin packs (`EllesmereUI`, `ElvUI`, `Tukui`, `NDui`, `GW2_UI`), and conflict-managed addons (`EllesmereUIQuestTracker`, `EllesmereUIQoL`, `!KalielsTracker`, `Leatrix_Plus`, `AutoTurnIn`, `Pathlab`, `WhatsTraining`, `GnomeLevelUp`).
- **SavedVariables:**
  - `QuestTrackerProDB` (`SavedVariablesPerCharacter`) — per-character settings (`db.quests`), UI positions, bank cache (`bankVer = 2`), pace stats, learned flight nodes, hearth bind spot, conflict choices, EasyTank run/custom routes/spots.
  - `QuestTrackerProNodes` (`SavedVariables`, account-wide) — player-gathered herb/ore node positions (`Quests/Gathering.lua`) and the player's own tracker looks (`Core/Looks.lua`).
  - `_G.QuestTrackerPro_MeshData` (runtime global, not saved) — populated by LoadOnDemand navmesh sub-addons `QuestTrackerPro_Nav_EK` and `QuestTrackerPro_Nav_Kalimdor`.
- **Slash commands:** `/qtp` (aliases `/questtrackerpro`, `/bqt`), `/mqt`, `/dm` (alias `/dungeonmap`).
- **Keybindings (`Bindings.xml`):** `CLICK QuestTrackerProItemNow:LeftButton`, `CLICK QuestTrackerProUpgradeToggle:LeftButton`.

## Five Non-Negotiable Rules & Footguns

1. **WoW Forever parses Lua 5.1, even though local tools & CI run Lua 5.4.**
   - **Never** use Lua 5.3+ operators (`&`, `|`, `~`, `<<`, `>>`, `//`), `goto`, or `::label::`. Use `bit.band`/`bit.bor`/`bit.bxor` and `math.floor`. A single forbidden operator causes the game client to fail loading the entire file silently, even inside dead branches.
   - Respect Lua 5.1 per-function VM limits: **max 60 upvalues** and **max 200 alive locals** per function (`tools/check.lua` enforces `<= 60` upvalues and `<= 175` alive locals, keeping a 25-local safety margin). Wrap independent blocks in `do ... end` or store state in a table when approaching the limit.
   - Keep WoW positional format specifiers (`%1$s`, `%2$d`) in `Core/Locales.lua` — they are valid in WoW's `string.format`.
2. **`Tracker/*.lua` acts like one split file via `ns.TrackerShare` and `C`.**
   - Files in `Tracker/` load sequentially in `QuestTrackerPro.toc` order (`Tracker/Base.lua` first, `Tracker/Exports.lua` last).
   - Immutable helpers/constants exported during load go on `S = ns.TrackerShare` (imported at top of downstream files as `local x = S.x`, exported at bottom as `S.x = x`).
   - Anything mutated or reassigned at runtime (`C.frame`, `C.WIDTH`, `C.queueRender`, `C.spotDirty`, etc.) **must** live as a field on `C` (`S.C`). Never cache a mutable value from `S` into a file-level `local`.
3. **Never edit `libs/MonraConflictCenter.lua` inside this repo.**
   - `libs/` files are byte-identical copies from canonical `../shared/` (checked by `tools/check.lua` when `../shared/` exists on disk). Edit the canonical file first and copy it in.
4. **Always read QuestieDB through `ns.FixQuestField` / `ns.FixItemField` (or `field()` / `QT.field()`).**
   - WoW Forever changed quests, items, and drop sources compared to Classic QuestieDB. Never mutate tables returned by QuestieDB, and use `ns.DropRate(itemID, npcID)` (`Data/ForeverDrops.lua`, minimum sample `50` kills) instead of Classic drop rates.
5. **Respect Combat Lockdown, Taint, and Secret Values.**
   - `InCombatLockdown()`: secure action buttons (`QuestTrackerProItemNow`, per-row quest item buttons, `QuestTrackerProArrowUse`) cannot be shown, hidden, moved, or re-attributed in combat — set `C.syncPending = true` and flush on `PLAYER_REGEN_ENABLED`. Do not call `C_Map.OpenWorldMap` / quest-log opens from addon code in combat (`QuestMapFrame_OpenToQuestDetails` taints for the session).
   - `issecretvalue(v)`: Interface `16001` can return secret values from unit/combat/price APIs; guard values before string/number operations (see `Core/Prices.lua`, `EasyTank/EasyTank.lua`, `EasyTank/EasyTankLocator.lua`).

## Repository Layout

| Path | Purpose |
|---|---|
| `Core/` | Localization (`Locales.lua`), DB init & QuestieDB Forever fixes & error catcher (`Core.lua`), item valuation (`Prices.lua`), guild/group version sync (`VersionCheck.lua`), theme engine (`Theme.lua`), conflict manager (`Conflicts.lua`), integrations directory (`Integrations.lua`), first-run wizard (`Setup.lua`), Blizzard Settings UI (`Panel.lua`). |
| `Tracker/` | 32-file split tracker implementation (`Base.lua` -> ... -> `Exports.lua`): log filtering, quest item buttons/alerts, loot/turn-in/rare/flight toasts, bags/bank/vendor shopping, cleanup, rewards/chains, dungeon reminders, details window, rendering, events, `/qtp` & `/mqt` CLI, and public `_G.QuestTrackerProAPI`. |
| `Quests/` | Cross-addon/map/party quest features: Questie-compatible `"questie"` / `QuestieV1` / `QTPLoot` comms & tooltips & Plater/nameplate icons (`QuestProgress.lua`), boss/instance loot reminder (`LootReminder.lua`), chat quest links (`QuestLinks.lua`), Tier 0.5 gold cost calculator (`Tier05Cost.lua`), shared map pin layer (`MapLayer.lua`), `!` givers (`QuestGivers.lua`), party pins (`PartyMap.lua`), objective pins (`ObjectiveMap.lua`), herb/ore nodes (`Gathering.lua`). |
| `Levelling/` | XP/h pace (`Pace.lua`), coarse terrain graph (`Nav.lua`), cave enclosures (`Caves.lua`), 3D polygon navmesh runtime (`Mesh.lua`), flight/hearth/repair planning (`Flight.lua`, `Hearth.lua`, `Repair.lua`), travel compositor (`Walk.lua`), ship/zeppelin logger (`Ships.lua`), TSP route optimizer (`Route.lua`), waypoint arrow + panel + map trail (`Arrow.lua`, `ArrowPanel.lua`, `RouteMap.lua`, `Trail.lua`), dry-zone recommender (`Next.lua`), level-up summary (`LevelUp.lua`). |
| `EasyTank/` | Dungeon Map GPS (`/dm`): static corridor routes & bounds (`EasyTankRoutes.lua`), supertrack-triangulation instance locator (`EasyTankLocator.lua`), GPS frame + OpenMap/Blizzard overlay + route editor (`EasyTank.lua`), guild/group learned NPC spot sync (`EasyTankShare.lua`). |
| `Auction/` | Gear upgrade engine & UI: Pawn/GearQuest scoring (`Score.lua`), time-sliced AH scanner (`Finder.lua`), Auctioneer/TSM adapter (`Sources.lua`), shared background job (`Shared.lua`), AH "QTP Upgrades" tab (`Tab.lua`), standalone upgrade/dungeon/trainer window (`UpgradeWindow.lua`). |
| `Trainer/` | Class trainer spell model (`TrainerSpells.lua`) and upgrade-window Trainer tab UI (`TrainerPage.lua`). |
| `Data/` | Generated Lua tables: `ForeverDrops.lua`, `NavEK.lua`, `NavKalimdor.lua`, `CavesData.lua`, `FlightData.lua`, `TrainerData.lua` (plus gitignored/non-`.toc` `PlacesData.lua`). Never hand-edit generated files. |
| `Nav/` | Two LoadOnDemand sub-addons (`QuestTrackerPro_Nav_EK`, `QuestTrackerPro_Nav_Kalimdor`) moved to top-level addon directories by `.pkgmeta` during packaging. |
| `libs/` | `MonraConflictCenter.lua` (`MINOR = 4`), shared across Monratis addons. |
| `Media/` & `Maps/` | 15 custom `.tga` textures in `Media/`; 102 Forever dungeon `.blp` textures in `Maps/` (Santiago Reyes art, not MIT — see license note). |
| `tools/` | `check.lua` (syntax/5.1/limits/locales/tests), `navgen/` (Python graph/caves/flights builders), `navmesh/` (Python + Rust `rerecast` mesh pipeline), `gen_trainer.lua`, `forever_drops.js`, `gen_places.py`, `gen_levelup_art.py`, `media/`. |
| `tests/` | `files.lua` loader + 48 standalone `test_*.lua` unit test suites runnable directly via `lua`. |
| `docs/` | AI & developer documentation (excluded from CurseForge release zips in `.pkgmeta`). |

## Reading Guide by Task

| If you are working on... | Read next |
|---|---|
| Load order, namespaces, DB schema, APIs, conflicts | [ARCHITECTURE.md](ARCHITECTURE.md) |
| Finding which file owns a feature or slash command | [MODULES.md](MODULES.md) |
| Lua 5.1 limits, Forever client APIs, themes, UI, locales | [CLIENT_AND_UI.md](CLIENT_AND_UI.md) |
| Routing, navgraph/navmesh, data pipelines, unit tests, CI | [NAVIGATION_AND_TOOLS.md](NAVIGATION_AND_TOOLS.md) |
