<!--
CurseForge project page text. Not packaged (see .pkgmeta).
Paste "Summary" into Project settings -> Summary, and everything under "Description" into the description
editor with the Markdown format selected.
-->

# Summary

Quest tracker for WoW Forever that tells you what to do next to level faster, with turn-in advice, quest givers and party progress on the map, quest tooltips, chat links, upgrade tags, dungeon reminders and a dungeon GPS.

# Description

## Quest Tracker Pro

![Quest Tracker Pro](https://raw.githubusercontent.com/Monratis/QuestTrackerPro/main/images/01-hero.png)

A movable quest tracker for **WoW Forever** that replaces the default one while it is on. It shows the quests that belong to where you are, the open world zone or the dungeon you are in. Quest data (objectives, spawns, quest givers, chains, requirements) comes from **QuestieDB**.

Right-click the tracker header, click the minimap button, open **Options > AddOns > Quest Tracker Pro**, or type **`/qtp`** to open the settings. Type **`/mqt`** (or `/qtp toggle`) to turn the tracker on or off.

### Screenshots

![Always know what to do next](https://raw.githubusercontent.com/Monratis/QuestTrackerPro/main/images/02-what-next.png)

![Your quests on the map](https://raw.githubusercontent.com/Monratis/QuestTrackerPro/main/images/03-map.png)

![Notifications](https://raw.githubusercontent.com/Monratis/QuestTrackerPro/main/images/04-alerts.png)

![Dungeons](https://raw.githubusercontent.com/Monratis/QuestTrackerPro/main/images/05-dungeons.png)

![Quest with your party](https://raw.githubusercontent.com/Monratis/QuestTrackerPro/main/images/06-party.png)

![Themes: Default and Minimal](https://raw.githubusercontent.com/Monratis/QuestTrackerPro/main/images/07-themes.png)

### Features

- **Quests here:** quests from your log that belong to this zone, sorted by distance to the next objective or the turn-in, with objectives and progress bars.
- **Turn in first:** tells you when handing in finished quests in this zone is faster than questing on. It suggests a turn-in when it is on your way, when nothing is left to do here, when it levels you up, when it opens follow-up quests of a chain, or when several quests end at one stop. It also lists the quests the turn-in opens next. Click for a waypoint.
- **Your level counts:** quests that are too hard yet are not pushed on you. They move to the bottom of the list, and a notification tells you when your level is right for them.
- **Tracked:** quests you track in the quest log are shown at the bottom wherever you are, with where they are done; once you are in their zone they join its list.
- **Quest items:** a button next to each quest with a usable item, plus one big button (with a key binding) that lights up when the item should be used right here.
- **Rewards:** upgrade tags on quests whose rewards are upgrades for you, using Pawn and GearQuestForever when installed, including upgrades further along a quest chain.
- **Quest givers on the map:** a "!" over NPCs and objects with a quest you can take now, on the world map and the minimap.
- **Rare mobs and drops:** a "what to look for" card in the quest details (3D model, level, rank, drop chance), alerts when a rare mob you need shows up, and hints on who drops items only a rare mob carries.
- **Key chains:** quests of the Onyxia attunement and the Tier 0.5 set get a small icon, and the tooltip shows the step (needs ForeverDungeonJournal for exact steps).
- **World map areas:** right-click a quest to open the world map where its next step is and see its areas as red circles and NPC patrol routes as red lines.
- **Dungeons:** quests that are easy to miss (picked up inside, items dropped by bosses), with guide notes from ForeverDungeonJournal when installed.
- **Dungeon Map GPS:** numbered boss order, tank routes, floor transitions and a compact GPS window with your position inside dungeons (`/dm`), plus a route overlay on the dungeon map. Experimental player locator.
- **Bags and bank:** a warning when a quest item sits in your bank, items to buy from a vendor in this zone, and a clean-up list of quest items no quest needs any more.
- **Notifications:** small toasts when you loot something for a quest or a quest is ready to turn in (with the face of the NPC to turn it in to). They replace Blizzard's yellow quest progress text.
- **Waypoints:** Alt-click a quest, or click a place name in an objective, for a waypoint to the nearest objective, turn-in or quest giver (TomTom when installed, otherwise the game's map pin).
- **Party progress:** works with party members who use Questie (or this addon): you see their progress under each objective, they see yours, and their objectives show on the world map and minimap in their class colour.
- **Quest counter:** the tracker header shows your quest log count (e.g. 12/40), orange near the limit and red when full.
- **Themes:** the tracker and every window follow your chosen theme.
- **Tooltips:** mobs, items and objects your quests need show the objective with your and your party's progress.
- **Quest links:** quest links in chat show the level, a click shows the quest's details. Shift-click a quest in the tracker to link it.
- **Auto quests (off by default):** turns in finished quests and accepts new ones by itself, never in dungeons. Hold Shift to skip.
- **Announce (off by default):** tells your party chat when a quest objective moves on.

### Requirements

- **QuestieDB** (required)
- Optional: Questie, TomTom, Pawn, GearQuestForever, ForeverDungeonJournal

### Commands

- `/qtp` (or `/bqt`) opens the settings window (`/qtp toggle` turns the tracker on or off, `/qtp clean` opens the quest item clean-up).
- `/mqt` turns the quest tracker on or off; `/mqt clean` opens the quest item clean-up.

### Credits

The drawn maps of the new Forever dungeons in EasyTank are the work of **Santiago Reyes** (Atlas de Azeroth: Forever, https://sreyesmaps.com), used with his permission. They are his reinterpretations, not official Blizzard art, and are not covered by the addon's MIT license.

### Feedback and source

Bug reports and suggestions are welcome in the issue tracker on GitHub. The source code is on GitHub under the MIT license: https://github.com/Monratis/QuestTrackerPro

*Quest Tracker Pro is a fan-made addon and is not affiliated with Blizzard Entertainment or the WoW Forever team.*
