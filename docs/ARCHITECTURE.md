# Runtime Architecture, State, and Contracts

## 1. `.toc` Load Sequence & Namespace Wiring

WoW loads files strictly in `QuestTrackerPro.toc` order. Every file receives `local _, ns = ...` (shared private addon table). New globals must be avoided; public exposure is restricted to SavedVariables and explicit cross-addon globals (`_G.MonraConflictCenter`, `_G.QuestTrackerProAPI`, `_G.QuestTrackerPro_MeshData`).

The load sequence falls into 10 distinct dependency tiers:

1. **Shared library:** `libs/MonraConflictCenter.lua` (`_G.MonraConflictCenter`, version-checked via `MINOR = 4`).
2. **Localization & Core foundations:**
   - `Core/Locales.lua` -> builds `ns.L` (10 locales, `enUS` base).
   - `Data/ForeverDrops.lua` -> `ns.ForeverDrops`, `ns.ForeverOnly`.
   - `Core/Core.lua` -> `ns.ADDON`, `ns.Measured`, `ns.AddPage`, `ns.ExtraQuestIDs`, `ns.FixItemField`, `ns.FixQuestField`, `ns.InitDB`, `ns.QuestTrivialRange`, `ns.FormatMoney`, `ns.DecodeTable`, `ns.DropRate`, `ns.FormatDropRate`, UI widget helpers, `ns.OpenWindow` (opens Monra Addons), minimap button, chained Lua error catcher (`ns.ReportError` / `ns.ShowErrors` / `ns.ShowText`), `ADDON_LOADED` / `PLAYER_LOGIN` bootstrap.
   - `Core/Prices.lua` -> `ns.SalvageValue`, `ns.ItemValue`, `ns.AuctionPrice`, `ns.ValueText`.
3. **Levelling data & travel engine (loaded before tracker UI so tracker can query routes):**
   - `Levelling/Pace.lua` -> `ns.Pace`
   - `Levelling/Nav.lua` + `Data/NavEK.lua` + `Data/NavKalimdor.lua` -> `ns.Nav`, `ns.NavData`
   - `Data/CavesData.lua` + `Levelling/Caves.lua` -> `ns.CavesData`, `ns.Caves`
   - `Levelling/Mesh.lua` -> `ns.Mesh`
   - `Data/FlightData.lua` + `Levelling/Flight.lua` -> `ns.FlightNodes`, `ns.FlightLegs`, `ns.Flight`
   - `Levelling/Walk.lua`, `Levelling/Ships.lua`, `Levelling/Arrow.lua`, `Levelling/Route.lua`, `Levelling/Hearth.lua`, `Levelling/Repair.lua`, `Levelling/Next.lua`
4. **Core styling & conflict arbitration:**
   - `Core/VersionCheck.lua` (`QTPVer` comms)
   - `Core/Theme.lua` (`ns.Theme`, `ns.ArrowBadge`)
   - `Core/ThemeLooks.lua` (the Classic and Slate looks, added with `ns.Theme.RegisterLook`; built only when a theme is resolved)
   - `Core/Looks.lua`, `Core/LookEditor.lua` (the player's own looks and the look editor)
   - `Core/Conflicts.lua` (`ns.Conflicts`)
5. **Pre-tracker quest services:**
   - `Quests/QuestProgress.lua` (`ns.PartyProgress`, `ns.Plater_Refresh`, `ns.PlateIcons_Refresh`, tooltips, comms)
   - `Quests/LootReminder.lua` (`ns.LootReminder`, reads `ns.PartyProgress.shared`)
   - `Quests/QuestLinks.lua` (`ns.QuestChatLink`, `ns.QL_ChatLink`)
   - `Quests/Tier05Cost.lua` (`ns.T05Cost`)
6. **The 32-file `Tracker/` chain:** `Tracker/Base.lua` through `Tracker/Exports.lua` (see Section 2). At the end, `Exports.lua` populates `ns.QT`, `ns.QT_*`, and `API.lua` creates `_G.QuestTrackerProAPI`.
7. **Post-tracker Levelling & Map layers (consume `ns.QT`):**
   - `Levelling/ArrowPanel.lua` (`ns.ArrowPanel`)
   - `Quests/MapLayer.lua` (`ns.MapLayer`, `ns.MapDot`)
   - `Quests/QuestGivers.lua` (`ns.QG_Refresh`, `ns.QG_FollowUps`, `ns.QG_IsEscortQuest`, `ns.QG_EscortGiver`, `ns.QG_IsProfession`)
   - `Quests/PartyMap.lua`, `Quests/ObjectiveMap.lua`, `Levelling/RouteMap.lua`, `Levelling/Trail.lua`, `Quests/Gathering.lua`
8. **Dungeon GPS (`EasyTank/`):** `EasyTankRoutes.lua`, `EasyTankLocator.lua`, `EasyTank.lua`, `EasyTankShare.lua` (reads `ns.QT`, `ns.Theme`).
9. **Gear Upgrades & Class Trainer (`Auction/`, `Trainer/`):**
   - `Auction/Score.lua` (`ns.Auction`), `Auction/Finder.lua`, `Auction/Sources.lua`, `Auction/Shared.lua`
   - `Data/TrainerData.lua` + `Trainer/TrainerSpells.lua` (`ns.Trainer`) + `Trainer/TrainerPage.lua` (`ns.TrainerPage`)
   - `Auction/Tab.lua`, `Auction/UpgradeWindow.lua` (`ns.UpgradeWindow`)
10. **Level-up & Settings UI (`Levelling/LevelUp.lua`, `Core/Integrations.lua`, `Core/Setup.lua`, `Core/Panel.lua`):**
    - `Core/Panel.lua` loads last so `ns.RegisterPanel()` can wire controls for every subsystem (`Theme`, `Conflicts`, `Auction`, `UpgradeWindow`, `LevelUp`, `EasyTank`, `Integrations`, `Setup`, `QT_*`).

> **Note:** `Core/Core.lua`'s `PLAYER_LOGIN` fires after all `.toc` files have executed, so `Core.lua` safely calls `ns.RegisterPanel()` and `ns.ShowSetupSoon()` defined at the end of `.toc`.

---

## 2. How `Tracker/` Works (`ns.TrackerShare` & `C`)

The `Tracker/` directory was split from a single monolithic `QuestTracker.lua` into 32 files that still behave as one logical unit:

```
Tracker/Base.lua (first)
  ├─ Creates `local C = { ... }` (colors, layout metrics, runtime state, hooks)
  ├─ Creates `local S = { C = C }; ns.TrackerShare = S`
  └─ Exports immutable functions/constants onto `S`

Tracker/BlizzardTracker.lua ... Tracker/API.lua ... Tracker/Events.lua
  ├─ Top of file:
  │    local _, ns = ...
  │    local L = ns.L
  │    local S = ns.TrackerShare
  │    local C = S.C
  │    local foo, bar = S.foo, S.bar   -- immutable helpers only!
  ├─ Attaches mutable state & cross-file functions directly to `C.*`
  └─ Exports new immutable helpers needed by later files onto `S.*` at bottom

Tracker/Exports.lua (last in Tracker/)
  └─ Wraps `C.*` and `S.*` into `ns.QT` and `ns.QT_*` for non-Tracker modules
```

### Critical Rules When Editing `Tracker/`

- **Mutable state and overridable callbacks belong on `C`.** Examples: `C.frame`, `C.scroll`, `C.content`, `C.WIDTH`, `C.MAX_HEIGHT`, `C.queueRender`, `C.spotDirty`, `C.bankOpen`, `C.syncPending`, `C.perfOn`.
- **Never export a reassignable value on `S` and import it as a local in another file** — downstream files capture the initial value at load time and miss later reassignments.
- **Keep load-order dependencies acyclic within `Tracker/`.** A file at index *i* can only import `S.x` exported by files at index `< i`. Calling `C.fn()` inside functions or event handlers works regardless of order once all files have loaded, provided `C.fn` exists before runtime invocation.
- **Do not exceed Lua 5.1's 60-upvalue or 175-local limits** when adding imports (`local a, b = S.a, S.b`) at the top of large files like `Details.lua`, `Lines.lua`, `LogQuests.lua`, `Bags.lua`, or `Events.lua`. Prefer reading through `C` or wrapping helpers in `do ... end` blocks.
- **Keep `Tracker/Exports.lua` as the last file in `Tracker/`.**

### Render Pipeline Summary

1. Events in `Tracker/Events.lua` (plus `C_Timer.NewTicker(0.25, checkNow)` for proximity item usage and 3s movement re-sort ticker checking `> 30` yards / `900` sq yd) call `C.queueRender(now)`.
2. `Tracker/Events.lua` gates noisy events:
   - `QUEST_LOG_UPDATE` calls `C.questLogMoved()` (`Tracker/API.lua`), which writes a flat zero-garbage signature array and aborts redraws if nothing in the quest log actually changed.
   - `BAG_UPDATE_DELAYED` checks `C.bagsMoved()`.
   - `ZONE_CHANGED` / `ZONE_CHANGED_INDOORS` skips redraws in open world when area/zoneText/instance/resting status did not change.
   - During flight (`C.onTaxi()`), renders defer to `C.renderAfterTaxi` until `PLAYER_CONTROL_GAINED` or the 3s ticker sees landing.
3. `Tracker/Render.lua` builds/lays out the main tracker frame (`C.frame`), updates the `Pace` footer (`C.footH`), calls `C.renderBody()` (`Tracker/Body.lua`) which builds sections in `C.sectionOrder()` (`important` always first; by default then `tracked`, `weekly`, `turnin`, `missable`, `log`, `pickup`, `next`, `dungeons`, `shop`) using line pools (`Tracker/Lines.lua`), and syncs item buttons (`Tracker/ItemButtons.lua`), waypoint arrow (`Levelling/Arrow.lua`), and arrow panel (`Levelling/ArrowPanel.lua`).
4. Initial login runs `C.warmThenRefresh()` (`Tracker/Settings.lua`): pre-warms `QDB.Quest.GetAllIds` and log quest fields at `5 ms` per frame (`15 s` deadline) so the first render does not hit WoW's `"script ran too long"` watchdog.

---

## 3. SavedVariables & Runtime Globals

### `QuestTrackerProDB` (Per-Character)

Initialized and migrated idempotently by `ns.InitDB()` in `Core/Core.lua`:

| Key | Type / Purpose |
|---|---|
| `quests` | Table of character tracker/feature toggles & layout (`enabled`, `locked`, `fontSize`, `width`, `maxHeight`, `pos`, `collapsed` — forced `false` on login, `closed`, `sectionHidden`, `sectionOrder`, `groupDungeons`, `theme`, `themeAccentMode`, `themeBorder`, `themeFont`, `themeOutline`, `vendorPrices`, `easyTank`, `easyTankGPS`, `easyTankOpenMap`, `easyTankShare`, `easyTankRun`, `easyTankSpots`, `easyTankCustomRoutes`, `upgradePage`, plus one-time migration flags `ahDefaultOn`, `upgradeDefaultOn`, `levelUpDefaultOn`, `easyTankDefaultOff`, `trackedOnTop`). |
| `setupDone` | `boolean` — `false` for fresh characters until the setup guide (`Core/Setup.lua`) is shown and closed. |
| `minimapAngle` | `number` (default `235`) — angle around `Minimap`. |
| `windowPos` | `{ point, relativePoint, x, y }` — standalone options/look window position. |
| `conflicts` | `{ [conflictKey] = "monra" \| "other" }` — user choices in "Who does what". |
| `conflictsAsked` | Tracks conflict rows shown to the user. |
| `conflictNotice` | Comma-separated `"feature>owner"` strings already announced at login. |
| `centerStore` | Persisted state donated to `MonraConflictCenter:Store()`. |
| `newestVersion` | Higher version string heard via `QTPVer` addon comms; cleared once current version catches up. |
| `bank`, `bankVer` | Cached bank item counts (`bankVer = 2`; older caches wiped on init). |
| `pace` | `Levelling/Pace.lua` per-character XP/level split history. |
| `bind` | `Levelling/Hearth.lua` learned Hearthstone `{ name, cont, wx, wy, ... }`. |
| `flightNodes` | `Tracker/FlightMasters.lua` / `Levelling/Flight.lua` saved known taxi node coordinates `{ cont, wx, wy }`. |
| `arrowPos` | `{ point, x, y }` — detached waypoint arrow frame position. |
| `rider` | `boolean` — set true once player mounts (`Levelling/Walk.lua`) to estimate mounted travel speed. |
| `shiplog` | Diagnostic log written only when `/qb shiplog` is active (`Levelling/Ships.lua`). |
| `trainer`, `trainerIgnored` | Scanned class-trainer services and ignored spell entries (`Trainer/TrainerSpells.lua`). |

### `QuestTrackerProNodes` (Account-Wide)

Managed by `Quests/Gathering.lua`: `zones[mapID]` list of player-gathered herbalism/mining node coordinates and skill metadata. Also `looks = { next, list = { { id = "my:<n>", name, v } } }`, the player's own tracker looks (`Core/Looks.lua`).

### `_G.QuestTrackerPro_MeshData` (LoadOnDemand Runtime Global)

Populated by `Nav/QuestTrackerPro_Nav_EK` (`[0]`) and `Nav/QuestTrackerPro_Nav_Kalimdor` (`[1]`) when `Levelling/Mesh.lua` calls `LoadAddOn` out of combat. Maps `row * 64 + col` tile keys to zlib-compressed CBOR binary strings.

---

## 4. QuestieDB Contract & Forever Overrides

- `Tracker/Base.lua` checks `LibQuestieDB.RequireContract(5)` (`CONTRACT = 5`). If missing/incompatible, `dbError` is set and the tracker safely stays inert while reporting the error.
- **Never query `_G.LibQuestieDB` raw without applying Forever fixes:**
  - `ns.FixQuestField(questID, key, value)` (`Core/Core.lua`): applies `QUEST_FILL` (e.g. `84185`, listed in `ns.ExtraQuestIDs`, missing from QuestieDB) and `QUEST_FIXES` (e.g. `8961` *Three Kings of Flame* item/text swap), caching fixed tables without mutating QuestieDB's source tables.
  - `ns.FixItemField(itemID, key, value)` (`Core/Core.lua`): enforces faction-specific `FACTION_OBJECTS` (e.g. *Trial of the Sea Lion* `15882`/`15883`), falls back to `ns.ForeverOnly` / `ns.ForeverDrops` when QuestieDB has empty `npcDrops`, and fills `ITEM_FILL` (e.g. `16689`).
  - Use `field(entity, id, key)` inside `Tracker/` or `QT.field(entity, id, key)` outside `Tracker/`.
- **Drop rates:** `ns.DropRate(itemID, npcID)` checks `DROP_FIXES`, then `ns.ForeverDrops[itemID]` (`{ npcID, chance, kills, ... }`), ignoring entries with `< 50` kills (`MIN_DROP_SAMPLE`). Classic cmangos drop rates are intentionally never used.

---

## 5. Inter-Addon Architecture, Conflicts & Comms

### Conflict Arbitration (`Core/Conflicts.lua` + `libs/MonraConflictCenter.lua`)

Overlapping features with third-party addons are never silently overridden without user visibility:

- `Core/Conflicts.lua` registers a provider with `MonraConflictCenter:Register(...)` (`MINOR = 4`).
- Each conflict row in `LIST` maps a feature (`tracker`, `tooltips`, `announce`, `autoAccept`, `autoTurnIn`, `givers`, `partyMap`, `objectives`, `nameplates`, `linkWindow`, `chatLinks`, `autoSell`, `autoRepair`, `gather`, `trainerAnnounce`, `levelUp`) to our setting (`ours`) and the rival addon's setting/profile (`get`/`set`/`enforce`/`manual`).
- **`undecided` behavior:**
  - `"yield"` — if the player hasn't chosen yet and the other addon's feature is active, QTP yields (`ns.Conflicts.Yields(feature)` returns `true`). Used for Questie tooltips, auto-accept/turn-in, givers, map pins, nameplates, chat links, Mastercraft/GatherMate2 gather nodes, WhatsTraining.
  - `"both"` — both run until the user picks in `/qb conflicts` (used for whole trackers like `EllesmereUIQuestTracker`, `!KalielsTracker`, `Leatrix_Plus`, `TomTom`, `ElvUI`, `GnomeLevelUp`, etc.).
- **Questie profile preservation:** Because Questie profiles are often account-wide while QTP settings are per-character, QTP saves Questie's prior setting in `Questie.db.profile.QuestTrackerProOff[key]` before turning it off and restores it on characters that yield back to Questie.
- **Sibling addons (`SIBLINGS`):** `MonraBagSystem` (`SellsJunk`, `Repairs`) is handled automatically (`auto = true` rows); when MBS handles junk/repair, QTP automatically yields live without asking.
- **Public conflict protocol (`conflictProtocol = 1`):** Exposed via `_G.QuestTrackerProAPI.GetHandledConflicts()`.

### Addon Message Prefixes (`CHAT_MSG_ADDON`)

| Prefix | File | Purpose |
|---|---|---|
| `QTPVer` | `Core/VersionCheck.lua` | Broadcasts `V1:<version>` to `GUILD` and `PARTY`/`RAID`/`INSTANCE_CHAT`; whispers back only to outdated peers (10 min rate limit per player). |
| `questie` | `Quests/QuestProgress.lua` | Questie v5 compatible wire protocol (`QuestieSerializer` + `"1short"` + AceComm `\001`/`\002`/`\003` chunking), party-only (`MAX_GROUP = 5`). Carries QTP `addon`/`ver` metadata so Questie never prompts version warnings. Passive listener when Questie itself is loaded. |
| `QuestieV1` | `Quests/QuestProgress.lua` | Read-only decoding of Questie's deflated+CBOR quest visibility snapshots for `PartyMap.lua`. |
| `QTPLoot` | `Quests/LootReminder.lua` | Coordinates dungeon boss quest drop claims between QTP party members to avoid duplicate chat reminders. |
| `QTPSpot` | `EasyTank/EasyTankShare.lua` | Syncs learned dungeon quest NPC positions (`S1:` spots, `D1:` per-dungeon checksum digests) across party/guild, throttled at `0.35s`. |

### Public `_G.QuestTrackerProAPI` (`Tracker/API.lua`, `version = 1`)

Consumed primarily by **Who Won That** (`WhoWonThatAPI`) and **Monra Bag System** (`MonraBagSystemAPI`):

- `IsReady()` — `true` when `QuestieDB` loaded and contract matched (`dbError == nil`).
- `IsBossNPC(npcID)` — checks Forever Dungeon Journal / native boss tables.
- `GetItemQuestInfo(itemID)` — returns `{ startsQuest, neededBySelf, neededByParty }`.
- `GetDungeonQuests(dungeonKey, dungeonName)` — merges ForeverDungeonJournal + QuestieDB zone index + log quests with status (`complete`, `in_log`, `available`, `prereq`, `locked`, `done`), upgrades, and item needs.
- `OpenQuestDetails(questID)`, `PointToQuest(questID)` — opens details window or sets waypoint.
- `GetQuestItemNeeds()`, `GetQuestItemsFromNpc(npcID)`, `PointToQuestItem(itemID, npcID)` — unfinished log item needs + drop sources.
- `GetTheme()`, `OnThemeChanged(fn)`, `OnQuestLogChanged(fn)` — theme & throttled quest-log-moved subscription (`C.questLogMoved()` prevents redundant downstream scans).
- `SetExternalSection(key, data)`, `ShowsExternalSections()` — a companion's own section in the tracker (Monra UI: the hunter's tracked beast).
- `OpenCleanup()`, `IsObsoleteQuestItem(itemID)` — quest item cleanup integration.
- `IsToastShown()`, `RepositionToasts()` — coordinate toast stacking.
- `conflictProtocol = 1`, `GetHandledConflicts()`.

## Auction prices: ownership (summary)

QTP **scans** the auction house (`Auction/Scan.lua`) and hands the finished scan to `MonraAHData.Submit` (`Scan.SharedPrices` converts the keys). `Monra - Libraries` **stores** it, merges it with its published data and **writes it into Auctionator's database** so addons such as SkillUp see it. QTP never writes to other addons' data and never fakes another addon's global; the library never scans. Full table and rules: `D:\ai\INTEGRATION_CONTRACT.md`, section "Auction prices: who does what".
