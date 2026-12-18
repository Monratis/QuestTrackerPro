# WoW Forever Client Constraints, UI Patterns, and Locales

## 1. Lua 5.1 Compatibility & VM Limits (`Interface: 16001`)

Although `tools/check.lua` and CI run Lua 5.4 (`luac -p`), **the WoW Forever game client compiles addon Lua with a Lua 5.1 parser and VM limits**:

| Constraint | Game Limit | Checked By `tools/check.lua` | Mitigation |
|---|---|---|---|
| Forbidden operators | `&`, `\|`, `~`, `<<`, `>>`, `//` | Stage 2 lexer (`scan51`) | Use `bit.band`, `bit.bor`, `bit.bxor`, `math.floor(a / b)`. |
| Forbidden control flow | `goto`, `::label::` | Stage 2 lexer (`scan51`) | Restructure loops / early returns. |
| Upvalues per function | **60** | Stage 2 (`luac -l -l -p`, subtracting `_ENV`) | Store shared state in a table (`C`, `S`, state table) rather than closing over dozens of file locals. |
| Alive locals per function | **200** | Stage 2 (`LOCALS_LIMIT = 200`, `LOCALS_MARGIN = 25` -> fails above **175**) | Scope temporary helpers in `do ... end` blocks (see `Quests/LootReminder.lua`), group variables into tables, or split functions. |

> **Do NOT touch positional format specifiers (`%1$s`, `%2$d`)** in `Core/Locales.lua`. WoW's `string.format` supports them natively, and `tools/check.lua` validates them properly.

---

## 2. WoW Forever (`16001`) API Quirks & Defensive Guards

WoW Forever blends Classic game data/behavior with modern Retail UI namespaces (`C_QuestLog`, `C_Map`, `C_AddOns`, `C_EncodingUtil`, `Settings`, `BackdropTemplateMixin`). Follow these house patterns:

- **Feature-detect hybrid APIs with Classic fallbacks:**
  - Addon metadata/loading: `(C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata`, `(C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded`.
  - Chat prefixes/filters: `(C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix) or RegisterAddonMessagePrefix`, `(ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or ChatFrame_AddMessageEventFilter`.
  - Quest trivial range: `ns.QuestTrivialRange()` (`Core/Core.lua`) calls `C_QuestLog.GetTrivialRange()` -> `UnitQuestTrivialLevelRange("player")` -> fallback `8`.
  - Backdrops: `CreateFrame(kind, name, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)`, then guard `if f.SetBackdrop then ... end`.
  - Gradients: Guard `tex.SetGradient and CreateColor`, fall back to `SetGradientAlpha`, then plain `SetAlpha`.
  - Atlases & masks: Always check `C_Texture and C_Texture.GetAtlasInfo(name)` and wrap `SetAtlas` / `SetMask` in `pcall` with texture fallbacks (`Core/Theme.lua` `SetAtlasSafe`).
- **Secret values (`issecretvalue`):**
  - Several client calls (unit fields, dead checks, auction values, distance/position values) can return secret values in Interface `16001` that error if compared or concatenated.
  - Guard untrusted client returns with `issecretvalue ~= nil and issecretvalue(v) == true` (see `Core/Prices.lua`, `EasyTank/EasyTank.lua` `safeStr`/`safeNum`, `EasyTank/EasyTankLocator.lua`, `Trainer/TrainerSpells.lua` `plain()`).
- **Instance coordinates (`UnitPosition`):**
  - Inside instances, `UnitPosition("player")` returns `(nil, nil, nil, instanceID)` — no coordinates.
  - `EasyTank/EasyTankLocator.lua` solves this without external addons by cycling `C_SuperTrack.SetSuperTrackedMapPin` across known flight masters and least-squares fitting `C_Navigation.GetDistance()`, restoring the player's prior supertrack target afterward.
- **Combat lockdown & Taint:**
  - `QuestTrackerProItemNow`, per-row quest item buttons (`Tracker/ItemButtons.lua`), and `QuestTrackerProArrowUse` (`Levelling/Arrow.lua`) inherit `SecureActionButtonTemplate`. Never call `Show`, `Hide`, `SetPoint`, `SetSize`, or `SetAttribute` while `InCombatLockdown()` is true — set `C.syncPending = true` (or `jumpUI.pending = true`) and apply on `PLAYER_REGEN_ENABLED`.
  - Never call `QuestMapFrame_OpenToQuestDetails` (session-wide taint on Forever) or open the WorldMap from addon code during combat (`Tracker/Base.lua` `showInLog`).
- **In-game error visibility:**
  - WoW Forever hides Lua errors unless `scriptErrors` is enabled. `Core/Core.lua` chains `seterrorhandler` to capture `QuestTrackerPro` errors into `/qtp errors` (`ns.ReportError`, `ns.ShowErrors`), rate-limiting `debugstack` scans to 5/sec for performance.

---

## 3. UI, Themes, and Assets

### Theme Engine (`Core/Theme.lua` & `Tracker/Base.lua`)

- `ns.Theme` resolves visual tokens (`bg`, `band`, `border`, `accent`, `title`, `questTitle`, `text`, `dim`, `done`, `warn`, `info`, `shop`, `purple`, `hover`, `barBg`, `rule`, `itemBorder`, `headerLineAlpha`, `backdrop`, `font`, `lay`, `headerArt`, `trackerBgAlpha`, `trackerEdge`, `hoverWhite`) into the tracker's `C` table via `ns.Theme.ApplyTo(C)`.
- More built-in looks live in `Core/ThemeLooks.lua` (`T.RegisterLook`). Per-look knobs read by the tracker: `card.edgeFile`/`edgeSize`/`edgeInset` (framed card, pooled frame), `cardAll` + `sectionPlate` (Slate: cards in every section, labels on plates), `bar.style` `"segments"`/`"none"`, `bar.tex`, `header.iconAtlas`, `headerArt`/`sectionArt`/`nativeHead`/`poi`/`plainLevel`/`abandonHover` (Classic: the game's own tracker art), `countRight`, `chipBox`, `lineColor`.
- **Auto** follows the UI in use: EllesmereUI (its quest tracker's colours, line, sizes and font, read live from `_EQT_DB`; its Blizzard/Classic styles give the Classic look), ElvUI, Tukui, NDui (their colours, font and bar texture, as a list without boxes), else the Classic look (the game's own interface).
- External panels (`ArrowPanel.lua`, `Auction/UpgradeWindow.lua`) read `ns.QT.look()` and `ns.QT.skin(frame, header)` so all floating panels automatically track theme changes (`ns.Theme.OnChange`).
- Dialogs and options widgets use `ns.Theme.RegisterDialog`, `SkinCheck`, `SkinButton`, `SkinClose`, `SkinScrollBar`.
- **House look conventions:**
  - Flat `Interface\\Buttons\\WHITE8X8` backdrop with `edgeSize = 1`.
  - Cards/toasts/alerts use a subtle top sheen (`BACKGROUND`) and a 3 px left semantic stripe (`C.done` green, `C.warn` orange, `C.info` blue, `C.shop`/gold, `C.purple`).
  - Reuse widget pools (`Tracker/Lines.lua`, `Quests/MapLayer.lua`); never allocate new frames per refresh.
  - Never create hardcoded colors for UI chrome — read from `C` (except semantic colors like item quality or class colors).

### Custom Media & Licensing

- **`Media/*.tga`** (15 files: `Area`, `Arrow`, `ArrowHere`, `Dot`, `DotRing`, `GatherRing`, `Glow`, `LuHalo`, `LuLine`, `LuRays`, `LuSoft`, `Ring`, `Round`, `Star`, `UpArrow`): 32-bit RGBA uncompressed TGA, white base tinted via `SetVertexColor`, power-of-two dimensions. Referenced without extension: `"Interface\\AddOns\\QuestTrackerPro\\Media\\Arrow"`. Adding a new texture requires a full **game client restart** (not `/reload`).
- **`Maps/*.blp`** (102 files): Drawn WoW Forever dungeon maps by **Santiago Reyes** (*Atlas de Azeroth: Forever*, `sreyesmaps.com`), used with permission. These textures are **not** covered by the repo's MIT license — preserve credit and never replace them with third-party addon map art.

---

## 4. Localization Rules (`Core/Locales.lua`)

- `enUS` is the base table; the other 9 locales (`deDE`, `frFR`, `esES`, `itIT`, `ptBR`, `ruRU`, `koKR`, `zhCN`, `zhTW`) inherit missing keys from `enUS` via metatable.
- Whenever you add or rename `L.SOME_KEY`:
  1. Add it to `enUS` (and translations if applicable).
  2. Never leave orphaned keys in non-`enUS` locales (`tools/check.lua` fails if any translation defines a key absent from `enUS`, or if any code references an `L.KEY` absent from `enUS`).
  3. Match `string.format` placeholder counts and types (`%s`, `%d`, `%1$s`, etc.) identically between `enUS` and every translation (`tools/check.lua` enforces `sameArgs`).
  4. Literal percent signs not acting as placeholders (e.g. `"Drop rates (%)"`) work because `check.lua`'s `placeholders()` skips `%` without a conversion specifier, though inside formatted strings use `%%`.
