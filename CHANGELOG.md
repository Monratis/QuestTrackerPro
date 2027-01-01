# Changelog

## 1.0.0.259

- Tightened vertical spacing between consecutive collapsed section headers in plain themes.

## 1.0.0.258

- World map panel API for Monra UI (`Tracker/PanelAPI.lua`) and improved map focus/selection syncing (`Tracker/API.lua`, `MapLayer.lua`, `MapList.lua`, `QuestAreas.lua`, `GoThere.lua`, `Sections.lua`).
- EasyTank sharing: validates that addon messages come from a group/guild channel or a whisper from a group/guild member.
- Auction search: base items without a suffix only match auctions without an item suffix.
- Updated CurseForge links for QuestieDB and Monra - Libraries.

## 1.0.0.257

- Upgrades search: your own scan no longer hides what it did not see; Monra Libraries' prices fill the gaps, and of
  two prices of an item the newer one counts.
- Controller: on OpenMap's controller view of the world map the quest marks, quest areas, routes and the arrow's trail
  are drawn where they belong, and the pad's cursor shows their tooltips.
- Chat messages, tooltips and settings say "QB" instead of "QTP".

## 1.0.0.256

- Unfinished dungeon quests are not listed outside the dungeon, tracked or not.
- Auto accept stops at a quest with a reward to choose.
- The level-up card is smaller, and works better with a controller.
- Monra UI's auction window can show the upgrades page inside itself.
- Controller: the on-screen keyboard fills the price and search fields.

## 1.0.0.255

- An error window that opens by itself waits for the end of a fight and no longer takes the keyboard; it has our own close cross.
- Theme editor: your own looks' button no longer lies under "New".
- GatherMate2 data that is installed but off is recognised correctly.

## 1.0.0.254

- Controller: the upgrade page of the auction window takes the pad as soon as it is opened.

## 1.0.0.253

- Upgrade window: a button's tooltip opens below it and no longer covers the window's title and tabs.

## 1.0.0.252

- With "Gamepad support" off (Monra Libraries), the tracker still keeps out of the way of the game's gamepad interface.

## 1.0.0.251

- Controller: the tracker starts on the first quest, the upgrade window on the gear and the setup guide on Next.

## 1.0.0.250

- Lore questions (English client): the right answer of Parqual Fintallas and Braug Dimspirit is marked green in the conversation window.
- Restart the game after this update: it adds a new file.

## 1.0.0.249

- Quest names in the "left the dungeon with open quests" and "abandoned grey quest" messages are clickable links.

## 1.0.0.248

- Auto quests leave an NPC that asks a question alone: when there are two or more answers, you pick.

## 1.0.0.247

- With Monra UI, the beast a hunter tracks in the pet training window shows as its own section in the tracker.

## 1.0.0.246

- Flight times in routes are more accurate: the real length of each flight and the speed of timed flights.
- "Important quests" are always at the very top of the tracker, above Tracked and Weekly, also with your own section order.
- The arrow no longer sends you by flight paths you have not learned. Open the flight map at a flight master once on each continent so your flight paths are read again.
- When no walking route can be found, the world map now shows a dashed line towards the goal instead of nothing.
- A route is found also when you or the goal stand on a spot cut off from the roads.
- Bridges and tunnels on the way are drawn like the rest of the walk, not like a ride.
- The way between the Wetlands and Loch Modan keeps to the road and goes through the Dun Algaz tunnels, not over the mountain.
- Kalimdor: routes go through the Talondeep Path and Timbermaw Hold tunnels along their bends, and no longer
  cross the ridge in western Azshara or the mountains into Mulgore.
- A long leg to a place no walk reaches is drawn dashed, as a guess, not as a way to walk.

## 1.0.0.245

- An abandoned quest no longer stays in the tracker.
- "Monra: Canvas" theme: the panel of route steps beside the tracker is painted in the same style.
- "Canvas" has its own card in the theme picker.
- /qb why opens in a window you can copy from, and also lists the quests the tracker skips.
- Dungeon quests show for each wing of Scarlet Monastery and Blackrock Spire in Who Won That's loot book.

## 1.0.0.244

- "Monra: Canvas" theme: the tracker has no window any more. Each block sits on its own stroke of ink and the world shows between them.
- In it quest levels are shown in rings of their colour, a quest ready to turn in gets "?" and a gold stroke, and headings are painted in gold.
- Restart the game after this update: it adds new files.

## 1.0.0.243

- With several dungeons, one "Dungeon quests" header over them: a click folds the whole list.
- "Tracked" is now at the top of the tracker (also if you had your own section order; you can move it back).

## 1.0.0.242

- Fixed blocked actions on the world map and with the gamepad: Quest Buddy no longer opens the map or shows the game's popups itself.
- The world map no longer opens by itself: the chat names the zone, press M.
- The Lua error window keeps the whole stack of every error.

## 1.0.0.241

- The talent planner moved to Monra UI and is gone from Quest Buddy. Install Monra UI and keep its "New look: character windows" on to have it; your plans come over the first time both are on.
- Internal code cleanup.

## 1.0.0.240

- Monra UI's new group finder can ask where a dungeon's entrance is and show how long the walk takes.

## 1.0.0.239

- Fixed Lua errors with names and classes the game hides in combat (party map, quest sharing, quest progress).
- An error in one part of the addon no longer stops the others.

## 1.0.0.238

- Shift-click on a spell or an item puts its link into the chat line you have open, and no longer opens the chat itself: that could make the game block your own messages.
- The pace strip and the arrow panel follow the chosen text size again.
- `/qb perf` now measures every part of the addon, lists the longest frames with what ran in them, and shows the game profiler's own counts - to find what causes stutters.
- With Monra UI nameplates, the "!" beside a quest mob is left off where the plate already shows the count.
- All settings are in Monra Addons (Esc menu), the only place with them: the look editor, the tracker sections and the integrations list are pages there, no longer windows of their own.
- The dungeon plan works again, with dungeon names in your language.
- The upgrade window and the spell book panel use the chosen text size.

## 1.0.0.237

- Works with Monra UI's bags under their new addon name.
- With GW2 UI, "Who does what" asks who handles the quest tracker.

## 1.0.0.236

- "Monra: Canvas" theme: brush-stroke headings and no boxes round the quests.

## 1.0.0.235

- The quest window of Monra UI counts as an open game window.

## 1.0.0.234

- With Monra UI: the route, the quests to hand in and the party's progress in a column beside the world map.

## 1.0.0.233

- With Monra - Libraries 1.4.1.11, the tracker, its pop-ups, the arrow and the dungeon map can be moved in the Monra edit mode (also while the game's Edit Mode is open).
- A new "Monra" look: the themes the Monra addons share (Monra - Libraries 1.4.1.10), as Monra Addons has it or one for the tracker alone. The other looks and your own are unchanged.
- Notifications about an item to use (the sleeping bag, dungeon buff items): click the picture to use it. The same item can be bound to a key or controller button (Key Bindings, AddOns), and while the tracker has the controller Y uses it, or the item of the quest the controller stands on.
- Right-click a quest for a menu: minimise, hide from the tracker, details, map, link, share, abandon, lock.
- Hidden quests stay hidden (also when the game tracks them again after progress); "Hidden quests" at the bottom of the tracker brings them back. A quest untracked in the quest log leaves the tracker too, until tracked again.
- New, off by default: fold or hide the tracker in combat or in instances.
- The quest you pick on the map or in the quest log is marked in the tracker and listed there wherever it is.
- The tracker now shows what the game's one does: quest pop-ups, tracked achievements, recipes (with reagent counts), collections, Traveler's Log activities, initiative tasks, bonus objectives and world quests; scenario stages and zone event widgets stay visible.
- Controller Forever's "Show / Hide Quest Tracker" hides and shows this tracker; the game's quest shortcut (LB + RB + D-pad Up) hands it the controller.
- Clicks work as in the game's tracker: a self-completing quest is turned in by the click, Shift with no chat line open stops tracking, each tracked thing opens its own window, and the quest menu has "Focus".
- "Find Group" eye on quests that have it (an option, on by default), rewards on hover for bonus objectives and world quests (an option, off by default), and the game's tutorial arrows point at this tracker.
- Also as in the game's tracker: the time-running-out warning of world quests, threat quests, clocks of timed achievements, the next waypoint of the followed quest and the money a quest asks for, item buttons on bonus and world quests, the map ping and the reward pop-up beside this tracker.
- Progress bar objectives show their percentage, timed achievement criteria count down, and Edit Mode's "Text Size" slider sizes this tracker too.
- The quest list beside the world map (M) shows our upgrade or chain tag, and on hover distance, why it is worth doing and party progress (can be switched off).

## 1.0.0.232

- Fixed: a Lua error at login when the shared Monra window size was not 100%.

## 1.0.0.231

- New installs: abandoning grey quests and announcing progress start switched off.
- In Monra Addons: the Plater option only shows with Plater installed; "Who does what" is the button at the bottom of the window.
- In Monra Addons: new group "Alerts and nameplates"; gathering and quest areas moved under the map, route steps under the arrow.
- Sharing quest NPC spots (Dungeon Map) has its own switch.
- The Dungeon Map GPS button only shows where there is a window to open, so it no longer turns the map off.

## 1.0.0.230

- The tracker, arrow, alerts and windows follow the shared Monra window size (Monra - Libraries 1.4.1.3); windows never grow past the screen.

## 1.0.0.229

- Fixed: "script ran too long" could appear when the walking map of a continent was read for the first time.
- Fixed: the route search kept to its few milliseconds a frame only roughly; it could take several times that.
- Lighter route search: about a third less time, with far less memory thrown away, the same ways found.
- The arrow no longer looks for a shortcut while you follow the way it shows.
- Lighter still: a way to a nearby place no longer works out the walk to every dock and flight master on the continent; the route plan asks each pair of stops once; a look for a shortcut takes less of each frame.
- Fixed: a way only guessed (no walk known) could be taken for a real, shorter one.

## 1.0.0.228

- Fixed: a bag upgrade arrow could stay missing after an item that was still loading.
- Fixed: the arrow on a newly opened bag could be late by several seconds now and then.

## 1.0.0.227

- Performance: the upgrade arrows in bags are worked out only when something changes (another item in a slot, other gear, level or talents), and the interface's frames are no longer walked through over and over.
- Performance: with a full quest log the minimap marks appear over a few frames (nearest first) instead of stopping the game for a moment after login.

## 1.0.0.226

- Controller Forever: its auto accept and turn in stand down while ours is on.
- Controller: the tracker and its route stay on screen in the Gamepad interface style (setting "Show with a controller"). `/mlib pad`, or the "use Monra panels and pop-ups" binding, takes the pad to the tracker.

## 1.0.0.225

- Quest rewards show the same upgrade share as the tooltip and Who Won That; of two rewards over +300% the one that adds more is marked.
- Routes: a flight master of the other faction no longer counts as a flight point you have discovered.

## 1.0.0.224

- Gear upgrades: a share over +300% now reads ">+300%" and a good item over a worthless one (spirit and intellect on a hunter) is measured against an ordinary piece of what you wear, not as +1000% of nothing.
- Who Won That can ask Quest Buddy how big an upgrade an item is (and be told when it changes), and where a dungeon boss stands on the dungeon map, for its Loot Book.
- Arrow and routes: flight points the game says you have discovered count at once, without opening the flight map first; a character that knows riding is timed on a mount; flights are weighed against winding walks more fairly.

## 1.0.0.223

- World map and minimap: every dungeon and raid entrance is named, Forever's new ones too, and pointing at one lists its bosses where known; Dire Maul's three wings are told apart. Turn it off with "Dungeon entrances on the map". On OpenMap's map, single entrances are left to its own icons.

## 1.0.0.222

- Dungeon Map: floor maps are built in (OpenMap is no longer needed), bosses show their faces and a tick when dead, with advice for the tank.
- World map and minimap: the four Scarlet Monastery wings and Stratholme's two sides are named at their entrances.
- Arrow: clicking a quest (tracker or the world map's list) makes the arrow lead to it; a quest you stopped tracking is left out of the route; a new setting lets the arrow set the tracked quest.
- Controller: the quest item button of the pop-up and of the arrow can be pressed with the pad once you give the pad to that panel.
- Setup guide translated into all supported languages, and tidied up (cards, long texts, one guide at a time).
- Fixed: double frames on some windows with the stock interface, and textures disappearing under EllesmereUI's skin.
- Fixed: our drawings on the world map no longer hide under the game's explored areas and quest shading.

## 1.0.0.221

- Controller: the windows you open (upgrades, quest details, cleanup, settings and look editor, sections, setup guide, drop-down lists) can be used with a gamepad: D-pad, A, X, LT/RT, LB/RB and B (needs Monra - Libraries 1.3.0).
- Controller: the panels next to the spellbook, talents and auction house, the arrow panel, the dungeon map and the pop-ups can be used too: run `/mlib pad` (put it in a macro) or bind "use Monra panels and pop-ups", and B gives the pad back.
- Settings (Monra Addons hub): pictures for the theme, the nameplate quest marker, the waypoint arrow, the big quest item button and the loot notifications.

## 1.0.0.220

- Faster, smaller navigation data with fewer dead ends.
- A quest you click on the other continent now gets a route (hearthstone, teleport, boat, zeppelin, tram).
- Upgrade percentages are counted the same way Pawn counts them.
- Settings grouped into modules that can be switched off as a whole.
- In the Gamepad interface style the tracker steps aside for the game's own.
- Fixes in the tracker, auto abandon, routing, auction, talents, loot reminder, gathering and quest links.

## 1.0.0.219

- Much faster route to a quest you click: the way to be drawn no longer waits in line behind the travel time calculations, and gets more of each frame.
- Auto abandon no longer drops quests that are still green: "grey" is now the game's own range, not a fixed 9 levels (it mattered from about level 45).
- Look editor: the card stripe switch works.
- Small arrow fix for targets in caves.

## 1.0.0.218

- Talent plan: with "Spend planned points automatically" ticked, leaving plan mode now really spends the planned points, even with the talent window still open.
- Fixed the route line on the minimap still being drawn at the wrong scale in some places, where it could slide about.

## 1.0.0.217

- Talent plan: a visible "Spend planned points automatically" checkbox in the plan panel, and it is now on by default. Planned points are also spent right after you leave plan mode.
- Auto share: the quest you counted up lately is no longer shared once its objectives are more than 150 yd away (you have moved on).

## 1.0.0.216

- Auto share no longer assumes a party member is next to you when the game cannot measure the distance: it uses the map positions, and shares nothing if even those are unknown.

## 1.0.0.215

- Auto share in the open world is stricter: only a quest of the zone you are standing in is shared, and only with party members who are in that zone too.

## 1.0.0.214

- Fixed the route arrow cutting through the wall when you get close to a tower with a winding ramp (e.g. the Orgrimmar flight master): the route now keeps to the level you are on, and the arrow no longer jumps a loop up the ramp.

## 1.0.0.213

- Click a quest mark on the world map (objectives, party quests) to make that quest the priority: the arrow now leads you there. Shift-click still opens the quest details.

## 1.0.0.212

- Fixed minimap marks (quest givers, objectives, gathering nodes, route line) sliding about instead of staying put: the minimap's real indoor/outdoor scale is now detected, not guessed from IsIndoors().

## 1.0.0.211

- Much faster auction house scan: rows are read with a bigger share of each frame, item data is requested while the rows are still being read, and the scan no longer re-reads rows whose data has not arrived.
- Faster upgrade search: item data is requested in larger batches and retried more often.
- A scan can no longer cut off the last part of the server's answer.

## 1.0.0.210

- Monra - Libraries is now a required dependency (install it from CurseForge); the addon's own copy of the "who does what" conflict handling is gone, the shared one is used.

## 1.0.0.209

- With Monra - Libraries installed, its auction prices also fill in item values and costs when no price addon knows the item.

## 1.0.0.208

- New commands: **/qb** (or **/questbuddy**) replace /qtp, /bqt and /mqt. `/qb toggle` shows or hides the tracker; `/qb why`, `clean`, `test`, `notify` and `loot` do what the /mqt ones did.
- Upgrades: calmer upgrade percentages over weak gear.
- Upgrades: fixed Survival (Melee) hunters scoring almost every item at zero; Protection warriors and paladins no longer see huge percentages from crit, hit or armor.
- Automatic quest sharing: a party member now has to be twice as close.

## 1.0.0.207

- Upgrades: more realistic upgrade percentages over weak gear (level-based floor with Quest Buddy's own weights) and tuned stat weights.

## 1.0.0.206

- Upgrades: hunters, warriors, rogues and cats no longer get points from spell power, or from the crit, hit, haste and mana of caster gear.

## 1.0.0.205

- New name and logo: **Monra - Quest Buddy**. Settings, commands and saved data stay as they were.
- Upgrades: the auction search looks at items from 5 levels below to 5 above yours (50-60 at level 60).
- Upgrades: our auction scan keeps the price of every item, so other addons can use it.
- "Who does what": pick who shows the upgrade % on tooltips (Quest Buddy or Pawn) and who scans the auction house (Quest Buddy or Auctionator).
- Upgrades: with Monra - Libraries installed, its auction prices are searched when there is nothing fresher.

## 1.0.0.204

- Fixed buying from the upgrades list: the buy dialog no longer stays on "Checking live auctions...".

## 1.0.0.203

- QTP scale: your talents count - the tree with most points picks the spec, talents that multiply or convert stats change what those are worth, and hit from talents lowers the hit still wanted from gear.
- QTP Upgrades tab: "Levels ahead" no longer overlaps "Max price" and shows its value; it sits under the slot list now.
- Fixed a Lua error in the upgrade search with Auctionator's prices on items with a suffix ("of the Bear").

## 1.0.0.202

- QTP Upgrades: Buy now buys right in the list (live price, then one click), also with Auctionator installed. "Open in Auctionator" is still there.
- Upgrades window: clicking an auction item opens that buy dialog at the auction house.
- No auction addon (or it has no prices)? Upgrades now scans the auction house itself (once every 15 minutes). With Auctioneer or TradeSkillMaster, "Refresh prices" runs this scan too.
- Better gear already in your bags counts: nothing worse than what you carry is suggested.
- The own scan waits for the whole answer from the auction house (it takes about a minute) instead of giving up early or reading only a part, and leaves your own auctions out.
- The first search shows upgrades as they are found instead of only a progress bar.
- New scoring of our own, "QTP" (per class and spec, follows your talents): used when you have neither Pawn nor GearQuest, or pick it under "Score by". Quest rewards use it too.
- The QTP scale counts hit only up to what misses against Onyxia (8% for attacks, 16% for spells).
- QTP scale, healers: spell power counts as healing (also where the game reports it as spell damage only).
- QTP scale: items with separate spell damage and healing numbers count each as it is.
- With Pawn or GearQuest installed, the first-start guide asks which scoring to use, and /qtp has a "Gear scoring" option. Quest rewards follow the choice.
- QTP scale: item tooltips show the score and how big an upgrade it is; upgrades in the bags (the game's own or a bag addon's) get a green arrow (switch: "QTP scores on items" in /qtp).
- "Levels ahead" (QTP Upgrades tab): list what you can wear up to 10 levels from now.
- A slot with nothing to show says why: the level its next upgrade needs, or that it is over your max price.
- Wielding a two-hander: a one-hander with a shield or off hand that beats it together is now suggested ("with ..."), even when neither would alone. The price and your max price count both; a shield or weapon already in your bags is used for free.
- While you hold a fishing pole, upgrades are compared with the weapons in your bags, not with the pole.
- Rogues with Backstab, Ambush or Mutilate: a weapon that would replace a needed dagger is marked "No dagger".

## 1.0.0.201

- Fixed a Lua error from system messages that the game hides from addons (the party quest section, "attempt to index local 'msg' (a secret string value)").
- The same protection for Auction House buy messages, messages from other players' addons and teleport cooldowns.

## 1.0.0.200

- Much calmer and lighter route planning and waypoint arrow pathfinding: crossing a zone border keeps your route, off-path checks and shortcut probes no longer spam recalculations, and failed mesh searches no longer run twice.
- Fixed the waypoint arrow randomly flipping backwards at road waypoints, sharp corners, and when paths finish calculating while moving.
- Improved flight master detection: saves and matches flight node IDs, reads `TaxiNodeGetType` when available, merges newly opened taxi maps instead of overwriting a continent, checks the same continent before detouring, and caches taxi map queries.
- Auto share never pushes quests that are grey for a visible party member who lacks them and could take them (open world and dungeons), and halves the open-world share distance from 400 to 200 yards.
- In a party, "Quests here" now merges into the shared party section sorted nearest-first.
- Centered the text vertically inside the "Max price" gold and silver inputs on the Auction House Upgrades tab.

## 1.0.0.199

- An item in your bags that starts a new quest now shows that quest in the tracker, greyed out, with the item to click. An alert tells you to use it.

## 1.0.0.198

- The route now hands in finished quests nearby before anything else. Turn-ins far away (for example in another zone) do not pull you off your current quests.

## 1.0.0.197

- Auto share in the open world only offers quests you can do nearby. Dungeon quests are offered there only next to the dungeon.

## 1.0.0.196

- Auto share in dungeons works as it did before 1.0.0.195, for any party size.
- Auto share in the open world stays off with 4 or more players.

## 1.0.0.195

- Auto share is much less pushy. With 4 or more players it no longer hands out your quests by itself; in a dungeon only a quest you pick up inside is shared.
- Auto share in dungeons skips quests everyone already has and waits 8 seconds between two quests.
- Auto share in the open world waits 90 seconds between two quests, and leaves a player alone for 10 minutes after they pass one up.
- The Share button and Ctrl-right-click work as before.

## 1.0.0.194

- Upgrades window, Dungeons: boss drops that are upgrades for you are now listed with the boss's name (needs Forever Dungeon Journal).
- Upgrades window, Dungeons: dungeon quests are no longer hidden for being 4 or more levels above you.
- Upgrades window: every gear slot is shown; one without an upgrade shows what you wear and "No upgrade found".
- Upgrades window: removed the "items could not be read" message.

## 1.0.0.193

- Class spells: the Spells page now also shows on its own, pinned to the right of the spellbook. Switch it off under /qtp, Class spells.

## 1.0.0.192

- Upgrades: clicking an item while Auctionator is scanning no longer cuts the scan short; you are asked to wait for it.
- Upgrades: browsing the auction house no longer starts the first search over again and again.
- Upgrades window: the "Refresh prices" button is greyed out while the auction house is closed.
- Upgrades: the buy dialog waits out a scan and then looks the item up again.

## 1.0.0.191

- Upgrades window: a new "Refresh prices" button starts an Auctionator scan, and the window shows how far the scan is.
- Upgrades: asking for a scan with the auction house closed no longer leaves "Scanning the auction house..." stuck.
- Upgrades: a finished scan no longer starts the search over a few seconds later.

## 1.0.0.190

- Upgrades: clicking an item now opens its buy page in Auctionator (the cheapest of exactly that item), so only Buy is left to click. The dialog with its own auction lookup only appears without Auctionator.
- Upgrades: buying from the list no longer gives up with "The auction house did not answer" while the item is still loading. It waits for the server as Auctionator does and searches again when a search is dropped.
- Upgrades: browsing the auction house (other tabs, Auctionator searches) no longer makes the whole list be compared again; it only takes the new prices. The list also stays on screen while it is compared again.
- Upgrades: faster search. The list shows as soon as the first pass ends, and items above your level are remembered instead of being loaded again after every login.
- The level-up card no longer has other things drawn across it: EllesmereUI's own "Level Up" toast is now in "Who does what" (pick Quest Tracker Pro to switch it off), the game's banner is ended, and tracker notifications wait until the card closes.

## 1.0.0.189

- World map (M): the green quest areas of shared party quests are gone. Instead, the dots of quests you share with a party member turn green (and a bit larger), so you see at a glance what you can do together.

## 1.0.0.188

- World map (M): quests you share with your party get a green area (like the red quest areas), always shown; hovering names the party members on it.
- Smarter zone sharing: skips quests that are grey for a member, skips quests excluded by one they are on, and shares first the quest most members lack.
- Zone sharing no longer spams: at least 30 seconds between shares, and a member who ignores two in a row is left alone for 5 minutes.

## 1.0.0.187

- Fixed the "use item" alert error ("Cannot anchor protected frames to regions"): the clickable icon now anchors to the alert's frame.
- The arrow no longer thinks you are inside a cave while you stand on the hill above it: outdoors for 8 seconds over a cave's rooms ends "inside".
- Routes from your position pick the level you stand on when a place has several (outdoors the top one, in a cave the lowest).
- A pin you drop on the map (Ctrl-click) is followed by the arrow along real paths.

## 1.0.0.186

- Party quests: a member who already finished a quest you still have is no longer offered it (learned from seeing them on it
  and from the game's "already completed" answer to a share).
- Clicking the "use item" alert icon uses the item; the hearth and quest-jump alerts can be clicked to use the hearthstone / item.

## 1.0.0.185

- Without Questie enabled, quests that do not exist on WoW Forever (removed, duplicate, event and later-phase ones)
  are no longer offered to pick up.
- Without Questie, profession rank and specialization quests are no longer offered either.
- The level-up card no longer overlaps the game's own "Level Up" banner: the banner is hidden while the card is up.

## 1.0.0.184

- Smart quest sharing: a party member standing next to you who lacks a quest of this zone that you still work on gets it shared automatically. One at a time, once per quest, only quests their level, race and class allow, not in combat. Turn it off with "Share zone quests".

## 1.0.0.183

- Party in your zone: a new "Together with your party" tracker section with the quests you share, the ones only they have, and the ones you can share with them (click).
- The route goes to shared quests sooner, and also to objectives a party member still needs after you are done.
- A quest you finished but they did not shows what they still need, and you are not told to run off and hand it in.
- The arrow and its panel say with whom a step is done.
- `/qtp party` prints who counts as here and what is shared.
- A toast tells you when there is something new to do together. Turn it all off with "Party quests together".

## 1.0.0.182

- Gets QuestieDB the new way (`GetLibQuestieDB`, QuestieDB 1.1.12+), so it keeps working when QuestieDB drops its old global. Older QuestieDB still works.

## 1.0.0.181

- Calmer route in towns: taking or handing in quests no longer switches your target for a small gain. Something right on your way still comes first.

## 1.0.0.180

- Finished objectives are yours to style: hide them, pick their mark and its color, their text color, cross them out.
- The window's inner margin can be 0.
- The look editor no longer shows options that would change nothing.

## 1.0.0.179

- Redesigned look editor: the parts listed on the left, a larger sample in the middle, their settings on the right.
- Sliders, choices side by side and ready colors instead of small -/+ buttons and lists.
- The editor keeps its own dark style, so the look you edit shows only on the sample. Text size moved to Layout.

## 1.0.0.178

- New "Location" tab in the look editor (off by default): the tracker can write where to go (zone, coordinates, distance) at turn-ins or for every quest, on its own line or after the NPC's name, in your color.

## 1.0.0.177

- Your own looks can be deleted right from the "My looks" list: click the x, then "Delete?".

## 1.0.0.176

- Look editor: shapes for your own looks. Rounded, cut, scooped or notched corners for the window, title bar, section plates, quest cards and level badges; choose which corners, their size and the edge width. "Use this shape everywhere" does it in one click.
- Progress bars with rounded, cut or slanted ends, up to 14 px tall. Item buttons rounded, circle or hexagon.
- New objective marks and icons (ring, triangle, hexagon, plus, chevron, heart), an own mark size, and dashed, fading or double dividers.
- Shapes are picked by clicking small drawings, and travel with share codes. Popups and the arrow panel take the window's shape.

## 1.0.0.175

- Share codes of your own looks are much shorter: a whole look fits in one chat line. Codes from 1.0.0.174 still import.

## 1.0.0.174

- New look editor: click a part of the preview (title bar, sections, cards, quest, objectives, bars) and change it: colors, fonts and sizes for each part, textures, gradients, icons and markers.
- Make your own looks and share them as a code. A code can also carry your tracker size and section order.
- Choose what the tracker shows: quest level, quest count, "Quest in:", turn-in name and the abandon button.
- Optional effects: smooth bars, a flash on progress, pulsing ready quests and fading in combat.
- Looks: reworked Classic and Slate, Auto now follows the UI you use, the Obsidian look is gone.
- Fixed errors in combat from cooldowns the game hides.

## 1.0.0.173

- The Upgrades window no longer lists gear from raid quests (Molten Core, Blackwing Lair, Naxxramas and the rest), so nothing from a raid that is not in Forever shows up under Dungeons.

## 1.0.0.172

- Level-up screen tidied up: lighter section headings, calmer upgrade rows listed by the gain they show, and more space between the lines.
- The line at the bottom of the level-up screen shows how long it stays open.

## 1.0.0.171

- Auction upgrades also read prices from Auctioneer and TradeSkillMaster when Auctionator is not installed.
- Item values also come from Auctioneer.

## 1.0.0.170

- Level-up screen: much smaller, closes by itself, and the upgrades for the next level are prepared ahead of time. When they are not ready it says so and shows the arrow to open them later.
- Upgrades are refreshed when Auctionator gets new prices.
- The upgrade arrow and the "QTP Upgrades" auction house tab are now on by default (switched on once for existing users; you can turn them off again). The arrow has a new look.
- Missing Pawn, GearQuest or Auctionator: the auction tab, the upgrade window and the level-up screen say which addon is needed, with a button that gives its page address.

## 1.0.0.169

- Shorter list of optional addons shown for Quest Tracker Pro. Support for the other addons is unchanged.

## 1.0.0.168

- Teleport buttons on the arrow now show the spell's own icon (mages and druids saw a question mark).
- The clickable Hearthstone / teleport button is switched off during combat, so it cannot be left behind where the arrow no longer is.

## 1.0.0.167

- New Spells page behind the arrow in the title bar (also `/qtp spells`): every spell of your class, what you can learn now, what comes next and what it costs. The arrow is now shown even without the gear upgrades.
- Search, fold groups, right-click to hide a spell, Shift-click to link it in chat.
- Open your class trainer once and the prices are exact, with your reputation discount.
- At level up the new spells are listed in chat (can be switched off).
- New level-up screen (/qtp, Level-up screen; /qtp levelup previews it): your character's face in a round ring, the spells to train with their prices (or upcoming spells), the best gear upgrades now within reach (auction, quest and dungeon rewards) and the dungeons of your level you have not been to. With GnomeLevelUp installed you pick which one shows (Who does what).
- Next step panel & arrow: when the route suggests using your Hearthstone, Astral Recall, a teleport (e.g. Teleport: Moonglade) or an engineering transporter, the blue circle is replaced by its clickable icon; wrapped two-line step descriptions no longer collide with the separator line.

## 1.0.0.166

- Upgrade window: a clearer look - item cards, bigger icons, easier to read names, two tabs with icons.
- Dungeon rewards are now only on the Dungeons tab; the first tab shows the auction house and quests.

## 1.0.0.165

- Worn gear (20% durability or less): a repairer is added to the route, where it costs the least extra walking.
- Broken gear: the arrow leads to the nearest repairer first, as it leads a ghost to the body. Right-click skips it.

## 1.0.0.164

- Left click on a step in the route list opens the quest's window with its description; Shift-click makes it the next step.

## 1.0.0.163

- The order of the quests counts your flight paths, and the Hearthstone can be planned later in the route, not only for the first step.
- The arrow now flies you: where a flight path you know is clearly quicker, it leads to the flight master and says where to fly. Open the flight map once at any flight master so the addon knows your points.

## 1.0.0.162

- The route follows the roads in more places, Durotar among them.
- A half-see-through line joins the dots of the way again, on the minimap and the world map.

## 1.0.0.161

- The detailed route now knows the roads and keeps to them, even when the road is a little longer. Some areas (Durotar among them) are not covered yet.
- The route takes every quest in your log into account, not only the current zone's: a hand-in is no longer dropped from it.
- New command: /qtp route shows the planned route step by step and why other quests are not in it.

## 1.0.0.160

- **Two-step quests lead you**: when a quest needs an item first (Trial of the Lake, Trial of the Sea Lion and many more), the tracker, the map marks and the arrow go for the item first, then to where it is used.
- **The Lost Pages** (Shredder Operating Manual) and Salve via Skinning now show which mobs have the items.
- **Flight paths on the way**: the arrow takes you past a flight master you have not learned yet when it is on the way or close to where you are going.
- The arrow follows you sooner when you leave its way, and keeps to the roads better.
- The way on the maps is drawn as a trail of dots; a way that is only guessed is no longer drawn.
- Thunder Bluff: the way goes over the bridges.

## 1.0.0.159

- **QTP Upgrades: a "Show" filter**: list only the items marked "Best + value", "Best upgrade" or "Best value", across all slots.
- **Buying says what went wrong**: not enough money, no buyout auction, refused or blocked purchase and the like are written in the chat with the item's name; a greyed button says why when clicked.
- Fixed a case where buying could claim there is no auction while the item was still loading.
- Less work behind the scenes: items the server never answers for are no longer waited for again and again, switching the tab or window on and off no longer restarts the search, and the list is not redrawn when nothing on it changed.
- A new choice of scale no longer waits behind a search that was already queued.

## 1.0.0.158

- **Upgrades are ready when you open them**: the search starts quietly after login (and after your gear, quests or prices change), takes very little of each frame, pauses in combat and speeds up when you open it. The list appears only when it is complete.
- The upgrade window and the QTP Upgrades tab now share one search: same results, same scale, nothing worked out twice.
- **Real cost**: the tab shows what an item costs after selling (or disenchanting, with Enchanting) the gear it replaces.
- Upgrade window: fold slots and dungeons with a click, and choose the scale at the top.
- The upgrade button moved to the left end of the tracker's bar and looks like a button.
- **Detach the waypoint arrow** from the tracker with a button on its card; hover the floating arrow to attach it back.

## 1.0.0.157

- **QTP Upgrades tab, cleaned up**: one compact row of controls as wide as what they say, softer buttons, and "Score by" only when there is more than one scoring addon to choose from.
- A narrower slot list without the offer counters, and empty slots now show their slot's art instead of a blank square.
- The bottom line ("Showing 9 of 9 upgrades") is gone, so the lists have more room.
- The tab's window title is now "QTP Upgrades".

## 1.0.0.156

- **New: upgrade window** (off by default, /qtp) - an arrow on the tracker's title bar opens the best upgrade and best value per slot from the auction house, beside the rewards of quests and dungeon quests within your reach. Also `/qtp up` and a key binding.
- **Auction upgrades: a new two-pane tab** - slots on the left, offers and your equipped item on the right, with a "Max price" filter.
- **Buy straight from the list**: a click shows the cheapest live buyout and buys it; if the game gives no answer, you are told to check your mail instead of being offered the same purchase again. Ammo and quivers open in Auctionator.
- **No surprises when buying**: a price far above the listed one (or your limit), or a second copy of what you just bought, asks before it pays.
- Fixed: a shield is no longer compared with one-hand weapons; hunters now see thrown weapons; the search takes less of each frame out in the world and in combat.
- Faster search that leaves out what your class cannot use, and no more "nothing worn" beside a two-handed weapon.

## 1.0.0.155

- **Auction upgrades: a cleaner window** - clearer buttons, drop-downs and tick boxes, coloured "Best upgrade" / "Best value" labels, lighter slot headings and a scroll bar you can drag.
- When there is nothing to show, a button does the next step: refresh the prices or show everything your filters hide.
- The list is redone after you edit weights in Pawn or GearQuest, and "Refresh prices" is greyed out while a scan runs.

## 1.0.0.154

- **Auction upgrades: everything you wait for is in the middle of the list** - a large progress bar while Auctionator scans and while your upgrades are looked for, and when there is nothing to show, why and what to do (such as which filter to loosen).

## 1.0.0.153

- **Auction upgrades: fixed "Your worn gear could not be scored"** - a worn item without stats (such as a shirt or a use-only trinket) no longer stops the search; it simply scores nothing.
- **A bigger scan screen**: while Auctionator scans, a large progress bar with the percentage, also shown in the status line.

## 1.0.0.152

- **Auction upgrades are much lighter**: only weapons, armor and bags are looked at (ammo and quivers for hunters), a few per frame, and the list is kept until Auctionator scans again.
- **A scan screen** with its progress while Auctionator scans; nothing else of the list runs during the scan.
- **A clearer list**: column titles, slot headings that fold, bigger rows and a bar showing how big each upgrade is. Only items your character can use are listed.
- **New in the list**: bigger bags, and for hunters better ammo and quivers.

## 1.0.0.151

- **New, off by default: gear upgrades on the auction house** - a "QTP Upgrades" tab listing gear better than what you wear, by slot, with the best upgrade and the best value marked. Scored by Pawn or GearQuest, whichever you pick, with prices from Auctionator. Switch it on in the options ("Auction house upgrades"); it needs Auctionator and Pawn or GearQuest.
- Filters: items per slot, least upgrade, one-hand or two-hand, most gold, only what you can afford, best armor type, hide worse deals. Click an item to find it in Auctionator.
- **Restart the game after updating** (new files were added).

## 1.0.0.150

- **Prices without Who Won That**: auction prices, reward values and the Tier 0.5 cost are read straight from Auctionator, TradeSkillMaster, AuctionDB, Naowh, Forever Ledger or Booty Bay Broker, with vendor and disenchant values. With Who Won That installed its values are used.
- **Marks on the quest mobs you hunt**: a skull over the first rare or scarce mob a quest needs, a star over the second, then further marks. Scarce mobs you get an alert about are now marked too, not only rares.
- **Restart the game after updating** (a new file was added).

## 1.0.0.149

- **Hearthstone and teleports in your travel**: the arrow says to use your Hearthstone, Astral Recall, a mage or druid teleport or an engineering transporter when that is much quicker - only what your character has and can use now.
- **Knows where your Hearthstone is set**, without you having to use it first.
- **The tracker hint** covers teleports too: finished quests waiting where one of them lands.
- **Hand in them all**: hand-ins side by side follow each other, and the arrow says how many wait there.

## 1.0.0.148

- **New route maps**: the line now goes round fences, walls, trees and furniture, over bridges and through doorways, across both continents. They come as two extra addons in the same download (Maps - Eastern Kingdoms and Kalimdor).
- **Restart the game after updating** (a /reload does not find the new map addons).
- **/qtp maps** tells whether the maps are loaded and what made the last route; **/qtp maps off** shows the old line for comparison.
- Caves, very long distances and lifts still work as before.

## 1.0.0.147

- **Clearer route on the maps**: a continuous outlined line instead of dots and thin dashes, a ring at the goal, ship and lift legs in their own colour.
- **Arrow keeps to the way**: it no longer cuts corners, and a new way is found sooner after you leave it.
- **Routes go round walls, fences and rocks**: buildings and solid objects in the Eastern Kingdoms and Kalimdor are now part of the walking map, the big cities included (Ironforge and Undercity stay as before).
- **Bridges, piers and city streets have their height**: routes cross them instead of the water or the drop beneath.
- **Goal, distance and time** shown at the top of the world map.
- **Alt + click on the world map** sets a waypoint; Alt + right click removes it.
- PathLab added to "Who does what", so the route line is not drawn twice.
- **Tidy-up under the hood**: the tracker's render pass, the cross-module functions, waypoints and item sources, the loot reminder and the map layers moved into files named for what they do; unused texts and settings removed.

## 1.0.0.146

- **Tracker list nearest first again**: the quests in the tracker are sorted by distance, no longer by the route's steps. The route still guides the arrow and its steps panel.

## 1.0.0.145

- **Arrow leads you to your corpse**: when you are a ghost, the arrow points to your body (whichever zone you released in) and returns to the route once you are alive again.

## 1.0.0.144

- **No guide at level 60**: at the level cap the arrow no longer follows the levelling route or sends you to pick up quests; it only leads to the quest you picked in the game (quest log, map or objective tracker).

## 1.0.0.143

- **Quest marker never on ordinary mobs**: only on a real rare a quest needs, on escort NPCs (to take the escort and while you walk with them), and on the NPC the arrow leads you to.

## 1.0.0.142

- **Quest marker only where it helps**: the square or star now marks just the rare quest mob you get an alert about and the NPC the arrow leads you to (to take a quest or hand one in), not every quest mob and quest giver.

## 1.0.0.141

- **New: quest marker on nameplates.** A square or star like the game's raid markers next to every NPC that matters to your quests: mobs to kill or loot, quest givers with a quest for you, the NPC to hand a finished quest in to. Only you see it (addons may not set real raid markers). Square, Star or Off in the options (map page).
- **Route: several quests to hand in at one place come first** when they are not much farther than the next camp, so the XP and the follow-up quests come sooner.
- **The arrow's way no longer climbs walls**: steep cliffs a few yards high are walls now, roads count a little more, and Freewind Post is reached by its lift and bridge.

## 1.0.0.140

- Fixed a Lua error from the arrow every moment you moved ("attempt to compare a secret number value").
- **The arrow's way crosses water by bridges and goes round hills**: swimming counts as slow, water a road leads to from both banks is a bridge, and climbing or steep slopes cost extra, so a way round a hill wins when it is not much longer.
- **New: flight master reminder.** Near a flight master of your side whose flight path you do not know yet, a note says so, so you do not walk past it. Opening the flight map remembers every flight path you know. Off in the options (Tracker page).

## 1.0.0.139

- **The arrow keeps to roads.** The way it leads (and the dotted trail) follows the roads the game's terrain shows instead of cutting across fields, and it adapts as you walk: when a shorter way opens up from where you are, it takes it. Nothing is worked out while you are on a flight path.
- **Caves**: the arrow leads to the cave's entrance first and knows when you are inside.
- **Thunder Bluff**: the way up goes by the nearest lift, and the rises are reached over their bridges.
- **Follow-up quests in the route**: a quest you get when you hand one in is planned with the other quests at the same camp ("then take ...").
- A quest that can be done in several zones goes to the camp that fits your route best.
- When nothing is left to do, the arrow leads to the quests still to hand in, however far.
- Quests the quest database does not know (new WoW Forever quests) are led to by the game's own quest mark.
- Arrow panel: right-click a step to skip it or abandon its quest.
- The dotted trail also shows on OpenMap's world map.
- Standing among a quest's mobs anywhere in its area counts as being there.
- The addon's files are now in folders (Core, Tracker, Quests, Levelling, EasyTank, Data). Restart the game after updating, `/reload` is not enough.

## 1.0.0.138

- **New: the arrow pinned to the tracker.** The arrow sits in a panel at the tracker's side, in its theme. Open it for the next steps of the route; click a step to go there first. Off in the options: a free arrow as before.
- **New: dotted trail on the minimap and the world map**, the way the arrow leads: on the minimap the walk ahead, on the world map the walk to the step and on through the next steps.
- **New: a mark over the NPC you are looking for.** When the arrow leads to a quest giver or to the one to hand in to, a bouncing "!" or "?" shows over their nameplate (with friendly nameplates on), and the arrow says who to talk to.
- **Route steps on the maps restyled**: numbered medals in the theme's colour, the next step bigger and glowing.
- **Smarter route**: a quest done in several camps goes to the one that fits best (near you, near your other quests and the turn-in), and stays with it instead of jumping between camps. A quest you can take whose objectives are in the camp of a routed quest is suggested first, before that camp, so both are done at once.
- **Time to level is now realistic**: worked out from your whole session together with your last levels, walking included, minus the XP your finished quests are about to give. No more wild swings after a few turn-ins.
- Profession quests stay out of the route and the arrow.
- A part you bought to make a quest item is no longer asked for again once you made it.
- When what is left of a quest has no place on the map, the tracker says where from the quest's own text. Traditions of the Bluff now leads to Hunter Rise to use the incense.
- Dwarven Digging explains the forge step.
- Waypoint arrow options moved to the Tracker page; turning the arrow off now hides it at once.
- The XP bar in the tracker's footer is gone (text only).
- A quest item button of a quest that moved during combat no longer shows by another quest.
- `/qtp perf` shows more detail (drawing, cards, memory).

## 1.0.0.137

- **New: a route through the quests here.** The tracker orders your quests as the shortest walk through their places, objectives first and each turn-in after its objectives, instead of nearest first. Distances are real walks round mountains and cliffs, through tunnels and the Deeprun Tram, worked out from the game's terrain, not straight lines. The order is the tracker's order: no step numbers before the titles.
- **New: waypoint arrow.** An arrow on screen that leads along those real paths, to the dock first when a ship, zeppelin or portal is quicker. It is green when you head the right way, gold to the side and red behind, with distance and time under it. With no waypoint set it follows the route step by step: quests to take on the way, objectives, turn-ins. The quest of the current step also becomes the game's chosen quest, and picking another quest in the game sends the arrow there. Drag to move, right-click to skip a step, `/qtp way x y` for a waypoint of your own. Settings: Map and minimap > Waypoint arrow. With TomTom installed, "Who does what" asks which arrow to use.
- **New: "On the way".** Quests you can take whose giver is close to your route, so you do not have to come back for them.
- **New: route steps on the map.** The next steps are marked on the world map and the minimap. Click one for a waypoint.
- **New: "Where next".** When the zone runs out of quests, the zones with the most quests to take for your level, by real travel time (`/qtp where`).
- **New: Hearthstone hint.** Says when your finished quests are turned in near your inn and the Hearthstone is ready.
- **New: levelling strip at the bottom of the tracker.** XP an hour, time to the next level, and an XP bar showing your XP, what your finished quests give (green), what every quest in your log is worth (faint) and your rested XP. "Hand in: 94%" or "Hand in: level 27 (12%)" says where turning in the finished quests puts you. Hover for details per level and per session (`/qtp xp`).
- New ship and zeppelin routes known: Dalaran and Zephras Isle, Mulgore and Zephras Isle, and the Stormwind portal to Dalaran.
- `/qtp perf` also measures the arrow, the route and path finding.

## 1.0.0.136

- **New: herbs and ore on the minimap and the world map**, for the gathering professions you have (Herbalism: herbs, Mining: veins). A mark is the herb's or ore's icon in a ring coloured by how hard it is for your skill (red: not yet, orange, yellow, green, grey). Its tooltip shows the skill it needs and yours. Ctrl-click: waypoint. Settings: Map and minimap > Herbs and ore (minimap, world map, only what I can gather now, sources).
- **Nodes from three sources, each shown once**: the ones you gather (remembered for all your characters), GatherMate2's, and the ones Mastercraft remembered. With GatherMate2_Data installed, the whole world's herbs and veins for Forever show right away, without importing them in GatherMate2.
- **The game's Find Herbs / Find Minerals is never covered**: while it is on, the minimap marks become empty rings around the game's yellow dots, and the game's own tooltip works. Alt-click a mark to turn the tracking on.
- **GatherMate2 and Mastercraft in "Who does what"**: both draw nodes too, so you pick which addon draws them. Picking Quest Tracker Pro turns off their icons and keeps reading their nodes. Picking them again gives their settings back as they were. The Integrations page has a new "Herbs & ore" section.

## 1.0.0.135

- **"Who does what" window: one section per addon**: Monra Bag System, Quest Tracker Pro, Who Won That and EllesmereUI each get their own section with their questions and answers, open questions first. A section with several rows has a "<addon> for all" button that gives that addon every one of its jobs. The old "All: ours" / "All: theirs" buttons are gone.
- **The window opens by itself at login for every new conflict**: also for one that went away and came back (for example a module turned off and on again). Before, a question shown once never opened the window again. The first login with this version opens it once if any question is still unanswered.
- **Conflicts are found during play too**: the window looks again when an addon loads, after combat and every 10 seconds out of combat, so a conflict that starts mid-session (a setting turned on in another addon's options) opens it right away.
- **Fixed: picked addons and EllesmereUI modules were not really turned off**: the game's AddOns list names a character by its GUID, and the old call with the character's name did nothing. Picks saved that way are applied once at the next login, and the window offers the UI reload.
- **Fixed: the EllesmereUI quest tracker stayed on after picking Quest Tracker Pro**: the pick is now kept, and while the module still runs it is turned off again at login. The window's texts no longer talk about "our addons": the subtitle says "When two addons do the same job, pick which one does it." and the automatic section is "Settled automatically".

## 1.0.0.134

- **"Who does what" window reworked** (shared by Monra Bag System, Quest Tracker Pro and Who Won That): each feature is one line, even when two of the addons report the same hand-over, so nothing is listed twice. Every question has a two-sided switch naming both addons; with several questions open, "All: ours" and "All: theirs" answer them at once. An answer stays where you clicked it instead of jumping to another section. Automatic hand-overs are short lines: who does it, and instead of whom. The window fits its content and the screen, and longer lists get a scroll bar.
- **Whole addons and EllesmereUI modules are turned off properly**: when an EllesmereUI module and an addon made for the same job are both on (EllesmereUI Nameplates and Plater, Damage Meters and Details!, Unit or Raid Frames and Cell / Grid2 / VuhDo, Action Bars and Bartender4 / Dominos, Chat, Minimap, Quest Tracker and Kaliel's Tracker, Bags and Bagnon / Baganator, Group Finder), the window asks which one you want. The one you do not pick is turned off for this character, the way EllesmereUI's own module switch does it, and the window offers the UI reload. "Ask again" before the reload turns it back on.
- **EllesmereUI's quest tracker is detected again**: its module counts whenever it is loaded, also in its Blizzard and Classic styles and before its settings are ready. Picking Quest Tracker Pro turns the EllesmereUI Quest Tracker module off for this character instead of changing a setting inside it; a setting changed that way by an older version gets its old value back.

## 1.0.0.133

- **Even lighter in play**: the tracker is not redrawn for bag updates that changed nothing, or for moving between sub-zones of the same zone.
- Nearby NPC checks only look at nameplates that are actually shown; distance checks and text matching are cheaper.
- Quest tooltips on mobs read the quest log only after it changed.
- New `/qtp perf`: measures what the addon spends time on in game (run it again to print the results).
- Internal clean-up that keeps the addon's largest files well within Lua's limits, so future updates cannot break loading.

## 1.0.0.132

- **Lighter in play**: the tracker is no longer redrawn when the game reports a quest log change that changed nothing (it does so very often: party members' logs, loot, zone changes).
- Less work in group fights: the loot reminder skips health updates of players, party, raid and pets.
- The rare mob alert rebuilds its list only when your quest log changes, not every few seconds.
- Quest icons on nameplates, the minimap quest givers and the sleeping bag check do less work.

## 1.0.0.131

- **Two looks, both redone**: Auto and Minimal. Midnight and Dark are gone; a character that used them now gets Minimal.
- **Minimal**: a calm list on a see-through dark panel, the zone and quest count centred, centred section labels, stars beside objectives, slim rounded bars and a thin line under each quest.
- **Your class colour** is the accent in both looks (dark class colours are lightened so they stay readable).
- **Auto** follows your UI addon's font and background but keeps Minimal's layout; with no UI addon it is Minimal.
- The setup guide asks which look you want right after the welcome, with a live preview of each.
- No more empty progress bars under "0/N" objectives: the bar appears once there is progress.
- More room around "USE NOW" and the abandon button; objective text lines up with the quest title.

## 1.0.0.130

- **Plague Records (In Demand) is now covered**: the fourth weekly variant shows where each item drops (Scholomance and Stratholme), even though its quest text names no dungeon.
- Boss names the quest spells differently from the Dungeon Journal (Emperor Thaurissan, Saidan Dathrohan = Balnazzar) still get the right dungeon and waypoint.

## 1.0.0.129

- **Weekly (In Demand) items now always show where they drop**: an item whose name the quest text spells differently (e.g. Nefarion's Remit) used to get no dungeon. Items are now matched by name, near spelling, then list order.
- Dungeons with wings name the right one: Drakkisath is shown in Upper Blackrock Spire, Wyrmthalak in Lower.
- Tidier weekly card: the dungeon sits in its own dim column on the right, with more room between items.

## 1.0.0.128

- **Grey quests use WoW Forever's own range**: quests are greyed out, and zone quests counted as green, with the same level range the game uses for its own colours, instead of a fixed 8 levels.
- The Cozy Sleeping Bag hint now knows your max level from the game's own rule.
- Fixed a possible Lua error at a vendor when the game did not return an item's price.

## 1.0.0.127

- **Turn in first, cleaner**: the advice now sits on a card like a finished quest - the NPC's face and name, each quest on its own line with a check, and the reasons in one quiet line instead of a row of blue bullets.
- **Plater**: Quest Tracker Pro's "!" on nameplates of mobs you still need stays unless Plater really shows its own quest marker (its quest option on, with the quest colour or quest indicator).
- The error catcher behind `/qtp errors` is lighter: errors of other addons are skipped at once, so a spammy addon no longer costs frame time.

## 1.0.0.126

- **Where to farm an item many mobs drop**: "What to look for" in the quest details now lists the three mobs with the best WoW Forever drop chance even when dozens of mobs drop the item (for example Blackrock Bracer for "Final Preparations"). Before, such items showed nothing there.
- The "Drops:" hint under an objective lists the mobs with the best drop chance first, instead of alphabetically.
- **Which dungeon, and which wing**: mobs inside a dungeon (not only bosses) get a dungeon button, such as "Upper Blackrock Spire - show on map". Click it for a waypoint to the entrance, right-click to open the dungeon in Forever Dungeon Journal. The objective hint also says "in Upper Blackrock Spire" when the best droppers are all there.

## 1.0.0.125

- **Drop chances are back, from WoW Forever**: the Forever drop table is now filled in (about 1,450 quest items and 10,000 mobs, counted on Wowhead's WoW Forever database). Since 1.0.0.121 the tracker, the quest details and mob tooltips showed no drop chances at all; now they show Forever's real numbers (for example Gnoll Paw from Riverpaw Gnolls: 30%, where the old Classic data said 80%). A chance is shown only when at least 50 kills are behind it.

## 1.0.0.124

- **One "Who does what" window for all of Monratis' addons**: Quest Tracker Pro, Monra Bag System and Who Won That now share one window with one look. It lists, per addon, what waits for your answer (another addon does the same thing), your choices (each one can be changed or asked again), and what our addons settled automatically between themselves. Open it with `/qtp conflicts`, the "Who does what..." buttons in the options, the setup guide or the Integrations page; `/qtp conflicts list` still prints the list in chat.
- At login there is one chat line and at most one question for all three addons together, instead of a window and a line from each. A question is asked once per character; your earlier choices are kept as they were.
- The Integrations page now shows a short summary (how many are waiting, chosen or automatic) with a button to the window.
- A choice that needs a UI reload (for example Questie's tracker) shows a "Reload UI" button in the window instead of reloading at once.

## 1.0.0.123

- **One bank record, not two**: with Monra Bag System keeping its bank snapshot, Quest Tracker Pro no longer saves its own copy of your bank. It still reads the open bank live for its reminders and uses Monra Bag System's snapshot after you leave.
- **Nothing done twice by two addons**: `/qtp conflicts` now also lists in chat which features are done by one addon only right now, who does each, and whether that was automatic or your choice (or says that nothing is in conflict). The same list is on the Integrations settings page, under "Handled conflicts".
- **Monra Bag System**: while its own auto sell or auto repair is on, Quest Tracker Pro's copy stays off and is back on by itself when it is off again. You are told once per character in chat.
- **More addons in the "who does what" window**: auto sell junk and auto repair of EllesmereUI, Mastercraft, ElvUI and Leatrix Plus, quest automation of Leatrix Plus and AutoTurnIn, and Kaliel's Tracker. You pick who does each one; until you do, nothing is turned off. For Leatrix Plus, switch it off in its own options when you pick Quest Tracker Pro (you are reminded).
- For addon authors and conflict checkers: `QuestTrackerProAPI.GetHandledConflicts()` and `conflictProtocol = 1`, and the `X-Conflict-Handling` / `X-Handles-Conflicts-With` lines in the .toc.

## 1.0.0.122

- **Quieter quest loot reminder in the open world**: ordinary mobs no longer trigger it at all. Only a boss (elite, rare elite or world boss) does, and only once you have been out of combat and away from looting for a few seconds, so it no longer pops up before you had a chance to loot. It disappears when a new fight starts, the same item is shown at most once every 3 minutes, and after a long fight it is skipped instead of showing up late. Dungeons and raids are unchanged.

## 1.0.0.121

- **Works with Monra Bag System**: while its own auto sell and auto repair are on, Quest Tracker Pro leaves those to it instead of doing them twice (the options say so). Our own junk sale never sells an item pinned in Monra Bag System, and bank reminders can use its bank snapshot before your first bank visit. Listed on the Integrations page.
- **More with Monra Bag System**: its bags can open Quest Tracker Pro's quest item clean-up and dim the quest items the clean-up would offer to delete. A new look option, accent color "Monra Bag System", follows its accent live (offered when it is installed).
- **Bags almost full warning**: entering a dungeon or raid with fewer than 6 free slots in your bags (backpack and bags 1-4, not profession bags) shows a reminder, once per entry. It has its own option and the limit can be changed. Uses Monra Bag System's count when it is installed.
- **Drop chances from WoW Forever**: quest item drop chances now come from Wowhead's WoW Forever data (kills and drops counted on Forever). The old Classic numbers (often a flat 80-100% from private-server data) are gone; a chance is shown only when there are enough kills behind it.
- **Lighter with Monra Bag System and Who Won That**: when Monra Bag System asks which bag items the clean-up would delete, items that are not quest items are answered at once, and the bags and quest log are read once per refresh, not once per item. Quest log change notices for the two addons now come only when the log really changed (a quest, its completion or an objective's progress), not on every quest log event, so their bag windows and Loot Book are not redrawn for nothing.
- **Items to use before meeting an NPC**: a ghost only an item shows (Anthion Harmon, Bodley: Extra-Dimensional Ghost Revealer), a disguise to talk to a dragon (Emberstrife: Amulet of Draconic Subversion), Videre Elixir, Flare Gun... The item now stays on the quest in the tracker and, when you come near the NPC, you get "Use X, then talk to Y!" with the big item button. No reminder while the item's effect is already on you.
- **Quest details above the world map**: the quest details window (and its chain panel) now stays on top of the world map and what map addons draw on it, such as a cursor coordinates box.
- **Less text on the boss loot reminder**: the mouse help (click: show the boss, right-click: dismiss, drag: move) moved into a tooltip shown on hover.

## 1.0.0.120

- **Race filter safety net**: if the quest database does not provide its race table, the character's race is worked out directly, so quests of the other faction are not let through.
- **Quest givers of the other faction**: a quest that is only handed out by NPCs friendly to the other faction is no longer offered, even when the database has no race mask for it.

## 1.0.0.119

- **Tier 0.5 steps done under old IDs count as done**: the chain panel no longer shows the first steps as not done when you finished them as the older version of the quest.
- Reminder: 1.0.0.118 fixed Horde characters being offered the Alliance variant of a chain (An Earnest Proposition from Deliana in Ironforge) and the other way round.

## 1.0.0.118

- **Chains follow your faction**: quest chains (the chain panel, "why do it", tracker) no longer show the other faction's variant of a step. The Tier 0.5 steps (An Earnest Proposition ... Saving the Best for Last, the summons, the report) are matched to your faction and class, and a step's prerequisites skip quests that are not for you.

## 1.0.0.117

- **Quest chain panel**: the quest chain moved out of the quest details into its own panel on the right (shown for every quest that is part of a chain), and the details column is wider. It shows a progress bar and "X / Y steps done", the zone each step is done in, the step to do next, and marks quests that hand out one random follow-up as "one of N (random)". Click a step to open it.
- **"Why do it" is a tag**: the upgrade / breadcrumb info is now a tag beside "In your quest log"; hover it for the details (training, GearQuest). Lines that only repeated the chain panel are gone.
- **Clickable objectives**: an objective in the quest details has an arrow and highlights on hover; click it to set a waypoint to where it is done (or to the quest giver before you take it).
- Removed the Dungeon Journal "note" lines (kept its objective and warning) and the "equipment from the quest database" hint.

## 1.0.0.116

- The boss in the "Unlooted quest drop" reminder is now clickable: click the toast (or the boss link in the chat line) to see where it is - the Dungeon Map opens on the boss's floor, or in the open world a waypoint is set to its spawn.
- Items that go to a loot roll no longer trigger the unlooted-drop reminder or the "forgot to pick up" party chat line: whoever wins the roll has the item.

## 1.0.0.115

- Fixed "script ran too long" when logging in: quest data is now read a few milliseconds per frame before the tracker is first drawn, and the default Blizzard tracker is hidden right away meanwhile.

## 1.0.0.114

- Fixed the weekly, sleep, keep-used and Motes reminders never showing (they read a toast frame that was out of scope).
- Fixed the tracker staying empty after a /reload when the game cut the first draw short ("script ran too long"): later refreshes crashed on a half-built line pool.

## 1.0.0.113

- The Lua error reporter can no longer raise errors itself, so a failure while reporting never hides the original error.

## 1.0.0.112

- Fixed the Lua error window (`/qtp errors`) failing to open after a script timeout, which hid the real error.

## 1.0.0.111

- **Tier 0.5 cost tag**: the quest details window shows how much gold the Tier 0.5 chain still takes, next to "In your quest log". Hover it for the breakdown per gear upgrade of your class: quest fees, vendor items (Fel Elemental Rod, Hallowed Brazier) and materials with their Auction House price (Auctionator). Items already in your bags or bank are not counted.

## 1.0.0.110

- **Gray quests tab in `/qtp clean`**: added a second tab listing incomplete gray quests in your quest log, showing how many levels below you they are, objective progress, and how many quest items in your bags they use. Click **Abandon next** (or right-click a quest) to open the game's abandon confirmation, with automatic refresh after abandoning.
- **Clean-up quality of life**: tab buttons show item/quest counts and auto-switch to **Gray quests** when you have no leftover items to clean, plus an **All / None** toggle button for quick selection.

## 1.0.0.109

- **Quest item clean-up (`/qtp clean`)**: each item now shows its related quest(s), zone, where it came from (NPC drop, object, container, vendor, or quest reward), and its vendor sell value (with full details in the tooltip). Items with vendor value are shown unticked so you can sell them instead of destroying them.
- **Attunement & key item protection**: dungeon/raid keys, attunement items (such as Drakefire Amulet, Medallion of Karabor, Vials of Eternity, Blackened Urn, and Molten Core/BWL/Naxxramas/TBC/WotLK keys), items needed by follow-up quests in a chain, equippable items, and usable/reward key items are protected from deletion; quest rewards, unbound items, and generic key-named drops are never auto-ticked.
- **`/qtp` shortcuts**: updated UI hints, setup guide, and locales to use `/qtp clean`, `/qtp toggle`, and `/qtp why` (`/mqt` still works as an alias).

## 1.0.0.108

- **Dungeon Map is now off by default**, and this update switches it off once on every character. Turn it back on in Options > Dungeon Map (or the setup guide) - it then stays on.

## 1.0.0.107

- **Real vendor prices only**: no more estimated prices. A quest item shows the price you saw at a vendor, or its WoW Forever price (Hallowed Brazier 133g 33s 33c, Fel Elemental Rod 40g, Enchanted Leather 20s); otherwise just where to buy it.
- **Magister's Mantle**: the quest data had no source for the Tier 0 mage shoulders (needed for Anthion's Parting Words); the tracker now shows they drop from Ras Frostwhisper in Scholomance.

## 1.0.0.106

- **Vendor prices**: quest items you have to buy now show their price - in the tracker's "Buy ..." line and in the quest window's "What to look for", which now also lists the vendor that sells the item. The price is the one you saw at a vendor; before that, an estimate ("about ...").

## 1.0.0.105

- **Important quests** now sit right under the Weekly section.
- **Hide weekly when done till reset** (Options > Tracker, on by default): once the weekly quest is turned in, the Weekly section disappears and comes back by itself after the weekly reset.

## 1.0.0.104

- **Important quests section**: Tier 0.5 gear, attunement (Onyxia, Molten Core, Blackwing Lair, Naxxramas, Upper Blackrock Spire key) and Cozy Sleeping Bag quests are now pinned in their own section at the top of the tracker, shown only while you have one.
- **New options**: "Hide important quests" and "Hide weekly quests" in Options > Tracker.

## 1.0.0.103

- **Auction House hints**: quest items you still need that can be traded now show "Buy ... at the Auction House" under the quest (with Auctionator: its last price), unless a vendor line already says where to buy them.

## 1.0.0.102

- **Three Kings of Flame**: the tracker now asks for the Ash of Asharell (dropped by Executor Asharell in a cave in the Burning Steppes, near 74, 66) instead of the old Cinder of Cynders, with its drop hint, map marks and quest text.
- **Anthion's Parting Words (Alliance warlock)**: the quest was missing from the quest data; the tracker now knows it needs the Dreadmist Sandals, Leggings and Mantle and is turned in to Deliana in Ironforge.

## 1.0.0.101

- **Magical Awareness after death**: dying removes the buff, so the tracker now treats it as off after a death and reminds you again (the use tab in dungeons and the notification) until the Elemental Attractor / Arcane Censer is used again.

## 1.0.0.100

- **Loot reminders for guaranteed quest drops**: unlooted 95%+ quest drops (such as boss heads) in dungeons and raids now show a pulsing gold reminder card, tracker highlight, Dungeon Map boss pin glow, and a light beam on the corpse when Soft Interact is enabled; open-world guaranteed drops show a brief reminder.
- **Party drop reminders**: in 5-player dungeons, if a party member with Questie or Quest Tracker Pro still has not looted a guaranteed boss drop 30 seconds after the kill, a single party-chat reminder is sent (toggle in Options > Group).
- **Quest item "use now" alerts**: no longer fire outside the quest's zone or instance (such as in Orgrimmar for a quest elsewhere), or when targeting players, pets, quest givers, friendly/service NPCs, or quests with object/location spots.

## 1.0.0.99

- **Turn-ins on the map**: a finished quest now shows a yellow `?` where it is turned in, on the world map and the minimap. Before, with quest objectives left to Quest Tracker Pro (instead of Questie), finished quests had no map mark at all.

## 1.0.0.98

- **Weekly section after turn-in**: once this week's weekly quest is done, the header reads `Weekly` with `Done this week - again in ...` and the section folds by itself (a click opens it again); it opens again after the weekly reset.
- **Fixed a Lua error** in the new-version check (`VersionCheck.lua:60: bad argument #1 to 'format'`) when another player had a newer version of the addon.

## 1.0.0.97

- **Weekly reset countdown**: the `Weekly · In Demand` header now shows the time left until the weekly reset in the top-right corner (days, hours under 24h, minutes under 1h) both while the quest is active/available and after turn-in, with a tooltip showing the exact reset time.
- **Quest details for weekly quests**: completed weekly quests now show when the next weekly quest becomes available instead of saying it cannot be taken again, and active weekly quests show the reset countdown.
- **Fixed duplicate Shade of Eranikus (`Level 9999`)**: quest details and item sources no longer list duplicate spawnless `9999` NPC entries alongside the real boss, and unknown/placeholder levels now display as `??` without formatting errors.

## 1.0.0.96

- Party members are shown with their full WoW Forever name (first name and surname) in quest tooltips and in the party list of a quest, and keep their class color.

## 1.0.0.95

- The "who does what" window (shared features with Questie and other addons) has "All: QuestPro" and "All: Questie" buttons: every feature to one side in one click, still changeable one by one.
- Quest links in chat and their tooltip are now a choice too: with Quest Tracker Pro picked, Questie's chat link filter is switched off (and given back when you pick Questie).

## 1.0.0.94

- Fixed "attempted to register a duplicate link handler" errors with Questie loaded.
- Clicking a quest link now follows your "Quest Tracker Pro or Questie" choice: our quest window, or Questie's tooltip, left untouched. Changing the choice takes effect without a /reload.

## 1.0.0.93

- Removed the "Your level is right now" toast that popped up when a quest stopped being too hard for your level.

## 1.0.0.92

- **Sleeping Bag reminder**: below level 60 with a Cozy Sleeping Bag in your bags, a tab slides out of the tracker when Well Rested is under 3 stacks or has less than an hour left (and the bag is off cooldown); click it to sleep. While you sleep, the tab counts down to 3 stacks or to the 2-hour refresh.

## 1.0.0.91

- **Setup guide themes**: the Look step now shows three live previews to pick from: Auto (the default, matches your UI), Minimal and High Contrast. More themes are in /qtp > Appearance.
- **Turn-in toast**: the NPC's round portrait no longer sits on a coloured square.

## 1.0.0.90

- **Theme progress bars**: objective bars now follow the theme: glossy in Slate, Midnight, Frost, Crimson and Forest, the game's status bar in Parchment, Horde and Alliance, outlined in Glass, thicker in High Contrast, and the client's own stat bar in Blizzard.
- **Blizzard theme** uses the game's own quest tracker art: the header band behind the zone and section names, objective nubs and check marks, "[26] Quest" titles in their level colour that turn white under the mouse.
- **Quest cards**: a strip in the quest's level colour at the left instead of the box under the level, a soft light at the top, a little more room between and inside cards. Minimal's cards are lighter and borderless; Horde and Alliance cards have bronze and gold borders.

## 1.0.0.89

- **Quest cards**: every quest in the tracker now sits on a card of its own, so it is clear where one quest ends and the next begins. Progress bars under objectives are thinner and closer to their text.
- **Blizzard theme** looks like the game's own quest tracker: no window behind it, gold Friz Quadrata titles, grey "-" objectives, each quest on a soft dark shade. Pop-ups keep the tooltip frame.
- **New themes**: High Contrast (solid black, white text, readable over snow and desert), Horde (red and bronze) and Alliance (blue and gold).

## 1.0.0.88

- **Weekly card**: the In Demand weekly at the top of the tracker is now a card of its own (gold strip and border): the variant's name with a gold progress bar of the items you have, each item with its dungeon (click for the entrance on the map), the turn-in once complete, or where to take it / when it is available again.
- **No distances**: the tracker, turn-in advice, notifications and the "use now" alert no longer show yards.

## 1.0.0.87

- **Elemental Attractor tab**: the reminder to use your Elemental Attractor (or Arcane Censer) in a dungeon now slides out of the side of the quest tracker (the side with more room), with the item's button to use it, instead of the big item button. It disappears once Magical Awareness is up.
- Magical Awareness in dungeons: the game hides auras there, so the reminder showed with the buff up. The addon now keeps the buff's end time itself (read outside, or from when you use the item); when it cannot know, it reminds you to use the item.
- The tab shows the item's cooldown (sweep on the icon, time left, greyed icon) and a gold glow when it is ready to use.
- Entering a dungeon with less than an hour of Magical Awareness left, the tab shows the time left so you can refresh it before the run.

## 1.0.0.86

- **Weekly section** at the top of the tracker (level 60) for the weekly **In Demand** quest from Pix Xizzix in Booty Bay (both factions; every variant, e.g. Titan Relics, Blackrock Legal Records, Ancient Elven Curiosities).
- In your log it is pinned at the top, and under each item still needed you see the boss and dungeon it drops in (e.g. "Shade of Eranikus - Sunken Temple"), read from the quest itself. Click the line for a waypoint to the dungeon's entrance.
- Not taken yet: a reminder with a waypoint to Pix. Turned in: the time left to the weekly reset, then a notification when it can be taken again. The section can be moved or hidden in Tracker sections.

- **Elemental Attractor reminder**: in a dungeon with an Elemental Attractor (Horde) or Arcane Censer (Alliance) in your bags and Magical Awareness off, the big item button offers it (click or key binding to use it) and a notification tells you once. With the buff up nothing shows.
- **Motes of Unstable Magic**: at 10 motes a notification tells you to turn them in to Nuara Tremorhoof in Mulgore (repeatable, 500 Earthen Ring reputation).

- **Face portraits**: NPCs and bosses in the quest details, notifications, alerts and tracker lines now show a flat round face portrait (like the Dungeon Journal) instead of a small 3D model.
- **Boss dungeon on the map**: every boss in the quest details has a "<dungeon> - show on map" button that opens the world map at the dungeon's entrance and sets a waypoint.

## 1.0.0.85

- **Map dots keep their size**: quest objective and party member dots on the world map no longer grow large when you zoom in (Blizzard map and OpenMap); they stay the same size on screen at every zoom.

## 1.0.0.84

- **Fixed an empty tracker**: a Lua error introduced in 1.0.0.83 stopped the tracker from refreshing, so it showed only its header bar and would not expand (quest objective pins on the map were affected too).
- **Lua error window**: errors from Quest Tracker Pro are now caught and shown in a small window with copyable text (`/qtp errors`), even when the game hides Lua errors.
- The tracker now always opens after a refresh, even if something goes wrong while building the list.
- The tracker header is back to a simple rotating fold arrow; fixed the tracker sometimes getting stuck half folded.
- When there are no quests for the current zone, the tracker says so instead of showing an empty bar.

## 1.0.0.83

- **Bank reminders**: only your character bank is scanned (Warband/Account bank tabs are ignored), and reminders say how many to take out, with your progress (e.g. 3/8).
- Bank reminders for several quests are merged into one alert that lists the quests.
- The turn-in reminder now reads "Take from bank to turn in: <item>".

## 1.0.0.82

- Updated the release build pipeline to current GitHub Actions versions; no changes to the addon itself.

## 1.0.0.81

- **Pure-Lua data table decoding**: replaced dynamic `loadstring` decoding for QuestieDB zone and drop tables with a direct Lua table parser.

## 1.0.0.80

- **Smooth expand & collapse**: folding or opening the tracker and individual quest sections now animates smoothly with rotating arrows and subtle hover highlights. Shift-click any section header to collapse or expand all sections at once.
- **Better performance while folded**: skips background distance sorting and non-folded quest scans when the tracker is collapsed, and keeps animations lightweight without per-frame button relayouts.

## 1.0.0.79

- **Tracker stays open after `/reload`**: WoW's layout cache can no longer snap the tracker frame back to a 22px header-only bar on `/reload`, loading screens, or UI scale changes.
- **Apply & Reload in Shared Features**: reliably saves your choices and triggers a UI reload (supports `C_UI.Reload` as well as `ReloadUI`).

## 1.0.0.78

- **No more Blizzard UI blocked action popups**: removed automatic raid target marking from the spotted-mob alert (which triggered `ADDON_ACTION_BLOCKED` in combat/restricted situations) and deferred Blizzard tracker muting/alpha changes until combat ends.
- **Nameplate & tooltip safety**: guarded nameplate quest icons, Plater hooks, tooltips, and combat unit checks against forbidden frames and secret unit values.
- **Bug fixes**: fixed item drop-rate/area helper scoping in quest source lookups, Blizzard tracker unmute after combat, QuestGivers reputation cache scoping, empty pin entry guard on the party map, guild whisper delay check in Dungeon Map sharing, SavedVariables/minimap drag guards, and dialog theme notification error safety.

## 1.0.0.77

- **Quests you already have are marked**: the quest details window shows "In your quest log" for a quest you have taken but not finished yet.

## 1.0.0.76

- **Already done quests are clearly marked**: the quest details window shows "Already done" and a green note at the top for a quest you have already turned in, instead of "not taken yet". The "To giver" button is off for it, since it cannot be taken again.

## 1.0.0.75

- **Quest loot reminder**: when a mob that drops an item your quest still needs dies and its corpse still holds loot a few seconds later, an alert tells you to loot it - a boss's head in a dungeon, for example. Option: Map page, "Quest loot reminder".
- **Tracker position** is kept after /reload: the game's own layout cache no longer puts the tracker back folded or in the wrong place.

## 1.0.0.74

- **Quest icons on nameplates**: a gold bag over a mob that drops an item a quest in your log still needs (yours or a party member's), so you know to loot it - a boss's head in a dungeon, for example. Works with any nameplates (Blizzard, Plater, ElvUI...) and in dungeons too. Without Plater's quest highlight a ! also marks mobs to kill. Option: Map page, "Quest icons on nameplates"; with Questie you pick who shows them in the open world.

## 1.0.0.73

- **Dungeon Map follows your floor**: the map switches to the floor the game puts you on as you go, also while the player arrow is shown (a floor you picked by hand stays until you really change floor).
- **Real floor changes, learned**: when the game moves you to another floor, the map remembers where you were and puts that route's stairs marker there, so it shows the real way up or down even where no data exists (Uldaman, Blackrock Depths, Maraudon, Dire Maul). Your own edited routes are left alone.
- **Route fixes**: stairs moved to the real floor changes in Blackfathom Deeps, Shadowfang Keep, Gnomeregan and Deadmines; every new floor now has an entry marker, so the route line starts where you arrive. Blackfathom Deeps: Lorgus Jett in his side passage, Baron Aquanis and Old Serra'kis at their real spots. Scholomance rebuilt with the bosses on their right floors.
- **Tracker** can no longer be resized so small that no quest is readable.
- `/mqt why` lists, for each quest in your log, why the tracker shows or hides it here.

## 1.0.0.72

- **Dungeon Map spots are shared**: quest NPC spots learned in dungeons are exchanged with other Quest Tracker Pro users, so the maps fill up together. A new spot goes to your group and guild right away; entering a dungeon in a group, everyone shares their spots of it; at login guild members swap the spots the other one is missing. Shared spots never move one you saw yourself. Turn it off or on with `/dm share`.
- **Player arrow** stays put while you stand still: the position is frozen the moment you stop (nothing is recalculated until you move again), and the game is asked directly whether you are moving, so the arrow no longer wanders off on its own.

## 1.0.0.71

- **Dungeon Map shows your quests**: route bosses and quest bosses a quest still needs (kill, loot, turn in) get a quest mark, and their tooltip lists the quests with your progress. Shift-click a quest mark for the quest's details.
- **Quest NPCs inside dungeons**: the quest database does not know where they stand inside an instance, so the Dungeon Map learns it - walk up to a quest NPC (target or mouse over it, within about 10 yards) while the map knows your position, and it is marked there from then on, while a quest of yours or your party needs it. `/dm edit` > Export includes the learned spots.
- **Player arrow** no longer drifts while you stand still: after stopping, only readings taken where you stand are used, and the position settles after one round even when a pin does not answer.

## 1.0.0.70

- **Quest mob spotted** alert: click it to open the details of the quest the mob is needed for. It stays while the mouse is on it.
- The alert sits a bit higher on the screen by default (a position you moved it to is kept).

## 1.0.0.69

- **Quest mob spotted** in a raid without lead or assist: the alert says the skull could not be placed.

## 1.0.0.68

- **Quest mob spotted** alert: the quests are shown in their colour like quest links (each one once), and the chat line has clickable quest links.
- The spotted mob's quests **light up softly** in the tracker for a few seconds.
- The spotted mob gets a **skull** raid marker over its head (unless it is marked already).

## 1.0.0.67

- **"Apply & Reload"** in the window that splits features between Quest Tracker Pro and Questie: the button now saves your picks and reloads the UI right away, so the change takes effect at once.

## 1.0.0.66

- **The map remembers where you clicked**: the NPC or place you clicked stays marked with a gold beacon and its name every time you open the world map (Blizzard's or OpenMap's), until you get there. The map zooms in on it once, the first time it opens after the click; the beacon pulses for a few seconds each time the map opens.

## 1.0.0.65

- **Where does my quest item drop?** The "drops from" line under an item objective is now interactive: hover it to see every mob or boss that drops the item, where it lives and its drop chance; click it for a waypoint to the nearest one (a dungeon boss: the dungeon entrance).
- **Boss drops outside the dungeon too**: an item a dungeon boss has to drop is named with its dungeon in the tracker even before you go in.
- **Who Won That**: Ctrl-click the line to open that boss in the Who Won That Loot Book. The Loot Book now marks the bosses that drop items your quests need, lists them on the boss page (click: the quest here, Alt-click: waypoint) and groups the dungeon's quests into "in your log", "you can take" and the rest.
- **No overlapping windows**: the quest details window opens beside the Who Won That Loot Book instead of on top of it.

## 1.0.0.64

- **No more heaps of map dots**: quest objective and party dots that would overlap on the world map are joined into one dot (its tooltip lists every quest there), so a zone shows separate dots instead of piles of colours.
- **Find the place at once**: clicking an NPC or place (e.g. the turn-in NPC in the quest details) zooms the world map in on it and shows a pulsing gold beacon with its name for a few seconds.

## 1.0.0.63

- **Lighter map zoom**: keeping the map dots' size while zooming no longer redraws the whole map layer on every frame of the zoom.

## 1.0.0.62

- **Map dots keep their size**: quest, party and quest giver marks on the world map no longer grow huge after zooming out; they stay the same size at any zoom.

## 1.0.0.61

- **Cleaner map dots**: quest objective and party dots on the world map and minimap are more see-through, with smooth edges and a thin outline.
- **Clearer quest areas**: the red areas of a right-clicked quest are more see-through, with a clear edge, so the map under them stays readable.
- **Faster world map**: quest areas and map marks are worked out once and kept, instead of being drawn again each time the map opens or the quest log updates.
- **Combos removed**: the Combos section, its notes when targeting a mob and the combo lines in quest tooltips are gone; quests are simply sorted by distance.

## 1.0.0.60

- **More realistic EasyTank routes in the new Forever dungeons**: the route now follows roads, corridors and cave passages instead of cutting through walls, and in Ruins of Lordaeron, Shaper's Terrace, Krol'dok Stronghold, the Drowned City and Dalaran the bosses are taken in one sweep without crossing the map back and forth. Optional quest bosses branch off from the nearest boss.
- **Classic dungeon routes fixed where they cut through walls**: Blackrock Depths (both levels, now one sweep per level), Ragefire Chasm and Dire Maul West and East.
- **Map marks always show when you open the map**: quest objectives, quest givers, party marks and quest areas are drawn the moment the map opens (and again once it has settled), instead of sometimes not at all.

## 1.0.0.59

- **EasyTank has its own maps of the new Forever dungeons**: the drawn maps by Santiago Reyes (Atlas de Azeroth: Forever, https://sreyesmaps.com, used with his permission) now come with the addon, so the dungeon map, the route and your position work without OpenMap or ForeverDungeonJournal.

## 1.0.0.58

- **Quest tooltips of mobs rebuilt**: for a quest in your log the game's own quest block (the quest, each group member, their progress) is replaced by ours: your progress with the drop chance, and your party's progress below it with names in class colours. Quests you do not have keep the game's block. Your own progress is always shown, also when another tooltip lists only the quest or only your party.

## 1.0.0.57

- **Drop chances and party progress in every quest tooltip**: when the game or Questie already lists the quest in a mob's tooltip, the drop chance is added to its objective line and your party's progress (names in class colours) below it. Before, nothing was added then.
- **Share button** in the top right corner of the quest window: shares the quest with your party (in a group, out of combat, for a quest in your log).
- **Clicks on quest objective dots** (yours and your party's, map and minimap): Ctrl-click sets a waypoint, Shift-click opens the quest window; a plain click does nothing.

## 1.0.0.56

- **Party names in class colours** in the tooltip of a quest mob, item or object (their progress next to them), and for members from another realm in the tooltip of your quest objective dots.

## 1.0.0.55

- **Quest objectives on the minimap and the world map**: the spawn points of the mobs you still have to kill, the objects to use and whatever drops the items you still need, as small, see-through dots in the quest's colour. On the minimap the ones around you show, so walking into a quest's area shows where its mobs are. Finished objectives and complete quests disappear. Hover: the quests and your progress; click: a waypoint. With Questie, the shared-features choice decides who draws them (Questie's "Objectives" icons). Options: Map and minimap > "Quest objectives on the map" and "On the minimap too".
- **Party quest marks are discreet too**: your party's objectives (from members with Questie or Quest Tracker Pro) are now small see-through dots in the member's class colour instead of big icons. On a quest you have too there is no extra dot: hovering your own dot names the members on it and their progress.
- **Who else has the quest**: under a quest in the tracker, the party members on it too, by name in class colours (a tick once they finished it). Hover the quest for their progress - now for every quest, not only dungeon ones.

## 1.0.0.54

- **Clicking a quest link in chat opens the Quest Tracker Pro quest window**: the same window as clicking a quest in the tracker (level, zone, objectives, rewards, chain, Go / Link buttons), with less to show for quests you have not taken. Clicking the same link again closes it; Shift-click still puts the link into chat. With Questie, the shared-features choice decides whose window opens. Option: Party and chat > "Quest window for clicked links".

## 1.0.0.53

- **New party chat announcement style**: the quest comes first and there is no raid star any more: "[QTP] [Kobold Camp Cleanup] Kobold Vermin slain: 8/8". Announcements from older versions show without the star too.

## 1.0.0.52

- **Auto accept and auto turn-in are now on by default** (as auto repair and junk selling already were), unless you turned them off. With Questie, NDui or EllesmereUI automating quests too, the shared-features choice still decides who does it. Hold Shift to handle an NPC yourself.

## 1.0.0.51

- **Dungeon Map arrow**: steadier and more accurate while walking. The locator accounts for your movement between readings, trusts fresh readings more, skips odd jumps and carries your position forward between fixes; the arrow glides instead of stepping and turns smoothly.
- **Party chat announcements**: every finished objective is said once, the last one too, as "<objective> for [Quest]!". Our prefix shows as the addon's logo in chat. Now on by default (unless you turned it off; with Questie announcing, the shared-features choice still decides).

## 1.0.0.50

- **M opens the normal world map again**, also inside dungeons and in combat. In a dungeon with a known route it also opens the Dungeon Map window next to it if it was closed (`/dm` still toggles it).

## 1.0.0.49

- **Dungeon Map performance**: the position locator stops cycling map pins while you stand still and cycles slower in combat; the map redraws only when a party-quest branch, wing or floor really changes; fewer texture reloads and button repaints.
- **Quests inside dungeons**: only quests you can do in the current dungeon are shown; open-world and other dungeons' quests are hidden until you leave (timed quests stay visible).
- **Showcase mode**: `/qtp test` toggles a tracker showcase with sample quests (for screenshots); `/mqt test` still shows only the sample notifications.

## 1.0.0.48

- **Compact tracker layout**: tightened left, right, top and bottom padding, header height, objective indent and line gaps to cut dead space.
- **Clearer font hierarchy**: quest objectives now use a noticeably smaller font size (2 pt below quest titles) for better readability.
- **Item tooltips**: fixed a race where quickly hovering an item could show the same quest twice on its tooltip.

## 1.0.0.47

- **NDui**: its "Auto Quest" switch is now part of the shared-features choice (who accepts and turns in quests: NDui or Quest Tracker Pro).
- **M opens the Dungeon Map**: inside a dungeon with a known route the map key toggles the Dungeon Map GPS instead of the world map (Shift+M or combat opens the normal map).

## 1.0.0.46

- **Setup guide**: new "Dungeon Map" step (switches, where the floor maps come from, a hint to install OpenMap), OpenMap and Dungeon Maps Navigation added to the Addons step, `/dm` and `/qtp setup` on the last page.
- **Shared features with other addons**: besides Questie, EllesmereUI Quest Tracker is detected too (its tracker and its auto accept / turn in). Pick per character who does each one; the other side is switched off and given back when you change your mind.
- **No stacked windows**: the "who does what" window waits until the setup guide is closed, and until combat ends. If Questie is loaded but its settings cannot be read, you get a chat note instead of silent doubles.
- **Dungeon Map commands**: `/dm` and `/dungeonmap` (replacing `/et` and `/easytank`).

## 1.0.0.45

- **Renamed EasyTank to Dungeon Map**: new name in Options, the GPS window, the route editor and chat messages (the `/et` command and your settings stay the same).

## 1.0.0.44

- **EasyTank on by default**: the dungeon GPS is switched on for everyone (once); the minimap-hiding option was removed.
- **Player locator**: new in-instance position finder (`/et pos` shows its status) drives the player arrow on the GPS - experimental.
- **Dungeon routes**: reworked route lines and bend points for several instances.
- **Quest counter**: the tracker header shows your quest log count (e.g. 12/40), turning orange near the limit and red when full.

## 1.0.0.43

- **Smoother dragging**: moving, resizing or scrolling the tracker no longer re-reads bags and cooldowns for every item button each frame.
- **Less garbage**: the nearby-NPC scans (item alerts, rare spotter) reuse their tables.
- **Dungeon GPS**: quest log bursts redraw the GPS and OpenMap overlay once instead of on every event.
- The chain tag on quests is shorter ("3/11").

## 1.0.0.42

- **Key chain tooltip**: hovering a quest of the Onyxia attunement or the Tier 0.5 set shows which one and the step, e.g. "Onyxia Attunement  3/11" (steps from the Dungeon Journal).
- **Shorter level hint**: a quest that is too hard for now shows just the level it opens at (e.g. "24") instead of "at level 24".

## 1.0.0.41

- **Key chains are marked, not grouped**: quests of the Onyxia attunement and the Tier 0.5 set chain get a small icon next to their name in the tracker (the Dungeon Journal tells which quests belong to them; without it, by quest name). Long quest chains are no longer put in sections of their own.
- **Finished quests fold their objectives**: a quest ready to turn in shows one line, "All objectives done", instead of the objectives, the story text and the journal's objective note; click it to open them.

## 1.0.0.40

- **Place names in objectives are clickable**: a place named in an objective (such as "Splintertree Post") turns blue in the quest details; click it for a waypoint.
- **Waypoints use the game's own quest marker** when it has one, and open the world map on the right zone (also with TomTom).
- **Friendly NPCs are no longer shown as mobs to kill**: a quest item a friendly NPC hands over says "talk to them" instead of "kill it" / "dropped by", with no drop rate.
- **Item trades**: Warsong Saw Blades now say to bring a Deadly Blunderbuss to Pixel.

## 1.0.0.39

- **Escort quest alert** shows the face of the NPC to look for instead of an exclamation mark.
- **No more "buy" hints for items you do not buy**: items that come out of a bundle or are handed out by a quest (such as the Warsong reports) are no longer offered at a vendor.
- **No more "quest mob spotted" alerts for friendly NPCs** that a quest lists as an objective (a quest giver is not a mob to kill).

## 1.0.0.38

- **"What to look for" widened**: besides mobs, the quest details now cover objects to find, items dropped by objects, and "go to" areas (trigger and extra objectives), each with clickable places for a waypoint. Finished objectives fold into one line (click to show).
- **Long quest chains grouped**: chains of 8 steps or more (attunements, gear chains) get a tracker section named after their last quest, with all their steps together. Option "Group dungeon quests and long quest chains".
- **Rare drop hints** in the tracker: items only a rare mob drops say who drops them, even outside dungeons.
- **Waypoint fallback**: with no TomTom and no game pin available, the map opens at the zone and the chat line gives the coordinates.

## 1.0.0.37

- **"What to look for" in Quest Details**: for quests that name a mob (or an item only a few mobs drop), the details window now shows a card with the mob's 3D model, level, rank (Rare / Elite / Boss), which quest item it drops with the drop chance, and a warning for rare mobs or mobs with very few spawn points.
- **Clickable spawn coordinates**: every place the mob spawns is a button; click it to put a waypoint (TomTom or the game's map pin) there and run from one spot to the next.
- **Rare quest mob alerts**: when a rare (or hard-to-find) mob you need for a quest in your log shows up in your target, under the mouse or on a nameplate, an alert, a chat line and a sound tell you. Option "Rare quest mob alerts" (on by default).

## 1.0.0.36

- **Full theme styling for Quest Details**: cards, section borders, Dungeon Journal callouts, reward rows, scroll track, scroll-edge fade gradients, and action/close buttons now derive directly from your active theme palette and honor translucent themes (*Glass*, *Minimal*).
- **Themed dialog windows**: Options (`/qtp`), Quest Item Clean-up (`/mqt clean`), Section Picker, Conflicts, Setup Wizard, and EasyTank Export now theme cleanly to match every built-in and UI theme (reverting cleanly to native Blizzard chrome when *Blizzard* is selected).

## 1.0.0.35

- **Quest details readability**: widened the details window, added dedicated detail fonts with higher-contrast text and line spacing, moved Rewards ahead of Quest Chain and Description, and grouped live objectives, turn-in/starter NPC info, XP/money rewards, and lore description into structured cards.
- **Toast, alert & theme polish**: inset toast and alert stripes inside tooltip borders, added visible hairline borders on dark UI themes (ElvUI/NDui), themed the Quest Section Picker window and Integrations button, enlarged the theme preview box, and added hover highlight/tooltip to the custom accent swatch.
- **Clean-up & EasyTank UI**: increased row height with framed item icons and clean-up reason tooltips in `/mqt clean`, and replaced unstyled Blizzard controls across EasyTank's editor toolbar, OpenMap button, and GPS window with theme-aware controls that highlight active modes, wings, and lock state.
- **Chat prefix**: shortened chat and party progress announcements to `QTP:`.

## 1.0.0.34

- **Abandon quest**: fixed the confirmation dialog showing an empty quest name (`Abandon " "?`) by syncing both quest log selection APIs and falling back to the quest title; the tracker and details abandon tooltips now also show the quest name.
- **Quest details window**: restyled to match your active theme across all built-in and UI-addon themes — themed action buttons and close button, a sleek scrollbar with scroll-edge fades, dynamic header with status pill, Dungeon Journal callout boxes, reward item cards, and improved spacing and readability.

## 1.0.0.33

- EasyTank: the "Hide minimap when GPS is active" option is back.
- EasyTank: no more constant redraws when you mouse over or target a defeated boss.

## 1.0.0.32

- Fixed Blizzard's "action blocked" warning: EasyTank no longer registers the combat log event (the game blocks it for addons) and no longer hides the minimap. Boss kills are still detected from encounter events and your target.

## 1.0.0.31

- Fixed a Blizzard UI blocked-action error (`ADDON_ACTION_BLOCKED`) caused by EasyTank's minimap suppression, World Map polling frame, and muting Blizzard's quest item button during combat.

## 1.0.0.30

- **EasyTank** (off by default, Options > EasyTank, `/et`): dungeon tank routes with numbered boss order, floor transitions and a compact GPS window inside dungeons; route overlay on OpenMap's dungeon view.
- **Quest givers on the map and in tooltips** now follow Questie's rules: quests far above your level are shown as long as the game lets you take them, and the extra chain-order guess is gone. The "Quests far above my level" option was removed.
- **Themes**: new Midnight, Parchment, Frost, Crimson, Forest and Glass themes, with window and title bar opacity sliders and full opacity on mouse-over.
- Tracker, progress, quest link and setup guide fixes and polish.

## 1.0.0.29

- **Escort quest alerts**: at the start of an escort quest you can take, an alert says whether its NPC is here (take it now - escorts run per layer and reset) or not in sight (someone may be on it: wait or change layer). Escort quests are also tagged in the quest giver tooltips. Options > Map.
- **Quest item clean-up** (`/mqt clean`) reworked: each click on Delete destroys the next ticked item (highlighted), one per click - the game only deletes items on your own click, so the old confirmation popup did nothing. Your ticks are kept between deletes.
- **Quest item clean-up** now also offers items of quests you can no longer take (an alternative quest done, a breadcrumb whose quest is done, or a level cap passed).

## 1.0.0.28

- **Drop chances**: objectives with no drop chance found are checked again after a while, so the chances show up once the drop data has loaded (no `/reload` needed).
- **Performance**: the tracker's scrollbar now checks the mouse less often once it has finished fading.

## 1.0.0.27

- **Who Won That & Plater**: fixed `QuestTrackerProAPI.GetItemQuestInfo` returning empty results when Questie is not loaded, cleared stale WWT reward values in quest details when disabled, and fixed Plater nameplate coloring/cleanup when quest indicators update.
- **Map & dungeon fixes**: registered the party quest map toggle properly in OpenMap's menu, fixed auto-sharing newly accepted quests inside dungeons on two-argument `QUEST_ACCEPTED` events, and cleared map focus overlays immediately when closing the world map.
- **Performance**: cached weapon/armor skill lookups, drop rate lookups, empty drop-rate results, and dungeon plans; budgeted the startup quest index across frames; and reduced per-frame work in minimap placement, quest item proximity checks, toasts, and scrollbar fading.

## 1.0.0.26

- **Party quests on the map** with Questie installed: you now pick who draws them, Quest Tracker Pro or Questie, as with the other shared features (the choice window, or Options > Party and chat).

## 1.0.0.25

- **Party quests on the map**: your party's quest objectives show on the world map and the minimap, the same way Questie draws them - dots in each member's class colour where they still have mobs to kill or items to get, with their progress in the tooltip. Click for a waypoint. Works both ways with party members who use Questie (party of up to 5, online members, quests they hid in Questie stay hidden; objectives you still need yourself are left out). With Questie installed, Questie draws them instead. Options > Party and chat.

## 1.0.0.24

- **Quest items at vendors**: items your quests still need glow in the vendor window, their tooltip says how many more and for which quest, and a "Buy for quests" button buys exactly what is missing. Optional: buy them automatically when you open the vendor (off by default).
- **Auto repair** and **sell junk** at vendors (both can be turned off in Options > Quest items).
- **Where to get quest items**: item objectives that no mob drops now show where to get them under the quest - the nearest vendor of your faction (in any zone) or the spot to pick them up (e.g. Blisterweed in Undercity). Click for a waypoint.
- **Quest chain tree** in the quest details window: every step from the first to the last, done steps ticked, branches indented; click a step to open it.
- Ctrl-right-click on a quest in the tracker now shares it with your party.
- Vendors of the other faction are no longer suggested.

## 1.0.0.23

- **Dungeon sections**: dungeons you are in the level range of get their own section in the tracker, named after the dungeon with its level range. It lists your quests for it (and the quests leading to it), plus the ones you have not picked up yet: a "!" for quests taken outside (click for a waypoint to the quest giver, or to the first step of its chain), a portal icon for quests picked up inside (click for a waypoint to the entrance).
- **Inside a dungeon**: "Quests here" is named after the dungeon and also lists the quests you can still pick up or loot there.
- **Party badge** on dungeon quests: how many of your party have the quest (e.g. 2/5); hover to see each member's progress.
- **Tracker sections** window (Options > Tracker > Tracker sections): show or hide each section, change their order, and turn dungeon grouping on or off.
- Zone name and section headers are now centred.
- **Dungeon auto-share**: picking up a quest inside shares only that quest, not your whole log again; a new party member who joins inside gets your dungeon quests once they arrive.
- The upgrade card now shows under the quest tooltip instead of beside it.

## 1.0.0.22

- **Quest givers on the map**: a grey (low-level) quest that starts a chain leading to a dungeon quest is still shown while that dungeon quest is not grey for you (e.g. Rear Guard Patrol leading to The Wrath of Rath'mael).
- **Party chat announcements** now only report milestones (an objective finished, or the quest complete) instead of every kill or item.
- No alerts, toasts or tracker refreshes while on a flight path; the tracker refreshes once you land.

## 1.0.0.21

- **Quest givers on the map**: dungeon quests are no longer hidden as "too hard" once you can take them (they are picked up early and done in a group), so givers of Forever's new dungeon quests such as Light's Justice show up again on the map, the minimap and in NPC tooltips.
- Redesigned **Setup guide** (`/qtp setup`): every step now shows a live preview of what it changes, with short switches next to it.
- Added addon list categories to the .toc.

## 1.0.0.20

- **Armor training check at level 40**: Mail for Hunter/Shaman and Plate for Warrior/Paladin at level 40+ now also check whether you have learned the Mail/Plate proficiency from your class trainer yet, showing `(train)` until trained.

## 1.0.0.19

- **Quest reward usability & training hints**: rewards are now checked against your class, current level, armor tier (Mail/Plate at 40), Dual Wield level, and learned weapon skills across all 9 classes.
- Unusable rewards (wrong armor/weapon type, required level too high, or weapon skill not yet unlocked at your level) are no longer suggested as upgrades.
- Upgrades for weapon types your class can learn right now (such as Swords on a level 15 Hunter, or Axes on a Rogue in Forever) show a `(train)` tag in amber and tell you which Weapon Master and city to visit — click the reward row in the quest details window to drop a waypoint straight to the trainer.

## 1.0.0.18

- **Quest givers on the map**: battleground quests (Warsong Gulch, Arathi Basin, Alterac Valley) are no longer marked as dungeon quests: no skull, and their tooltip line says "Battleground" instead.
- New **Integrations** page in **Options > AddOns > Quest Tracker Pro**: QuestieDB and every optional addon Quest Tracker Pro works with, what each one adds, whether it is active now, and a link to its project page.

## 1.0.0.17

- **Quest givers on the map**: inactive holiday/event quests are now hidden, and quests 4+ levels above you are hidden by default (with a new setting in **Options > AddOns > Quest Tracker Pro > Map** to show them).
- **Look editor & Setup guide**: fixed the look editor opening behind the AddOns panel, showed the detected UI name on the Auto theme option, grayed out unavailable themes and synced theme accents live in Setup, and exposed `QuestTrackerProAPI.IsBossNPC` cleanly for Who Won That even before boss checks run in-dungeon.

## 1.0.0.16

- New **settings panel** in the game's **Options > AddOns**: a main page (general, look, tools) and one page per topic; each option has its full description in its tooltip. `/qtp` opens it; the look editor keeps its own window.
- **Quest givers on the map**: repeatable quests (blue "!") and profession quests (orange "!") can be shown or hidden, dungeon quests get a skull and quests started by a dropped item a sword; NPC tooltips list the quests they have for you; quests later in a chain are no longer shown too early, and Legacy Reward quests are hidden.
- Redesigned **quest notifications**: cleaner cards that size to their text, they no longer cover the item alert, and cards held back by it now wait instead of expiring unseen. `/qtp test` shows every kind of notification.
- Fixed quest givers on the minimap being drawn in the wrong direction without Questie or TomTom.
- Fixed the tracker erroring inside dungeons with ForeverDungeonJournal.
- Performance: quest givers are no longer recalculated on every reputation gain or weapon skill-up in combat, the work is spread more evenly over frames, the OpenMap world map pans more smoothly, Plater nameplates are refreshed only when quest progress really changes (and not at all with the Plater option off), and the "Defaults" button in the settings panel applies everything in one go.

## 1.0.0.15

- Added **quest givers on the map**: a "!" over NPCs and objects with a quest you can take now, on the world map and the minimap (low-level quests optional; can be disabled in settings).
- Added a **setup guide** for new players that walks through the main options step by step (open it again any time with `/qtp setup`).
- Added an **update notice**: when another player in your guild or group has a newer version of Quest Tracker Pro, a chat message at login tells you to update.

## 1.0.0.14

- Fixed the "Use item on ..." notification firing on any nearby target (e.g. a random mob in another zone) for quest items with a use button: it now fires only on the quest's own mobs.

## 1.0.0.13

- Added **drop chances** of quest items (QuestieDB data: Wowhead, private-server data and manual corrections): on mob tooltips, next to each mob in the objective hints, and next to item objectives in the tracker (can be disabled in settings).
- Improved quest item notifications: they stay longer, show a rising "+N" for each pick-up, an animated progress bar and an accent bar; the item that finishes a quest now shows only the "ready to turn in" notification.
- Added **themes**: auto-detects EllesmereUI, ElvUI, Tukui, NDui and GW2 UI, plus Blizzard, Minimal and Slate looks with accent color, background opacity, border, font and outline options.
- Added **Who Won That** integration: wishlist bosses, end-of-run reminders, quest reward values and quest progress during loot rolls.
- Quest link tooltips show failed quests and the time left on timed quests.
- The tracker can be resized by dragging.

## 1.0.0.12

- Added **Quest Tracker Pro** settings panel to the game's **Options > AddOns** menu (synced with the `/qtp` settings window).
- Added automatic sharing of dungeon quests when entering a dungeon in a party (or picking up a quest inside), sharing only quests for that dungeon (can be disabled in settings).
- Improved dungeon quest detection, `ForeverDungeonJournal` wing filtering, custom dungeon support, and dungeon combo/item drop matching.
- Added **Plater** nameplate support: highlights quest mobs with progress info and quest indicator both in the open world and inside dungeons (can be disabled in settings).

## 1.0.0.11

- Renamed addon to **Quest Tracker Pro** (`QuestTrackerPro`, `/qtp`, `QuestTrackerProDB`).
- Added a minimap button using the new **Quest Tracker Pro** logo (left-click: settings, right-click: toggle tracker).
- Updated addon logo to **Quest Tracker Pro**.

## 1.0.0.10

- Standalone quest tracker (`/mqt` to toggle the tracker).

## 1.0.0.9

- Quest settings page fits the window again: it scrolls, and long option labels wrap.
- World map quest areas: NPCs that walk around show their whole route as a red line (hover it for the quest).
- Shorter button labels in the quest details window.

## 1.0.0.8

- Quest Tracker: an X at the right of each quest abandons it (the game asks first).
- Right-click a quest in the tracker: the world map opens where its next step is and shows its areas as red circles; hover one to see the quest and objective. Works with Blizzard's map and with OpenMap (can be turned off in the settings).
- The world map no longer opens silently in combat: you are told it opens after combat.

## 1.0.0.7

- Fixed: the addon's party progress file failed to load in game.
- With Questie installed, you pick per character who does each shared feature (quest tracker, quest tooltips, announcing progress, auto accept, auto turn in); the other side is turned off, so nothing shows twice. Asked after login; changed later with "Shared with Questie: who does what..." in the Quest settings.
- Announce quest progress now works with Questie installed when Questie does not announce.
- Abandon a quest from the tracker: Ctrl-right-click it, or the "Abandon" button in its details window.

## 1.0.0.6

- QuestieDB is now installed together with the addon by the CurseForge app.
- Party quest progress: works with party members who use Questie (or this addon). You see their progress under each objective in the tracker, they see yours.
- Tooltips of mobs, items and objects your quests need show the objective with your and your party's progress.
- Quest links in chat show the quest level; a click shows the quest's details. Shift-click a quest in the tracker to link it (Questie users get a link too).
- Auto turn in and auto accept quests (both off by default, never in dungeons, hold Shift to skip). Grey, escort and repeatable quests are left to you, and so are rewards you have to choose.
- Announce quest progress in party chat (off by default).
- Quest Tracker: a scroll bar when your quests do not fit; quests you track in the quest log show at the bottom wherever you are; the "available here" list is gone.

## 1.0.0.5

- Quest Tracker: the NPC you turn a quest in to shows with their face (in "Turn in first" and in the quest done notification).
- Notifications without a picture of their own are smaller and no longer show a question mark.
- Blizzard's yellow quest progress text is hidden while these notifications show it (can be turned off in the settings).

## 1.0.0.4

- Quest Tracker: your level counts. Quests too hard yet are no longer pushed on you: one whose giver is on your way shows as "take now, do at N", too-hard quests in the log move to the bottom, and a note tells you when your level is right for them.
- Turn in first: follow-ups too hard yet are listed as ones to take along for later.

## 1.0.0.3

- Quest Tracker: new "Turn in first" section - tells you when handing in finished quests is faster than questing on (on your way, nothing left here, a level-up, follow-up quests of a chain, several quests at one stop), with the quests it opens next. Click for a waypoint; can be turned off in the settings.

## 1.0.0.2

- First build published on CurseForge (1.0.0.1 was released on GitHub only).

## 1.0.0.1

- First CurseForge release.
- Quest tracker (`/mqt`): quests of the current zone or dungeon, quests still to pick up, objective hints, quest item button with a key binding, upgrade tags, dungeon reminders and quest item clean-up.
