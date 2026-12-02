# Quest Scout

Quest Scout tells you what a quest is before you take it. In the quest giver's list every quest shows its level and a short tag: whether it stands alone or is a step in a chain (for example "chain 2/5"), whether it is an optional breadcrumb quest that only sends you to another quest, whether it is or leads to a dungeon or raid quest, whether the chain ends in a rare or epic reward, and whether it gives a bag, quiver or ammo pouch (for example "10 slot bag", or "12 slot quiver at the end" when the chain's last quest gives it).

Hover a quest in the list, open it, or open one of your own quests in the quest log, to see the details: level and required level, the chain's steps with the ones you have done, the one you are on and the ones you are still too low for, which dungeon it leads to, other quests it unlocks, and the items you get at the end of the chain. When a quest has several reward choices, a gold coin marks the one that sells for the most, both in the quest window and in your quest log.

Type /qsc bags to list every quest your character can get that rewards a bag, reagent bag, soul bag, quiver or ammo pouch, with the slot count, the quest's level and who gives it and where. For a bag at the end of a chain the list names the chain's first quest and its quest giver. Quests you have done are ticked, and quests you are too low for show the level you need. Hover a bag to see its tooltip.

Everything can be switched on or off under Options > AddOns > Quest Scout (or type /qsc).

Made for World of Warcraft: Forever.

## Data

Quest levels, chains, instances and rewards come from QuestieDB (Forever data, GPL-3.0). Quest Scout is therefore licensed GPL-3.0 as well, see LICENSE.md. To rebuild the data after a QuestieDB update:

```
python -I tools/gen_data.py <QuestieDB folder> Data.lua
```

QuestieDB has no slot counts, so these come from the Wowhead Forever item tooltips and are kept in tools/bag_slots.json. If a QuestieDB update adds a new bag reward, gen_data.py stops and names it; fetch its slot count with:

```
python -I tools/fetch_bag_slots.py <item ID>
```
