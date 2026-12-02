# Fills tools/bag_slots.json with slot counts for bag-type quest rewards (bags, soul bags, reagent and
# profession bags, quivers, ammo pouches). QuestieDB has no slot counts, so they come from the Wowhead
# Forever item tooltip ("14 Slot Bag", "6 Slot Reagent Bag", "12 Slot Quiver").
#
#   python -I tools/fetch_bag_slots.py <item ID> [<item ID> ...]
#
# gen_data.py lists the IDs it is missing. Only missing IDs are fetched, 6 seconds apart.
import json, os, re, sys, time, urllib.request

PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "bag_slots.json")
data = json.load(open(PATH, encoding="utf-8")) if os.path.exists(PATH) else {}

for n, iid in enumerate(a for a in sys.argv[1:] if a not in data):
    if n:
        time.sleep(6)
    req = urllib.request.Request("https://nether.wowhead.com/forever/tooltip/item/" + iid,
                                 headers={"User-Agent": "Mozilla/5.0"})
    tip = json.load(urllib.request.urlopen(req, timeout=30))
    m = re.search(r"(\d+) Slot ([A-Za-z ]+?)<", tip.get("tooltip", ""))
    if not m:
        print(iid, tip.get("name"), "NO SLOT LINE, skipped")
        continue
    data[iid] = [int(m.group(1)), m.group(2).strip(), tip.get("name")]
    print(iid, data[iid])

with open(PATH, "w", encoding="utf-8", newline="\n") as f:
    rows = sorted(data.items(), key=lambda kv: int(kv[0]))
    f.write("{\n" + ",\n".join('  "%s": %s' % (k, json.dumps(v, ensure_ascii=False)) for k, v in rows) + "\n}\n")
