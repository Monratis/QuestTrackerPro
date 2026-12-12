"""The whole world, not a few places: can one walk to every NPC and object the quest database places?

Positions come from the installed QuestieDB (baked .toc metadata, read only), zone bounds from the game's
UiMapAssignment table. A spot is fine when a walkable cell within NEAR cells belongs to a large walkable area
(one that has crossing ways, not a closed pocket).

Usage: python tools/navgen/audit.py azeroth|kalimdor [steps.npz]   (-> <cache>/<continent>/audit.tsv)
"""
import base64
import collections
import os
import re
import struct
import sys

import numpy as np

import db2
import extract
import grid
import probes

QDB = r"G:\World of Warcraft\_forever_\Interface\AddOns\QuestieDB"
MAP_ID = {"azeroth": 0, "kalimdor": 1}
NEAR = 3                 # cells (25 yards): as near as the way has to bring one
BIG = 800                # cells: a walkable area smaller than this is a closed pocket
UNDERGROUND = {1497, 1537}


def cbor(b, i=0):
    """The little of CBOR the database uses -> (value, next offset)."""
    h = b[i]
    major, low = h >> 5, h & 31
    i += 1
    if major == 7:
        if low == 25:
            return float(np.frombuffer(b, ">f2", 1, i)[0]), i + 2
        if low == 26:
            return struct.unpack_from(">f", b, i)[0], i + 4
        if low == 27:
            return struct.unpack_from(">d", b, i)[0], i + 8
        return {20: False, 21: True, 22: None, 23: None}[low], i
    if low >= 24:
        n = 1 << (low - 24)
        low = int.from_bytes(b[i:i + n], "big")
        i += n
    if major == 0:
        return low, i
    if major == 1:
        return -1 - low, i
    if major in (2, 3):
        raw = b[i:i + low]
        return (raw if major == 2 else raw.decode("utf-8", "replace")), i + low
    if major == 4:
        out = []
        for _ in range(low):
            v, i = cbor(b, i)
            out.append(v)
        return out, i
    if major == 5:
        out = {}
        for _ in range(low):
            k, i = cbor(b, i)
            out[k], i = cbor(b, i)
        return out, i
    return cbor(b, i)          # (a tag)


def database():
    """-> the metadata of QuestieDB's Forever .toc."""
    out = {}
    with open(os.path.join(QDB, "QuestieDB_Forever.toc"), encoding="utf-8") as f:
        for line in f:
            if line.startswith("## X-"):
                key, _, value = line[3:].rstrip("\n").partition(": ")
                out[key] = value
    return out


def stored(data, key):
    value = data.get(key)
    if value and value.startswith("~"):
        parts = []
        while "%s-%d" % (key, len(parts) + 1) in data:
            parts.append(data["%s-%d" % (key, len(parts) + 1)])
        value = "".join(parts)
    return value


def zone_bounds():
    """uiMapID -> (mapID, minX, minY, maxX, maxY) in world yards."""
    path = os.path.join(grid.CACHE, "db2", "UiMapAssignment.db2")
    extract.extract(1957219, path)
    out = {}
    for vals, _ in db2.read(path).values():
        lo, hi, region = vals[0], vals[1], vals[2]
        ui, order, map_id = vals[4], vals[5], vals[6]
        if order != 0 or lo != 0 or hi != 0x3F8000003F800000:
            continue
        x0, y0, _, x1, y1, _ = struct.unpack("<6f", region.to_bytes(24, "little"))
        out[ui] = (map_id, x0, y0, x1, y1)
    return out


def spots(name):
    """(kind, id, quest-related, areaId, world x, world y) of every placed NPC and object of the continent."""
    data = database()
    text = open(os.path.join(QDB, "support", "Forever", "Zones", "areaIdToUiMapId.lua"), encoding="utf-8").read()
    area_map = {int(a): int(m) for a, m in re.findall(r"\[(\d+)\]\s*=\s*(\d+)", text)}
    bounds = zone_bounds()
    for kind, spawn_field, quest_fields in (("Npc", 7, (10, 11)), ("Object", 4, (2, 3))):
        ids = sorted({int(k.split("-")[2]) for k in data if re.match(r"X-%s-\d+-%d$" % (kind, spawn_field), k)})
        for i in ids:
            zones, _ = cbor(base64.b64decode(stored(data, "X-%s-%d-%d" % (kind, i, spawn_field))))
            row = stored(data, "X-%s-%d-S" % (kind, i))
            row = cbor(base64.b64decode(row))[0] if row else {}
            get = row.get if isinstance(row, dict) else (lambda n: row[n - 1] if n <= len(row) else None)
            quest = any(get(f) or "X-%s-%d-%d" % (kind, i, f) in data for f in quest_fields)
            if not isinstance(zones, dict):
                continue
            for area, places in zones.items():
                zone = bounds.get(area_map.get(area))
                if not zone or zone[0] != MAP_ID[name]:
                    continue
                _, x0, y0, x1, y1 = zone
                for p in places:
                    if len(p) >= 2 and p[0] >= 0 and p[1] >= 0:
                        yield (kind, i, quest, area, x1 - p[1] / 100 * (x1 - x0), y1 - p[0] / 100 * (y1 - y0))


def cave_rooms(name):
    """(rooms, entrances) of the addon's caves on a continent (Data/CavesData.lua)."""
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "Data", "CavesData.lua")
    cont, out = None, []
    for line in open(path, encoding="utf-8"):
        m = re.match(r"\s*\[(\d)\] = \{", line)
        if m:
            cont = int(m.group(1))
            continue
        m = re.search(r"rects = \{ ([^}]*) \}, e = \{ ([^}]*) \}", line)
        if m and cont == MAP_ID[name]:
            v = [float(t) for t in m.group(1).split(",")]
            e = [float(t) for t in m.group(2).split(",")]
            out.append(([v[i:i + 5] for i in range(0, len(v), 5)], list(zip(e[::2], e[1::2]))))
    return out


def inside(rooms, x, y):
    for cx, cy, hx, hy, a in rooms:
        u = (x - cx) * np.cos(a) + (y - cy) * np.sin(a)
        w = -(x - cx) * np.sin(a) + (y - cy) * np.cos(a)
        if abs(u) <= hx + 3 and abs(w) <= hy + 3:
            return True
    return False


def areas_of(bits, name):
    """The walkable areas of a build -> labels, sizes (hand links join their two ends' areas)."""
    st = [(bits >> k) & 1 != 0 for k in range(8)]
    lab, size = grid.components(None, (bits != 0).astype(np.float32), st)
    parent = list(range(len(size)))

    def find(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    for at, ways in probes.jumps_of(name, bits).items():
        for to, _ in ways:
            i, j = int(lab.ravel()[at]), int(lab.ravel()[to])
            if i and j:
                parent[find(i)] = find(j)
    total = collections.Counter()
    for i in range(1, len(size)):
        total[find(i)] += int(size[i])
    return lab, np.array([0] + [total[find(i)] for i in range(1, len(size))])


def main(name, path=None):
    bits = np.load(path or os.path.join(grid.CACHE, name, "steps.npz"))["after"]
    lab, size = areas_of(bits, name)
    count, bad = collections.Counter(), []
    caves = [c for c in cave_rooms(name)
             if any(size[lab[r - 2:r + 3, c_ - 2:c_ + 3]].max() >= BIG for r, c_ in
                    (grid.cell_of(*e) for e in c[1]))]
    for kind, i, quest, area, x, y in spots(name):
        if area in UNDERGROUND:
            continue          # (Ironforge, Undercity: the addon leads to their gates)
        r, c = grid.cell_of(x, y)
        near = lab[r - NEAR:r + NEAR + 1, c - NEAR:c + NEAR + 1]
        best = int(size[near].max()) if near.size else 0
        count["all"] += 1
        count["quest"] += quest
        if best >= BIG or any(inside(rooms, x, y) for rooms, _ in caves):
            continue          # (in a cave whose entrance one can walk to: the addon leads there)
        why = "pocket" if best else "blocked"
        count[why] += 1
        count["quest bad"] += quest
        bad.append((why, int(quest), area, kind, i, round(x), round(y), best))
    with open(os.path.join(grid.CACHE, name, "audit.tsv"), "w", encoding="utf-8") as f:
        f.write("why\tquest\tarea\tkind\tid\tx\ty\tpocket\n")
        for row in sorted(bad):
            f.write("\t".join(map(str, row)) + "\n")
    print(name, "spots", count["all"], "bad", len(bad), "(pocket", count["pocket"], ", blocked", count["blocked"],
          ") %.2f%%" % (100.0 * len(bad) / max(1, count["all"])))
    print(name, "quest givers and enders", count["quest"], "bad", count["quest bad"])
    print(name, "worst zones (area: bad spots):",
          collections.Counter(row[2] for row in bad).most_common(12))


if __name__ == "__main__":
    main(*sys.argv[1:])
