#!/usr/bin/env python3
"""Pull herb + ore spawn points out of the CMaNGOS Classic world DB (GPL-3.0) into TitanMap/Data/Nodes.lua.
usage: extract.py classic.sql.gz out.lua [--list]"""
import gzip, re, sys
from collections import defaultdict

SRC, OUT = sys.argv[1], sys.argv[2]
LIST = "--list" in sys.argv

# name -> (kind, required skill, item id). Kind h = herb, m = mining.
NODES = {
    "Peacebloom": ("h", 1, 2447), "Silverleaf": ("h", 1, 765), "Earthroot": ("h", 15, 2449),
    "Mageroyal": ("h", 50, 785), "Briarthorn": ("h", 70, 2450), "Stranglekelp": ("h", 85, 3820),
    "Bruiseweed": ("h", 100, 2453), "Wild Steelbloom": ("h", 115, 3355), "Grave Moss": ("h", 120, 3369),
    "Kingsblood": ("h", 125, 3356), "Liferoot": ("h", 150, 3357), "Fadeleaf": ("h", 160, 3818),
    "Goldthorn": ("h", 170, 3821), "Khadgar's Whisker": ("h", 185, 3358), "Wintersbite": ("h", 195, 3819),
    "Firebloom": ("h", 205, 4625), "Purple Lotus": ("h", 210, 8831), "Arthas' Tears": ("h", 220, 8836),
    "Sungrass": ("h", 230, 8838), "Blindweed": ("h", 235, 8839), "Ghost Mushroom": ("h", 245, 8845),
    "Gromsblood": ("h", 250, 8846), "Golden Sansam": ("h", 260, 13464), "Dreamfoil": ("h", 270, 13463),
    "Mountain Silversage": ("h", 280, 13465), "Plaguebloom": ("h", 285, 13466), "Icecap": ("h", 290, 13467),
    "Black Lotus": ("h", 300, 13468),
    "Copper Vein": ("m", 1, 2770), "Tin Vein": ("m", 65, 2771), "Incendicite Mineral Vein": ("m", 65, 3340),
    "Silver Vein": ("m", 75, 2775), "Ooze Covered Silver Vein": ("m", 75, 2775),
    "Lesser Bloodstone Deposit": ("m", 75, 4278), "Iron Deposit": ("m", 125, 2772), "Ooze Covered Iron Deposit": ("m", 125, 2772),
    "Indurium Mineral Vein": ("m", 150, 5833), "Gold Vein": ("m", 155, 2776),
    "Ooze Covered Gold Vein": ("m", 155, 2776), "Mithril Deposit": ("m", 175, 3858),
    "Ooze Covered Mithril Deposit": ("m", 175, 3858), "Truesilver Deposit": ("m", 230, 7911),
    "Ooze Covered Truesilver Deposit": ("m", 230, 7911), "Dark Iron Deposit": ("m", 230, 11370),
    "Small Thorium Vein": ("m", 245, 10620), "Ooze Covered Thorium Vein": ("m", 245, 10620),
    "Rich Thorium Vein": ("m", 275, 10620), "Ooze Covered Rich Thorium Vein": ("m", 275, 10620),
    "Hakkari Thorium Vein": ("m", 275, 10620), "Small Obsidian Chunk": ("m", 305, 22202),
    "Large Obsidian Chunk": ("m", 305, 22203),
}


def rows(text, table):
    """Yield value tuples from every INSERT INTO `table` VALUES ... ; statement."""
    for m in re.finditer(r"INSERT INTO `%s` VALUES " % table, text):
        i = m.end()
        n = len(text)
        while i < n:
            if text[i] == "(":
                vals, cur, i, q = [], [], i + 1, False
                while True:
                    c = text[i]
                    if q:
                        if c == "\\":
                            cur.append(text[i + 1]); i += 2; continue
                        if c == "'":
                            q = False
                        else:
                            cur.append(c)
                    elif c == "'":
                        q = True
                    elif c == ",":
                        vals.append("".join(cur)); cur = []
                    elif c == ")":
                        vals.append("".join(cur)); i += 1; break
                    else:
                        cur.append(c)
                    i += 1
                yield vals
            elif text[i] == ";":
                break
            else:
                i += 1


text = gzip.open(SRC, "rt", encoding="utf-8", errors="replace").read()

templates = {}  # entry -> name
allchest = {}
for v in rows(text, "gameobject_template"):
    entry, typ, name = int(v[0]), int(v[1]), v[3]
    if typ == 3:
        allchest[entry] = name
        if name in NODES:
            templates[entry] = name

if LIST:
    pat = re.compile(r"vein|deposit|chunk|bloom|leaf|root|moss|lotus|thorn|weed|kelp|whisker|bite|grass|mushroom|sansam|silversage|icecap|tears|royal|kingsblood|blood", re.I)
    for e, n in sorted(allchest.items(), key=lambda x: x[1]):
        if pat.search(n):
            print(e, n, "*" if e in templates else "")

# A spawn point can hold several node types: gameobject.id, gameobject_spawn_entry rows,
# and spawn groups whose entry list picks the template. Collect all of them per guid.
entries = defaultdict(set)
for v in rows(text, "gameobject_spawn_entry"):
    entries[int(v[0])].add(int(v[1]))
group_entries = defaultdict(set)
for v in rows(text, "spawn_group_entry"):
    group_entries[int(v[0])].add(int(v[1]))
for v in rows(text, "spawn_group_spawn"):
    gid = int(v[1])
    for e in group_entries.get(int(v[0]), ()):
        entries[gid].add(e)

spawns = defaultdict(list)  # name -> [(map, x, y)]
ids = defaultdict(set)
for v in rows(text, "gameobject"):
    gid, entry, mp = int(v[0]), int(v[1]), int(v[2])
    if mp not in (0, 1):
        continue
    cand = set(entries.get(gid, ()))
    if entry:
        cand.add(entry)
    names = {templates[e] for e in cand if e in templates}
    for e in cand:
        if e in templates:
            ids[templates[e]].add(e)
    for name in names:
        spawns[name].append((mp, round(float(v[4]), 1), round(float(v[5]), 1)))

total = 0
with open(OUT, "w") as f:
    f.write("-- Herb and ore spawn points, generated from the CMaNGOS Classic world database\n")
    f.write("-- (https://github.com/cmangos/classic-db, GPL-3.0) by tools/extract_nodes.py.\n")
    f.write("-- World coordinates (continent 0 = Eastern Kingdoms, 1 = Kalimdor); TitanMap turns\n")
    f.write("-- them into map positions in game. Do not edit by hand.\n")
    f.write("local _, TM = ...\nTM.NodeData = {\n")
    for name in sorted(NODES, key=lambda n: (NODES[n][0], NODES[n][1], n)):
        kind, skill, item = NODES[name]
        pts = sorted(set(spawns.get(name, [])))
        total += len(pts)
        objs = ",".join(str(i) for i in sorted(ids.get(name, ())))
        flat = ",".join("%d,%g,%g" % p for p in pts)
        f.write('\t{ name = "%s", kind = "%s", skill = %d, item = %d, objects = { %s },\n\t\tspawns = { %s } },\n'
                % (name.replace('"', '\\"'), kind, skill, item, objs, flat))
    f.write("}\n")
print("templates", len(templates), "spawns", total, file=sys.stderr)
for n in sorted(NODES):
    if not spawns.get(n):
        print("NO SPAWNS:", n, file=sys.stderr)
