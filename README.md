# Quest Tracker Pro

A quest tracker for **WoW Forever**, built to make levelling faster. Open the settings with **`/qb`** or by right-clicking the tracker header; toggle the tracker with **`/qb toggle`**.

- **Quests here** – quests from your log that belong to the zone or dungeon you are in, sorted by distance to the next objective or turn-in, with objectives and progress bars.
- **Turn in first** – tells you when handing in finished quests in this zone is faster than questing on (follow-up quests and your level taken into account).
- **Your level counts** – too-hard quests move to the bottom, and a notification tells you when your level is right for them.
- **Tracked** – quests tracked in the quest log show at the bottom wherever you are.
- **Quest items** – a button next to each quest with a usable item, plus one big button (with a key binding) where the item should be used right here.
- **Rewards & upgrades** – upgrade tags using Pawn and GearQuestForever when installed, including upgrades further along a quest chain.
- **Party progress & tooltips** – shares progress with Questie users and shows quest objectives in tooltips of mobs, items and objects.
- **Quest links & auto quests** – quest links in chat with level, optional auto turn-in/accept and party progress announcements.
- **World map areas** – right-click a quest to open the world map and see its objective areas and NPC patrol routes.
- **Quest givers on the map** – a "!" over NPCs and objects with a quest you can take now, on the world map and the minimap.
- **Rare mobs & key chains** – a "what to look for" card in the quest details, rare mob alerts, and icons on the Onyxia attunement and Tier 0.5 quest chains.
- **Walking routes** – the waypoint arrow and map line follow navigation maps built from the game's terrain and buildings (`/qb maps`).
- **Dungeon Map GPS** – boss order, tank routes and a compact GPS window inside dungeons (`/dm`).
- **Dungeon reminders & clean-up** – missable dungeon quests, bank reminders, vendor items to buy, and quest item clean-up (`/qb clean`).

Requires **QuestieDB** and **Monra - Libraries**. Optional: Questie, TomTom, Pawn, GearQuestForever, ForeverDungeonJournal.

## Releases

Pushing a `v*` tag builds the zip with the BigWigs packager and uploads it to CurseForge (project 1842465). The CurseForge API token is the `CURSE` repository secret.

## Credits

The drawn maps of the new Forever dungeons (the textures in the `Maps` folder) are the work of **Santiago Reyes** ([Atlas de Azeroth: Forever](https://sreyesmaps.com)), used with his permission. They are his reinterpretations, not official Blizzard art.

## License

MIT, for the addon's own code and files. Santiago Reyes's maps in the `Maps` folder remain his work and are not covered by the MIT license.
