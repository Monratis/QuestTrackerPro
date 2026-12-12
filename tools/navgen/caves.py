"""Caves and mines of a continent (and other places under the ground: crypts, deep cellars): their indoor rooms as
rotated rectangles and their entrances, for the addon's arrow and route (Data/CavesData.lua): a quest spot inside one is
reached through its entrance, not over the hill above it.

From the game's own files (the local install, CASC; not shipped): the _obj0 ADTs' MODF records (WMO placements) and
each WMO's root file:
  * MOGI: the groups (rooms), their flags (0x2000 indoor, 0x8 outdoor) and local boxes;
  * MOPT/MOPV/MOPR: the portals between groups; a portal between an indoor group and an outdoor one (or with only
    one indoor group behind it) is a way out: an entrance.
The placement transform was fitted, not guessed: the root's MOHD box through it gives the MODF extents to within
0.005 yd on Fargodeep Mine, Jasperlode Mine and two other WMOs (tools/navgen/caves.py --check).
  local (x, y, z-up) -> placement: a = -rotY; X = px + (y cos a - x sin a) s; Z = pz + (y sin a + x cos a) s;
  Y = py + z s (s = scale / 1024); world x = 17066.666 - Z, world y = 17066.666 - X.
A WMO is a cave when most of its indoor rooms lie under the ground (the terrain's height over a room minus the
room's middle height >= UNDER yards) - inns, houses and towers stand on it.

Usage: python tools/navgen/caves.py [azeroth|kalimdor ...] [--check]   (writes Data/CavesData.lua)
"""
import json
import math
import os
import struct
import sys

import numpy as np

import grid
import terrain
from extract import extract

CONT = {"azeroth": 0, "kalimdor": 1}
MAXSIZE = 900            # yards: bigger WMOs are cities, not caves
UNDER = 6                # yards: a room this far under the ground (middle) counts as underground
MIN_UNDER_SHARE = 0.5    # of the indoor rooms' area under the ground: a cave
SNAP = 45                # yards: an entrance is snapped to a walkable cell this close
MERGE = 30               # yards: entrances this close are one
MAX_ENTRANCES = 3
TILT = 3                 # degrees: WMOs tilted more than this are left out
# Areas handled elsewhere (Walk.lua CITIES: Ironforge, Undercity) and big walled cities.
SKIP_AREAS = {1537, 1497, 1519, 1637, 1638, 1657}
WMO_DIR = os.path.join(grid.CACHE, "wmo")
OUT = os.path.join(os.path.dirname(__file__), "..", "..", "Data", "CavesData.lua")


def chunks(data):
    i = 0
    while i + 8 <= len(data):
        tag = data[i:i + 4][::-1].decode("latin1")
        n = struct.unpack_from("<I", data, i + 4)[0]
        yield tag, i + 8, n
        i += 8 + n


def placements(name):
    folder = os.path.join(grid.CACHE, name)
    tiles = json.load(open(os.path.join(folder, "tiles.json")))
    seen = set()
    for t in tiles:
        path = os.path.join(folder, "%d_%d_obj0.adt" % (t["x"], t["y"]))
        if not os.path.exists(path):
            continue
        data = open(path, "rb").read()
        for tag, at, n in chunks(data):
            if tag != "MODF":
                continue
            for i in range(n // 64):
                p = at + i * 64
                nid, uid = struct.unpack_from("<II", data, p)
                if uid in seen:
                    continue
                seen.add(uid)
                flags = struct.unpack_from("<H", data, p + 56)[0]
                if not flags & 0x8:
                    continue  # (the name is an MWMO index, not a file id: not in this client's maps)
                lo = struct.unpack_from("<3f", data, p + 32)
                hi = struct.unpack_from("<3f", data, p + 44)
                yield {
                    "fdid": nid, "uid": uid,
                    "pos": struct.unpack_from("<3f", data, p + 8),
                    "rot": struct.unpack_from("<3f", data, p + 20),
                    "set": struct.unpack_from("<H", data, p + 58)[0],
                    "scale": (struct.unpack_from("<H", data, p + 62)[0] or 1024) / 1024.0,
                    "x0": 17066.666 - hi[2], "x1": 17066.666 - lo[2],
                    "y0": 17066.666 - hi[0], "y1": 17066.666 - lo[0],
                    "lo": lo, "hi": hi,
                }


def read_wmo(fdid):
    os.makedirs(WMO_DIR, exist_ok=True)
    path = os.path.join(WMO_DIR, "%d.wmo" % fdid)
    if not extract(fdid, path):
        return None
    data = open(path, "rb").read()
    w = {"groups": [], "pv": [], "pt": [], "pr": [], "box": None}
    for tag, at, n in chunks(data):
        if tag == "MOHD":
            w["box"] = struct.unpack_from("<6f", data, at + 36)
        elif tag == "MOGI":
            for k in range(n // 32):
                f = struct.unpack_from("<I", data, at + k * 32)[0]
                w["groups"].append({"flags": f, "box": struct.unpack_from("<6f", data, at + k * 32 + 4)})
        elif tag == "MOPV":
            w["pv"] = [struct.unpack_from("<3f", data, at + k * 12) for k in range(n // 12)]
        elif tag == "MOPT":
            w["pt"] = [struct.unpack_from("<HH", data, at + k * 20) for k in range(n // 20)]
        elif tag == "MOPR":
            w["pr"] = [struct.unpack_from("<HHh", data, at + k * 8) for k in range(n // 8)]
    return w


def transform(m):
    a = math.radians(-m["rot"][1])
    ca, sa, s = math.cos(a), math.sin(a), m["scale"]
    px, py, pz = m["pos"]

    def to_world(x, y, z):
        X = px + (y * ca - x * sa) * s
        Z = pz + (y * sa + x * ca) * s
        return 17066.666 - Z, 17066.666 - X, py + z * s
    return to_world


def check_fit(m, w):
    """The MOHD box through the transform against the MODF extents (yards of error, summed)."""
    to_world = transform(m)
    b = w["box"]
    pts = [to_world(x, y, z) for x in (b[0], b[3]) for y in (b[1], b[4]) for z in (b[2], b[5])]
    xs, ys, zs = [p[0] for p in pts], [p[1] for p in pts], [p[2] for p in pts]
    return (abs(min(xs) - m["x0"]) + abs(max(xs) - m["x1"]) + abs(min(ys) - m["y0"]) + abs(max(ys) - m["y1"])
            + abs(min(zs) - m["lo"][1]) + abs(max(zs) - m["hi"][1]))


def rect_of(m, box):
    """A group's local box as a world rectangle: centre, half sizes (along the WMO's turned axes), angle, z range."""
    to_world = transform(m)
    cx, cy, cz = (box[0] + box[3]) / 2, (box[1] + box[4]) / 2, (box[2] + box[5]) / 2
    wx, wy, wz = to_world(cx, cy, cz)
    ax, ay, _ = to_world(cx + 1, cy, cz)
    ang = math.atan2(ay - wy, ax - wx)  # the direction of local x in the world
    hx, hy = (box[3] - box[0]) / 2 * m["scale"], (box[4] - box[1]) / 2 * m["scale"]
    return {"x": wx, "y": wy, "hx": hx, "hy": hy, "ang": ang,
            "z0": to_world(cx, cy, box[2])[2], "z1": to_world(cx, cy, box[5])[2]}


def rect_cells(r):
    """Grid cells (row, col) whose centre lies in the rectangle."""
    rad = math.hypot(r["hx"], r["hy"])
    ra, ca = grid.cell_of(r["x"] + rad, r["y"] + rad)
    rb, cb = grid.cell_of(r["x"] - rad, r["y"] - rad)
    out = []
    c, s = math.cos(r["ang"]), math.sin(r["ang"])
    for row in range(max(0, ra), min(grid.SIZE - 1, rb) + 1):
        for col in range(max(0, ca), min(grid.SIZE - 1, cb) + 1):
            wx, wy = grid.world_of(row + 0.5, col + 0.5)
            dx, dy = wx - r["x"], wy - r["y"]
            u, v = dx * c + dy * s, -dx * s + dy * c
            if abs(u) <= r["hx"] and abs(v) <= r["hy"]:
                out.append((row, col))
    return out


def caves_of(name, check=False):
    h, cost, area = grid.load(name)
    out = []
    fits = []
    for m in placements(name):
        if m["x1"] - m["x0"] > MAXSIZE or m["y1"] - m["y0"] > MAXSIZE:
            continue
        if abs(math.remainder(m["rot"][0], 360)) > TILT or abs(math.remainder(m["rot"][2], 360)) > TILT:
            continue  # (tilted: rock pieces, not rooms - the plan view below does not take a tilt)
        r0, c0 = grid.cell_of((m["x0"] + m["x1"]) / 2, (m["y0"] + m["y1"]) / 2)
        if 0 <= r0 < grid.SIZE and 0 <= c0 < grid.SIZE and int(area[r0, c0]) in SKIP_AREAS:
            continue
        w = read_wmo(m["fdid"])
        if not w or not w["groups"] or not w["box"]:
            continue
        if check:
            fits.append(check_fit(m, w))
        indoor = [k for k, g in enumerate(w["groups"]) if g["flags"] & 0x2000]
        if not indoor:
            continue
        rects, total, under = {}, 0.0, 0.0
        for k in indoor:
            r = rect_of(m, w["groups"][k]["box"])
            cells = rect_cells(r)
            hs = [h[rc] for rc in cells if not np.isnan(h[rc])]
            a = 4 * r["hx"] * r["hy"]
            total += a
            if hs and float(np.median(hs)) - (r["z0"] + r["z1"]) / 2 >= UNDER:
                under += a
            rects[k] = r
        if total <= 0 or under / total < MIN_UNDER_SHARE:
            continue
        # Entrances: portals with an indoor group on one side and an outdoor group (or nothing) on the other.
        users = {}
        for pi, gi, _ in w["pr"]:
            users.setdefault(pi, set()).add(gi)
        to_world = transform(m)
        ents = []
        for pi, gs in users.items():
            ins = [g for g in gs if g in rects]
            outs = [g for g in gs if g < len(w["groups"]) and not (w["groups"][g]["flags"] & 0x2000)]
            if not ins or (outs == [] and len(gs) > 1):
                continue
            if pi >= len(w["pt"]):
                continue
            start, count = w["pt"][pi]
            vs = w["pv"][start:start + count]
            if not vs:
                continue
            px = sum(v[0] for v in vs) / len(vs)
            py = sum(v[1] for v in vs) / len(vs)
            pz = sum(v[2] for v in vs) / len(vs)
            ex, ey, ez = to_world(px, py, pz)
            # (snapped to the nearest walkable cell at about that height: where the player walks in from)
            r, c = grid.cell_of(ex, ey)
            best = None
            rad = int(SNAP / grid.CELL) + 1
            for dr in range(-rad, rad + 1):
                for dc in range(-rad, rad + 1):
                    rr, cc = r + dr, c + dc
                    if 0 <= rr < grid.SIZE and 0 <= cc < grid.SIZE and cost[rr, cc] > 0 and not np.isnan(h[rr, cc]):
                        if abs(float(h[rr, cc]) - ez) > 12:
                            continue
                        d = math.hypot(dr, dc) * grid.CELL
                        if d <= SNAP and (best is None or d < best[0]):
                            best = (d, rr, cc)
            if best:
                wx, wy = grid.world_of(best[1] + 0.5, best[2] + 0.5)
                ents.append((wx, wy))
        merged = []
        for e in ents:
            if all(math.hypot(e[0] - o[0], e[1] - o[1]) > MERGE for o in merged):
                merged.append(e)
        if not merged:
            continue
        xs = [r["x"] for r in rects.values()]
        ys = [r["y"] for r in rects.values()]
        rad = max(math.hypot(r["hx"], r["hy"]) for r in rects.values())
        out.append({
            "fdid": m["fdid"], "area": int(area[r0, c0]) if 0 <= r0 < grid.SIZE and 0 <= c0 < grid.SIZE else 0,
            "box": (min(xs) - rad, min(ys) - rad, max(xs) + rad, max(ys) + rad),
            "rects": list(rects.values()), "ents": merged[:MAX_ENTRANCES],
            "share": under / total,
        })
    out = merge_caves(out)
    if check and fits:
        print("%s: placement fit over %d WMOs, worst %.3f yd, median %.3f yd" % (
            name, len(fits), max(fits), sorted(fits)[len(fits) // 2]))
    return out


def rect_corners(r):
    c, s = math.cos(r["ang"]), math.sin(r["ang"])
    pts = [(r["x"], r["y"])]
    for u, v in ((1, 1), (1, -1), (-1, 1), (-1, -1)):
        du, dv = u * r["hx"], v * r["hy"]
        pts.append((r["x"] + du * c - dv * s, r["y"] + du * s + dv * c))
    return pts


def in_rect(r, x, y, pad=3):
    c, s = math.cos(r["ang"]), math.sin(r["ang"])
    dx, dy = x - r["x"], y - r["y"]
    u, v = dx * c + dy * s, -dx * s + dy * c
    return abs(u) <= r["hx"] + pad and abs(v) <= r["hy"] + pad


def touch(a, b):
    if a["box"][0] > b["box"][2] or b["box"][0] > a["box"][2] or a["box"][1] > b["box"][3] or b["box"][1] > a["box"][3]:
        return False
    for ra in a["rects"]:
        for rb in b["rects"]:
            if any(in_rect(rb, x, y) for x, y in rect_corners(ra)) or any(in_rect(ra, x, y) for x, y in rect_corners(rb)):
                return True
    return False


def merge_caves(caves):
    """One cave made of several WMOs (rooms that overlap or touch): one cave, its rooms and entrances together - the
    addon must see the player and a target in either part as in the same cave."""
    parent = list(range(len(caves)))

    def find(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i
    for i in range(len(caves)):
        for j in range(i + 1, len(caves)):
            if touch(caves[i], caves[j]):
                parent[find(i)] = find(j)
    groups = {}
    for i in range(len(caves)):
        groups.setdefault(find(i), []).append(caves[i])
    out = []
    for g in groups.values():
        if len(g) == 1:
            out.append(g[0])
            continue
        rects = [r for c in g for r in c["rects"]]
        ents = []
        for c in g:
            for e in c["ents"]:
                # (an entrance of one part inside another part's rooms is a passage between them, not a way out)
                inner = any(in_rect(r, e[0], e[1], 0) for o in g if o is not c for r in o["rects"])
                if not inner and all(math.hypot(e[0] - o[0], e[1] - o[1]) > MERGE for o in ents):
                    ents.append(e)
        if not ents:
            ents = [g[0]["ents"][0]]
        out.append({
            "fdid": g[0]["fdid"], "area": g[0]["area"],
            "box": (min(c["box"][0] for c in g), min(c["box"][1] for c in g),
                    max(c["box"][2] for c in g), max(c["box"][3] for c in g)),
            "rects": rects, "ents": ents[:MAX_ENTRANCES + 1], "share": min(c["share"] for c in g),
        })
    return out


# Places one gets onto only by lift, open to the sky (a mesa): its top - the zone's walkable ground above `zmin`, as
# rectangles of grid cells - with the lifts' bottom ends (links.py) as its entrances; `extra`: the ride and the wait,
# in yards. Whether the player is up there: the terrain has one height per place, so the place alone tells.
MESAS = {
    "kalimdor": [{"zone": "Thunder Bluff", "zmin": 90, "lifts": "Thunder Bluff lift", "extra": 150},
                 # (Freewind Post: a subzone - its two mesas by their box, world x0, y0, x1, y1)
                 {"box": (-5530, -2520, -5350, -2240), "zmin": 50, "lifts": "Freewind Post lift", "extra": 150}],
}


def mesas_of(name):
    import gates
    import links
    h, cost, area = grid.load(name)
    z, names = gates.zone_ids(name)
    out = []
    for m in MESAS.get(name, []):
        if "box" in m:
            x0, y0, x1, y1 = m["box"]
            ra, ca = grid.cell_of(x1, y1)
            rb, cb = grid.cell_of(x0, y0)
            inside = np.zeros(h.shape, bool)
            inside[min(ra, rb):max(ra, rb) + 1, min(ca, cb):max(ca, cb) + 1] = True
        else:
            inside = np.isin(z, names[m["zone"]])
        top = inside & (cost > 0) & (h > m["zmin"])
        rows = np.nonzero(top.any(axis=1))[0]
        rects = []
        for r in rows:
            cols = np.nonzero(top[r])[0]
            start = prev = cols[0]
            for c in list(cols[1:]) + [None]:
                if c is not None and c == prev + 1:
                    prev = c
                    continue
                # (a run of cells on one row: one rectangle; world x falls with the row, world y with the column)
                x0, y0 = grid.world_of(r + 1, prev + 1)
                x1, y1 = grid.world_of(r, start)
                rects.append({"x": (x0 + x1) / 2, "y": (y0 + y1) / 2, "hx": (x1 - x0) / 2, "hy": (y1 - y0) / 2,
                              "ang": 0.0})
                if c is not None:
                    start = prev = c
        lifts = [L for L in links.LINKS.get(name, []) if L["name"] == m["lifts"]]
        ents = [L["a"] for L in lifts]
        out.append({"fdid": 0, "area": int(np.bincount(area[top]).argmax()), "rects": rects, "ents": ents,
                    "box": (min(r["x"] - r["hx"] for r in rects), min(r["y"] - r["hy"] for r in rects),
                            max(r["x"] + r["hx"] for r in rects), max(r["y"] + r["hy"] for r in rects)),
                    "open": True, "extra": m["extra"], "tops": [L["b"] for L in lifts], "lift": m["lifts"]})
    return out


def lua(caves_by_cont):
    lines = [
        "-- Generated by tools/navgen/caves.py from the game's own files: do not edit. Caves, mines and other rooms",
        "-- under the ground: [continent] = { { x0, y0, x1, y1 (world box), area, rects = { x, y, half x, half y, angle,",
        "-- ... } (the indoor rooms, turned rectangles), e = { x, y, ... } (the entrances, walkable); open: a mesa's top",
        "-- (up by lift: the place alone says whether the player is on it), extra: the lift's ride in yards } }.",
        "local _, ns = ...",
        "ns.CavesData = {",
    ]
    for cont in sorted(caves_by_cont):
        lines.append("    [%d] = {" % cont)
        for c in caves_by_cont[cont]:
            rs = []
            for r in c["rects"]:
                rs.append("%.0f,%.0f,%.0f,%.0f,%.2f" % (r["x"], r["y"], r["hx"], r["hy"], r["ang"]))
            es = ",".join("%.0f,%.0f" % e for e in c["ents"])
            b = c["box"]
            more = ""
            if c.get("open"):
                more = ', open = true, extra = %d, tops = { %s }, lift = "%s"' % (
                    c["extra"], ",".join("%.0f,%.0f" % t for t in c["tops"]), c["lift"])
            lines.append("        { %.0f, %.0f, %.0f, %.0f, %d, rects = { %s }, e = { %s }%s }," % (
                b[0], b[1], b[2], b[3], c["area"], ",".join(rs), es, more))
        lines.append("    },")
    lines.append("}")
    return "\n".join(lines) + "\n"


def main(args):
    check = "--check" in args
    names = [a for a in args if a in CONT] or list(CONT)
    by = {}
    for n in names:
        cs = caves_of(n, check) + mesas_of(n)
        by[CONT[n]] = cs
        print("%s: %d caves" % (n, len(cs)))
    if not check or "--write" in args:
        open(OUT, "w", newline="\n").write(lua(by))
        print("wrote", os.path.normpath(OUT))
    return by


if __name__ == "__main__":
    main(sys.argv[1:])
