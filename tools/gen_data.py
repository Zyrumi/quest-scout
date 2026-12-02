# Builds Data.lua for Quest Scout from the QuestieDB Forever release.
# Reads QuestieDB's baked TOC store and support files as data only (never runs their code).
#
#   python -I tools/gen_data.py <QuestieDB folder> <output Data.lua>
#
# The reader lives in G:\Claude\_scratch\questiedb\tools\readdb.py (shared with OpenMap Townsfolk
# and Zyrumi's Libram generators).
import json, os, re, sys

sys.path.insert(0, r"G:\Claude\_scratch\questiedb\tools")
from readdb import load, dec, entity  # noqa: E402

SRC, OUT = sys.argv[1], sys.argv[2]
store = load(os.path.join(SRC, "QuestieDB_Forever.toc"))


def text(v):
    return v.decode("utf-8", "replace") if isinstance(v, bytes) else v


# Instances from support/Forever/Zones/dungeons.lua: area ID (and alternative area IDs) -> name.
# Battlegrounds, city halls, brawl pits and the tram are not dungeons for our purpose.
NOT_DUNGEONS = {"Alterac Valley", "Warsong Gulch", "Arathi Basin", "Deeprun Tram", "Hall of Legends",
                "Champions' Hall", "Darkmoon Faire Island", "Molten Front", "Brawl'gar Arena",
                "Bizmo's Brawlpub"}
RAIDS = {"Molten Core", "Onyxia's Lair", "Blackwing Lair", "Zul'Gurub", "Ruins of Ahn'Qiraj",
         "Temple of Ahn'Qiraj", "Naxxramas"}
src = open(os.path.join(SRC, "support", "Forever", "Zones", "dungeons.lua"), encoding="utf-8").read()
AREA = {}      # area ID -> instance key (the main area ID)
NAMES = {}     # instance key -> name
for m in re.finditer(r'^\s*\[(\d+)\] = \{"([^"]+)",(nil|\{[\d,]*\})', src, re.M):
    key, name = int(m.group(1)), m.group(2)
    if name in NOT_DUNGEONS:
        continue
    NAMES[key] = name
    AREA[key] = key
    if m.group(3) != "nil":
        for x in m.group(3)[1:-1].split(","):
            AREA[int(x)] = key

npc_cache, obj_cache = {}, {}


def spawn_instance(spawns):
    """The one instance all spawns are in, else None."""
    if not isinstance(spawns, dict) or not spawns:
        return None
    keys = {AREA.get(int(z)) for z in spawns}
    if len(keys) == 1:
        return keys.pop()
    return None


def npc_instance(i):
    if i not in npc_cache:
        e = entity(store, "Npc", i, [7]) or {}
        npc_cache[i] = spawn_instance(e.get(7))
    return npc_cache[i]


def obj_instance(i):
    if i not in obj_cache:
        e = entity(store, "Object", i, [4]) or {}
        obj_cache[i] = spawn_instance(e.get(4))
    return obj_cache[i]


def item_instance(i):
    e = entity(store, "Item", i, [2, 3]) or {}
    found = [npc_instance(n) for n in (e.get(2) or [])] + [obj_instance(o) for o in (e.get(3) or [])]
    if found and all(found) and len(set(found)) == 1:
        return found[0]
    return None


def quest_instance(q):
    z = q.get(17)
    if isinstance(z, int) and z > 0 and z in AREA:
        return AREA[z]
    obj = q.get(10)
    if not isinstance(obj, list):
        return None
    pick = lambda xs, f: [f(x[0]) for x in (xs or []) if isinstance(x, list) and x and isinstance(x[0], int)]
    hits = []
    if len(obj) > 0: hits += pick(obj[0], npc_instance)
    if len(obj) > 1: hits += pick(obj[1], obj_instance)
    if len(obj) > 2: hits += pick(obj[2], item_instance)
    if len(obj) > 4 and isinstance(obj[4], list):
        for kc in obj[4]:
            if isinstance(kc, list) and kc and isinstance(kc[0], list):
                hits += [npc_instance(n) for n in kc[0] if isinstance(n, int)]
    hits = [h for h in hits if h]
    if hits:
        return max(set(hits), key=hits.count)
    return None


qids = sorted(dec(store, "X-Quest-IDS", True))
iids = dec(store, "X-Item-IDS", True)

# Item rewards: item field 6 lists the quests that reward it.
REWARDS = {}
for i in iids:
    e = entity(store, "Item", i, [6])
    if e and e.get(6):
        for q in e[6]:
            REWARDS.setdefault(q, []).append((e.get(9) or 0, i))

def lua_str(s):
    return '"' + text(s).replace("\\", "\\\\").replace('"', '\\"') + '"'


# Bag-type rewards: containers (class 1: bags, soul bags, reagent and profession bags) and
# quivers / ammo pouches (class 11, subclass 2 and 3). Slot counts come from tools/bag_slots.json.
SLOTS = json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "bag_slots.json"), encoding="utf-8"))
# Bags Forever no longer hands out for sure (checked on Wowhead Forever). QuestieDB still lists them
# as plain rewards. Text is shown in game.
CHANCE = {
    3343: "One of four items in Captain Sander's Locker",  # quest 140 now rewards the locker (2026-12-02)
}
# Quests Wowhead Forever lists as rewarding a bag that QuestieDB's item data misses. They are copies of
# older quests (same name and giver); the game may use either ID, so the list treats them as one.
EXTRA_QUESTS = {
    22243: [65597, 65603, 65604],  # Small Soul Pouch: The Binding (2026-12-02)
}
BAGS, BAG_QUESTS, missing = {}, {}, []
for i in iids:
    e = entity(store, "Item", i, [6])
    if not (e and e.get(6)):
        continue
    if e.get(12) == 1 or (e.get(12) == 11 and (e.get(13) or 0) in (2, 3)):
        if str(i) not in SLOTS:
            missing.append(str(i))
            continue
        BAGS[i] = SLOTS[str(i)]
        for q in list(e[6]) + EXTRA_QUESTS.get(i, []):
            BAG_QUESTS.setdefault(q, []).append(i)
if missing:
    sys.exit("No slot count for bag rewards %s. Run: python -I tools/fetch_bag_slots.py %s"
             % (" ".join(missing), " ".join(missing)))

rows, used, qrows = [], set(), {}
for q in qids:
    e = entity(store, "Quest", q, [2, 10, 12, 13, 16, 28])
    if not e or not e.get(1):
        continue
    qrows[q] = e
    name = text(e[1]).replace("\\", "\\\\").replace('"', '\\"')
    inst = quest_instance(e)
    if inst:
        used.add(inst)
    rew = [i for _, i in sorted(REWARDS.get(q, []), key=lambda t: -t[0])][:6]
    flags = 1 if (e.get(24) or 0) & 1 else 0  # repeatable

    def ids(v):
        v = [x for x in (v or []) if isinstance(x, int) and x > 0]
        return "{" + ",".join(map(str, v)) + "}" if v else "nil"

    cols = ['"%s"' % name, str(e.get(5) or 0), str(e.get(4) or 0), str(e.get(6) or 0), str(e.get(7) or 0),
            ids(e.get(13)), ids(e.get(12)), str(e.get(22) or 0), str(e.get(27) or 0), str(inst or 0),
            ids(rew), ids(e.get(16)), str(flags)]
    rows.append("[%d]={%s}," % (q, ",".join(cols)))

# Quest givers for bag quests and every quest before them in their chains (the list points you to
# the first quest of the chain). Spawns: first spot in each of up to two zones.
preds = {}
for q, e in qrows.items():
    for f in (12, 13):
        for p in (e.get(f) or []):
            if isinstance(p, int) and p > 0:
                preds.setdefault(q, set()).add(p)
    n = e.get(22)
    if isinstance(n, int) and n > 0:
        preds.setdefault(n, set()).add(q)
need, todo = set(), [q for q in BAG_QUESTS if q in qrows]
while todo:
    q = todo.pop()
    if q in need:
        continue
    need.add(q)
    todo += [p for p in preds.get(q, ()) if p in qrows]


def spots(spawns):
    out = []
    if isinstance(spawns, dict):
        for z, pts in spawns.items():
            z = int(z)
            if z > 0 and pts and isinstance(pts[0], list) and len(out) < 6:
                x, y = pts[0][0], pts[0][1]
                if x < 0 or y < 0:  # inside an instance: no map spot
                    x, y = 0, 0
                out += [z, round(x, 1), round(y, 1)]
    return out


starters = []
for q in sorted(need):
    by = qrows[q].get(2) or []
    if isinstance(by, dict):  # stored as a map when only later slots are set: 1 NPCs, 2 objects, 3 items
        by = [by.get(1), by.get(2), by.get(3)]
    name, kind, where = None, None, []
    if len(by) > 0 and by[0]:
        n = by[0][0]
        e = entity(store, "Npc", n, [7]) or {}
        name, kind, where = e.get(1), "npc", spots(e.get(7))
    elif len(by) > 1 and by[1]:
        o = by[1][0]
        e = entity(store, "Object", o, [4]) or {}
        name, kind, where = e.get(1), "object", spots(e.get(4))
    elif len(by) > 2 and by[2]:
        e = entity(store, "Item", by[2][0], []) or {}
        name, kind = e.get(1), "item"
    if name:
        starters.append("[%d]={%s}," % (q, ",".join([lua_str(name), lua_str(kind)] + [str(v) for v in where])))

with open(OUT, "w", encoding="utf-8", newline="\n") as f:
    f.write("-- GENERATED by tools/gen_data.py from QuestieDB (Forever 1.1.3, GPL-3.0). Do not edit.\n")
    f.write("-- Quest row: name, level, required level, race mask, class mask, any-of prerequisites,\n")
    f.write("-- all-of prerequisites, next in chain, breadcrumb target, instance, reward items, exclusive, flags.\n")
    f.write("local _, ns = ...\n")
    f.write("ns.INSTANCES = {\n")
    for k in sorted(used):
        f.write('[%d]={"%s",%s},\n' % (k, NAMES[k].replace('"', '\\"'), "true" if NAMES[k] in RAIDS else "false"))
    f.write("}\n")
    # Split into chunks so no single function holds too many constants.
    chunk = 800
    f.write("ns.QUESTS = {}\n")
    for n in range(0, len(rows), chunk):
        f.write("do local t = {\n")
        f.write("\n".join(rows[n:n + chunk]))
        f.write("\n} for k, v in pairs(t) do ns.QUESTS[k] = v end end\n")
    f.write("-- Bag-type rewards: item ID = slots, kind (Wowhead Forever tooltip wording), note when only a chance.\n")
    f.write("ns.BAGS = {\n")
    for i in sorted(BAGS):
        note = ("," + lua_str(CHANCE[i])) if i in CHANCE else ""
        f.write("[%d]={%d,%s%s},\n" % (i, BAGS[i][0], lua_str(BAGS[i][1].lower()), note))
    f.write("}\n-- Quest ID = bag-type items it rewards (all of them, not only the six in the quest row).\n")
    f.write("ns.BAG_QUESTS = {\n")
    for q in sorted(BAG_QUESTS):
        if q in qrows:
            f.write("[%d]={%s},\n" % (q, ",".join(map(str, sorted(BAG_QUESTS[q])))))
    f.write("}\n-- Quest givers for bag quests and the quests before them: name, npc/object/item, then area ID, x, y (up to two zones).\n")
    f.write("ns.STARTERS = {\n" + "\n".join(starters) + "\n}\n")
print("quests", len(rows), "instances used", len(used), sorted(NAMES[k] for k in used))
print("bags", len(BAGS), "bag quests", len(BAG_QUESTS), "starters", len(starters))
