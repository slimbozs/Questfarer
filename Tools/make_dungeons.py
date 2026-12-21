"""Writes Questfarer/Data/Dungeons.lua: the Alliance dungeons with their level range, entrance,
quests and the loot each boss drops.

Quests count for a dungeon when their quest log sorts them there, or when what they ask you to
kill, use or loot is mostly found inside it. ADD and DROP fix what that rule gets wrong.

Quests that need others done first get the list of them. When all of those are done outdoors, it also
writes a short side guide for the chain to routes/dungeon (then run build_guides.py).

usage: python -I make_dungeons.py [--out FILE]
"""
import argparse
import os
import sys

ROOT = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, ROOT)
import build_guides as bg  # noqa: E402

OUT = os.path.join(os.path.dirname(ROOT), "Questfarer", "Data", "Dungeons.lua")
CHAIN_ROUTES = os.path.join(ROOT, "routes", "dungeon")
CHAIN_MAX = 10  # longer chains only get the list, not a guide
RACE_NAMES = {1: "Human", 4: "Dwarf", 8: "NightElf", 64: "Gnome"}
ALLIANCE = 1 | 4 | 8 | 64  # Human, Dwarf, Night Elf, Gnome

# key, name, area, min, max, entrance (uiMap, x, y): where you walk in, in Forever's map coordinates
# (its Stormwind and Eastern Plaguelands maps are drawn differently from Classic's)
DUNGEONS = [
    ("wc", "Wailing Caverns", 718, 17, 24, (1413, 46.0, 36.4)),
    ("dm", "The Deadmines", 1581, 17, 24, (1436, 42.5, 71.1)),
    ("sfk", "Shadowfang Keep", 209, 22, 30, (1421, 44.8, 67.8)),
    ("stocks", "The Stockade", 717, 23, 30, (1453, 51.0, 67.7)),
    ("bfd", "Blackfathom Deeps", 719, 24, 32, (1440, 14.1, 14.4)),
    ("excav", "Excavation Site", 16732, 26, 32, (1437, 47.7, 56.3)),
    ("gnomer", "Gnomeregan", 721, 29, 38, (1426, 24.3, 39.8)),
    ("rfk", "Razorfen Kraul", 491, 29, 38, (1413, 42.3, 89.9)),
    ("sm", "Scarlet Monastery", 796, 30, 44, (1420, 83.0, 34.0)),
    ("rfd", "Razorfen Downs", 722, 37, 46, (1413, 50.8, 92.8)),
    ("ulda", "Uldaman", 1337, 41, 51, (1418, 44.4, 12.2)),
    ("zf", "Zul'Farrak", 1176, 44, 54, (1446, 38.7, 20.0)),
    ("mara", "Maraudon", 2100, 46, 55, (1443, 29.1, 62.5)),
    ("st", "The Sunken Temple", 1477, 50, 58, (1435, 70.0, 53.0)),
    ("brd", "Blackrock Depths", 1584, 52, 60, (1428, 29.4, 38.3)),
    ("dire", "Dire Maul", 2557, 55, 60, (1444, 59.2, 45.1)),
    ("brs", "Blackrock Spire", 1583, 55, 60, (1428, 29.4, 38.3)),
    ("scholo", "Scholomance", 2057, 58, 60, (1422, 69.8, 73.6)),
    ("strat", "Stratholme", 2017, 58, 60, (1423, 26.1, 10.4)),
]

# the quest log sorts some dungeons under the area around them
SORT_ALIAS = {1517: "ulda", 1417: "st", 978: "zf", 1717: "rfk", 133: "gnomer", 25: "brd"}
# and some dungeons keep their creatures in a second area
AREA_ALIAS = {1585: "brd"}
NPC_AREA = {8580: 1477, 260322: 16732, 260326: 16732}  # these have no area in the data
# bosses without a level or elite rank in the data, levels from a combat log
BOSS_LEVEL = {260322: 28, 260325: 29, 260326: 31}
# quests picked up inside that have no giver in the data
INSIDE = {95795: "Daewyn Songblade", 95809: "Ardin Grassman"}
ADD = {}
DROP = {8780, 1192, 1221}  # they only ask for something that also drops there

LOOT_CLASSES = (2, 4)  # weapons and armour
BOSS_ITEMS = 6         # most items listed per boss
SHARED_DROP = 3        # an item more npcs drop is trash loot, not a boss's


def alliance(data, qid):
    q = data.quest(qid)
    races = (q or {}).get("requiredRaces") or 0
    return q is not None and (not races or races & ALLIANCE)


def lead_in(data, qid, alts, seen=None):
    """The quests to finish before qid, first ones first: all of preQuestGroup, one of preQuestSingle.
    When preQuestSingle has a choice (one copy per class, say), alts[first] gets all of them."""
    seen = set() if seen is None else seen
    q = data.quest(qid)
    out = []
    group = [p for p in bg.as_list(q.get("preQuestGroup")) if alliance(data, p)]
    single = [p for p in bg.as_list(q.get("preQuestSingle")) if alliance(data, p)]
    if len(single) > 1:
        alts[single[0]] = single
    for p in group + single[:1]:
        if p not in seen:
            seen.add(p)
            out += lead_in(data, p, alts, seen) + [p]
    return out


def has_task(q):
    return bool(bg.slots(q.get("objectives"))) or bool(q.get("triggerEnd"))


def objective_ids(q):
    ob = q.get("objectives") or {}
    if isinstance(ob, list):
        ob = {str(i + 1): v for i, v in enumerate(ob)}
    for slot, lst in ob.items():
        for e in lst if isinstance(lst, list) else []:
            x = e[0] if isinstance(e, list) and e else e
            if isinstance(x, int):
                yield int(slot), x


def build(data):
    area_of = {d[2]: d[0] for d in DUNGEONS}
    area_of.update(AREA_ALIAS)
    npc_zone = {int(k): v.get("zoneID") for k, v in data.npcs.items()}
    obj_zone = {int(k): v.get("zoneID") for k, v in data.objects.items()}

    def item_zone(iid):
        it = data.items.get(str(iid)) or {}
        z = [npc_zone.get(n) for n in it.get("npcDrops") or []] + [obj_zone.get(o) for o in it.get("objectDrops") or []]
        z = [x for x in z if x]
        if not z:
            return None
        best = max(set(z), key=z.count)
        return best if z.count(best) * 2 > len(z) else None

    quests = {d[0]: [] for d in DUNGEONS}
    for qid, q in data.quests.items():
        qid = int(qid)
        races = q.get("requiredRaces") or 0
        if (races and not races & ALLIANCE) or qid in DROP:
            continue
        sort = q.get("zoneOrSort") or 0
        found = {area_of[sort]} if sort in area_of else {SORT_ALIAS[sort]} if sort in SORT_ALIAS else set()
        if sort < 0 and not found:
            continue  # seasonal, class and profession quests
        for slot, x in objective_ids(q):
            z = npc_zone.get(x) if slot == 1 else obj_zone.get(x) if slot == 2 else item_zone(x) if slot == 3 else None
            if z in area_of:
                found.add(area_of[z])
        for key in found:
            quests[key].append(qid)
    for key, ids in ADD.items():
        quests[key].extend(i for i in ids if i not in quests[key])

    def indoors(qid):
        """True when the quest is given, done or handed in inside a dungeon."""
        q = data.quest(qid)
        g = giver(data, q, None)
        if not g or g[0] not in ("npc", "object"):
            return True
        if any(z in area_of for z in (npc_zone.get(n) for n in bg.as_list(bg.slots(q.get("finishedBy")).get(1)))):
            return True
        for slot, x in objective_ids(q):
            z = npc_zone.get(x) if slot == 1 else obj_zone.get(x) if slot == 2 else item_zone(x) if slot == 3 else None
            if z in area_of:
                return True
        return False

    # a guide only for short chains done outdoors, solo, along one path
    chains, alts = {}, {}
    for ids in quests.values():
        for qid in ids:
            if qid not in chains:
                pre = lead_in(data, qid, alts)
                guided = (bool(pre) and qid not in INSIDE and len(pre) <= CHAIN_MAX and not any(indoors(p) for p in pre)
                          and not any(p in alts for p in pre)
                          and all(bg.solo_level(data, data.quest(p)) <= 60 for p in pre))
                chains[qid] = (pre, guided)

    drops = {}
    for iid, it in data.items.items():
        by = it.get("npcDrops") or []
        if it.get("class") in LOOT_CLASSES and 0 < len(by) <= SHARED_DROP:
            for n in by:
                drops.setdefault(n, []).append(int(iid))

    out = []
    for key, name, area, lo, hi, door in DUNGEONS:
        bosses = []
        for nid, n in data.npcs.items():
            nid = int(nid)
            if area_of.get(NPC_AREA.get(nid, n.get("zoneID"))) != key or nid not in drops:
                continue
            if n.get("rank", 0) < 1 and nid not in BOSS_LEVEL:
                continue
            loot = sorted(drops[nid], key=lambda i: -(data.items[str(i)].get("itemLevel") or 0))[:BOSS_ITEMS]
            # trash elites drop shared items, a boss has loot of its own,
            # and more than one piece unless it has a title or is rare
            if not any(len(data.items[str(i)]["npcDrops"]) == 1 for i in loot):
                continue
            if len(loot) < 2 and not n.get("subName") and n.get("rank", 0) < 2:
                continue
            bosses.append((n.get("maxLevel") or BOSS_LEVEL.get(nid, 0), nid, n["name"], loot))
        bosses.sort()
        qs = []
        for qid in quests[key]:
            q = data.quest(qid)
            g = ("inside", INSIDE[qid], None, None, None) if qid in INSIDE else giver(data, q, area)
            qs.append((q.get("questLevel") or 0, qid, q, g))
        qs.sort(key=lambda t: (t[0], t[1]))
        # one line for the copies of a quest, e.g. one per race or class
        seen, merged = {}, []
        for row in qs:
            same = (row[2]["name"], row[3] and row[3][1])
            first = seen.get(same)
            if first and who(first[2]) == who(row[2]):
                merged.append(row + ([],))
            elif first:
                seen[same][4].append(row[1])
            else:
                seen[same] = row + ([],)
                merged.append(seen[same])
        qs = merged
        out.append((key, name, area, lo, hi, door, qs, bosses))
    return out, chains, alts


def who(q):
    return (q.get("requiredClasses") or 0, q.get("requiredRaces") or 0)


def dungeon_key(area):
    return next((d[0] for d in DUNGEONS if d[2] == area), None)


def giver(data, q, area):
    """(kind, name, uiMap, x, y): an npc or object where it starts, or the item it starts from."""
    sb = bg.slots(q.get("startedBy"))
    for kind, idx in (("npc", 1), ("object", 2)):
        for eid in bg.as_list(sb.get(idx)):
            rec = (data.npcs if kind == "npc" else data.objects).get(str(eid))
            if not rec:
                continue
            if area and (rec.get("zoneID") == area or AREA_ALIAS.get(rec.get("zoneID")) == dungeon_key(area)):
                return ("inside", rec["name"], None, None, None)
            pts = data.points(kind, eid)
            if pts:
                return (kind, rec["name"], *pts[0])
    items = bg.as_list(sb.get(3)) or ([q["sourceItemId"]] if q.get("sourceItemId") else [])
    for iid in items:
        it = data.items.get(str(iid))
        if it:
            return ("item", it["name"], None, None, None)
    return None


def mask(data, ids, field, everyone):
    """Who may take one of the copies: the union of their masks, 0 when any copy is open to all."""
    out = 0
    for qid in ids:
        m = (data.quest(qid).get(field) or 0) & (everyone or ~0)
        if not m or m == everyone:
            return 0
        out |= m
    return out


def lua_str(s):
    return '"' + str(s).replace("\\", "\\\\").replace('"', '\\"') + '"'


def write(rows, path, data, chains, alts, chain_names):
    L = ["-- Questfarer - dungeons: level range, entrance, quests and boss loot",
         "-- GENERATED by Tools/make_dungeons.py - edit that script, not this file.",
         "-- Quest, NPC and item data: QuestieDB (Forever flavor, https://github.com/Questie/QuestieDB), used under GPLv3.",
         "-- Questfarer is free software under the GNU GPL v3, see LICENSE.md.",
         "",
         "local _, ns = ...",
         "local QF = ns.QF",
         "",
         "QF.DungeonData = {"]
    for key, name, area, lo, hi, door, qs, bosses in rows:
        L.append("    { key = %s, name = %s, area = %d, min = %d, max = %d, map = %d, x = %s, y = %s," % (
            lua_str(key), lua_str(name), area, lo, hi, door[0], door[1], door[2]))
        L.append("        quests = {")
        for ql, qid, q, g, alt in qs:
            parts = ["id = %d" % qid, "title = %s" % lua_str(q["name"]), "level = %d" % ql,
                     "min = %d" % (q.get("requiredLevel") or 1)]
            classes, races = mask(data, [qid] + alt, "requiredClasses", 0), mask(data, [qid] + alt, "requiredRaces", ALLIANCE)
            if classes:
                parts.append("classes = %d" % classes)
            if races and races != ALLIANCE:
                parts.append("races = %d" % races)
            if alt:
                parts.append("alt = { %s }" % ", ".join(str(i) for i in alt))
            pre, guided = chains[qid]
            if pre:
                # a list inside: any one of those quests will do
                parts.append("needs = { %s }" % ", ".join(
                    "{ %s }" % ", ".join(map(str, alts[i])) if i in alts else str(i) for i in pre))
            if guided:
                name, minutes = chain_names[qid]
                parts.append("chain = %s" % lua_str(name))
                if minutes:
                    parts.append("minutes = %d" % minutes)
            if g:
                kind, gname, mp, x, y = g
                parts.append("from = %s" % lua_str(kind))
                parts.append("giver = %s" % lua_str(gname))
                if mp:
                    parts.append("map = %d, x = %s, y = %s" % (mp, round(x, 1), round(y, 1)))
            L.append("            { %s }," % ", ".join(parts))
        L.append("        },")
        L.append("        bosses = {")
        for lvl, nid, bname, loot in bosses:
            L.append("            { id = %d, name = %s, level = %d, loot = { %s } }," % (
                nid, lua_str(bname), lvl, ", ".join(str(i) for i in loot)))
        L.append("        },")
        L.append("    },")
    L.append("}")
    L.append("")
    L.append("-- titles of the quests a chain needs")
    L.append("QF.DungeonNeeds = {")
    for i in sorted({a for pre, _ in chains.values() for p in pre for a in alts.get(p, [p])}):
        L.append("    [%d] = %s," % (i, lua_str(data.quest(i)["name"])))
    L.append("}")
    L.append("")
    L.append("-- names to show until the game has the item")
    L.append("QF.DungeonItems = {")
    ids = sorted({i for r in rows for b in r[7] for i in b[3]})
    for i in ids:
        L.append("    [%d] = %s," % (i, lua_str(data.items[str(i)]["name"])))
    L.append("}")
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(L) + "\n")


def write_chains(data, rows, chains):
    """routes/dungeon/Chain_<id>.route for each chain you can do outdoors. Returns {quest id: (guide name, minutes)}."""
    os.makedirs(CHAIN_ROUTES, exist_ok=True)
    for f in os.listdir(CHAIN_ROUTES):
        if f.endswith(".route"):
            os.remove(os.path.join(CHAIN_ROUTES, f))
    names, used = {}, set()
    for key, dname, area, lo, hi, door, qs, bosses in rows:
        for ql, qid, q, g, alt in qs:
            pre, guided = chains[qid]
            if not guided or qid in names:
                continue
            name = "Chain: %s" % q["name"]
            if name in used:
                name = "Chain: %s (%s)" % (q["name"], dname)
            if name in used:
                continue
            used.add(name)
            level = max([data.quest(i).get("requiredLevel") or 1 for i in pre + [qid]]
                        + [min(60, bg.solo_level(data, data.quest(i))) for i in pre])
            first = giver(data, data.quest(pre[0]), None)
            races = mask(data, [qid] + alt, "requiredRaces", ALLIANCE)
            lines = ["# Dungeon quest chain, written by make_dungeons.py - edit that script, not this file.",
                     "guide %s" % name,
                     "file Chain_%d" % qid,
                     "faction Alliance"]
            if races:
                lines.append("races %s" % ", ".join(n for bit, n in RACE_NAMES.items() if races & bit))
            lines += ["levels %d 61" % level,
                      "map %d" % first[2],
                      "chain %s" % key,
                      "ability %s" % q["name"],
                      ""]
            for p in pre:
                pq = data.quest(p)
                lines.append("accept %d" % p)
                if has_task(pq):
                    lines.append("complete %d" % p)
                lines.append("turnin %d" % p)
            if g and g[0] in ("npc", "object"):
                lines.append("accept %d" % qid)
            with open(os.path.join(CHAIN_ROUTES, "Chain_%d.route" % qid), "w", encoding="utf-8", newline="\n") as fh:
                fh.write("\n".join(lines) + "\n")
            names[qid] = (name, chain_minutes(data, qid, level))
    return names


def chain_minutes(data, qid, level):
    """Rough minutes for a chain guide from its first quest giver on, by simulate.py's numbers."""
    import simulate as sim
    header, steps = bg.parse_route(os.path.join(CHAIN_ROUTES, "Chain_%d.route" % qid))
    comp = sim.SimCompiler(data)
    comp.xp_total = sum(bg.XP_TO_LEVEL[1:level])
    guide = comp.compile_guide(header, steps)
    # simulate.py leaves out legs it can't walk (boats, portals), the time would be too short then
    gaps = []
    walk = sim.cz.travel_seconds

    def travel(a, b, fms):
        secs = walk(a, b, fms)
        if secs == float("inf") or secs > 3600:
            gaps.append((a, b))
        return secs
    sim.cz.travel_seconds = travel
    try:
        run = sim.Run(data, comp, [guide], "Alliance", "ROGUE", {}, {}, sim.fp_points(data, "Alliance")).run()
    finally:
        sim.cz.travel_seconds = walk
    if gaps:
        return None
    return max(5, int(round(run.t / 300.0)) * 5)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=OUT)
    args = ap.parse_args()
    data = bg.Data()
    rows, chains, alts = build(data)
    chain_names = write_chains(data, rows, chains)
    write(rows, args.out, data, chains, alts, chain_names)
    print("%d quests need a chain first, %d chain guides in routes/dungeon (run build_guides.py)" % (
        sum(1 for r in rows for q in r[6] if chains[q[1]][0]), len(chain_names)))
    for key, name, area, lo, hi, door, qs, bosses in rows:
        print("%-20s %2d-%2d  quests %3d  bosses %2d  items %3d" % (
            name, lo, hi, len(qs), len(bosses), sum(len(b[3]) for b in bosses)))
    print("wrote", args.out)


if __name__ == "__main__":
    main()
