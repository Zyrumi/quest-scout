# Quest Scout

Quest Scout tells you what a quest is before you take it. In the quest giver's list every quest shows its level and a short tag: whether it stands alone or is a step in a chain (for example "chain 2/5"), whether it is an optional breadcrumb quest that only sends you to another quest, whether it is or leads to a dungeon or raid quest, and whether the chain ends in a rare or epic reward.

Hover a quest in the list, open it, or open one of your own quests in the quest log, to see the details: level and required level, the chain's steps with the ones you have done, the one you are on and the ones you are still too low for, which dungeon it leads to, other quests it unlocks, and the items you get at the end of the chain. When a quest has several reward choices, a gold coin marks the one that sells for the most, both in the quest window and in your quest log.

Everything can be switched on or off under Options > AddOns > Quest Scout (or type /qsc).

Made for World of Warcraft: Forever.

## Data

Quest levels, chains, instances and rewards come from QuestieDB (Forever data, GPL-3.0). Quest Scout is therefore licensed GPL-3.0 as well, see LICENSE.md. To rebuild the data after a QuestieDB update:

```
python -I tools/gen_data.py <QuestieDB folder> Data.lua
```
