"""Cut the ground nobody can walk to out of the packed records (world.py), before emit.py.

Polygons are joined within a tile (neighbours, seams) and across tile borders (as Levelling/Mesh.lua stitches them).
Kept: the largest area of the continent, every other area a quest database NPC or object stands on (and not over the
largest one as well), and both ends of every hand-made way (Nav.LINKS). The records as built stay in
<cache>/packed_full/<continent>, so this can be run again: a record world.py wrote since the last run (newer than the
"pruned" mark, or with no mark at all) replaces its copy there.

Usage: python tools/navmesh/prune.py [azeroth|kalimdor ...]
"""
import glob
import os
import re
import shutil
import sys
import zlib

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "navgen"))
import audit
import grid
import pack

T = 1600 / 3             # yards a tile
UNIT = T / 1024
STEP = 1.2               # Mesh.lua's STEP: how far apart two edges at a tile border may be
SNAP = 15                # yards from a spot to the ground it stands for
LINK_SNAP = 40           # Mesh.lua's reach for the ends of a hand-made way
BESIDE = 1               # Mesh.lua's BESIDE: this close beside a spot still counts as under it


def read_record(data):
    """-> (vx, vz, vy, sizes, idx, near, seams) as arrays, deltas and vertex numbering undone."""
    rec = audit.cbor(zlib.decompress(data))[0]
    ux, uz, h = (np.cumsum(np.array(v, np.int64)) for v in rec[:3])
    idx, high = [], 0
    for c in rec[4]:
        i = high - c
        if i == high:
            high += 1
        idx.append(i)
    return (ux, uz, h, np.array(rec[3], np.int64), np.array(idx, np.int64), np.array(rec[5], np.int64),
            np.array(rec[6], np.int64).reshape(-1, 4))


def write_record(tile, keep):
    """The record with only the polygons of `keep` (a bool per polygon), or b"" when none is left."""
    ux, uz, h, sizes, idx, near, seams = tile
    count = sizes & 7
    start = np.cumsum(count) - count
    number = np.cumsum(keep) - 1
    vertex, order, flat, nears, kept = {}, [], [], [], []
    for p in np.nonzero(keep)[0]:
        kept.append(int(sizes[p]))
        for k in range(start[p], start[p] + count[p]):
            i = int(idx[k])
            if i not in vertex:
                vertex[i] = len(order)
                order.append(i)
            flat.append(vertex[i])
            m = int(near[k])
            nears.append(int(number[p + m] - number[p]) if m and keep[p + m] else 0)
    if not kept:
        return b""
    joins = [int(v) for p, a, q, b in seams if keep[p] and keep[q] for v in (number[p], a, number[q], b)]
    out = bytearray()
    pack.cbor([pack.deltas([int(ux[i]) for i in order]), pack.deltas([int(uz[i]) for i in order]),
               pack.deltas([int(h[i]) for i in order]), kept, pack.seen(flat), nears, joins], out)
    return zlib.compress(bytes(out), 9)


def sides(tile, base):
    """The open edges of a tile on its four sides: (polygon, from, to, height at from, height at to)."""
    ux, uz, h, sizes, idx, near, _ = tile
    count = sizes & 7
    owner = np.repeat(np.arange(len(count)), count)
    start = np.cumsum(count) - count
    after = np.arange(len(idx)) + 1
    after[start + count - 1] = start
    a, b = idx, idx[after]
    out = []
    for along, across, at in ((uz, ux, 0), (uz, ux, 1024), (ux, uz, 0), (ux, uz, 1024)):
        e = np.nonzero((near == 0) & (np.abs(across[a] - at) <= 1) & (np.abs(across[b] - at) <= 1))[0]
        u, v = along[a[e]], along[b[e]]
        hu, hv = h[a[e]] * pack.HEIGHT, h[b[e]] * pack.HEIGHT
        swap = u > v
        out.append((base + owner[e], np.where(swap, v, u), np.where(swap, u, v), np.where(swap, hv, hu),
                    np.where(swap, hu, hv)))
    return out


def stitched(mine, theirs):
    """The pairs of polygons the addon would join over a border."""
    p, a, b, ha, hb = (v[:, None] for v in mine)
    q, c, d, hc, hd = (v[None] for v in theirs)
    lo, hi = np.maximum(a, c), np.minimum(b, d)

    def apart(s):
        return ha + (hb - ha) * (s - a) / np.maximum(1, b - a) - hc - (hd - hc) * (s - c) / np.maximum(1, d - c)
    d1, d2 = apart(lo), apart(hi)
    i, j = np.nonzero((hi - lo >= 1) & ((d1 * d2 < 0) | (np.abs(d1) <= STEP) | (np.abs(d2) <= STEP)))
    return mine[0][i], theirs[0][j]


def components(tiles, bases, total):
    """-> a label per polygon: the same label, one walkable area."""
    ea, eb = [], []
    edges = {}
    for key, tile in tiles.items():
        base, sizes, near, seams = bases[key], tile[3], tile[5], tile[6]
        owner = np.repeat(np.arange(len(sizes)), sizes & 7)
        m = near != 0
        ea += [base + owner[m], base + seams[:, 0]]
        eb += [base + owner[m] + near[m], base + seams[:, 2]]
        edges[key] = sides(tile, base)
    for key in tiles:
        for side, other_side, step in ((0, 1, 1), (2, 3, 64)):
            other = key + step
            if other in tiles and not (step == 1 and key % 64 == 63):
                a, b = stitched(edges[key][side], edges[other][other_side])
                ea.append(a)
                eb.append(b)
    ea, eb = np.concatenate(ea), np.concatenate(eb)
    label = np.arange(total)
    while True:
        a, b = label[ea], label[eb]
        low = np.minimum(a, b)
        new = label.copy()
        np.minimum.at(new, a, low)
        np.minimum.at(new, b, low)
        new = new[new]
        new = new[new]
        if (new == label).all():
            return label
        label = new


def finder(tiles, bases):
    """-> under(x, y, snap): the polygons under a world point, else the nearest one within snap yards."""
    cache = {}

    def under(x, y, snap):
        key = int(32 - x / T) * 64 + int(32 - y / T)
        if key not in tiles:
            return []
        ux, uz, _, sizes, idx = tiles[key][:5]
        px, pz = (y - (31 - key % 64) * T) / UNIT, (x - (31 - key // 64) * T) / UNIT
        count = sizes & 7
        if key not in cache:
            start = np.cumsum(count) - count
            xs, zs = ux[idx], uz[idx]
            cache[key] = (start, np.minimum.reduceat(xs, start), np.maximum.reduceat(xs, start),
                          np.minimum.reduceat(zs, start), np.maximum.reduceat(zs, start))
        start, x0, x1, z0, z1 = cache[key]
        reach = snap / UNIT
        inside, near = [], []
        for p in np.nonzero((x0 <= px + reach) & (x1 >= px - reach) & (z0 <= pz + reach) & (z1 >= pz - reach))[0]:
            corners = idx[start[p]:start[p] + count[p]]
            ax, az = ux[corners], uz[corners]
            ex, ez = np.roll(ax, -1) - ax, np.roll(az, -1) - az
            turn = ex * (pz - az) - ez * (px - ax)
            if (turn >= 0).all() or (turn <= 0).all():
                inside.append(bases[key] + p)
                continue
            t = np.clip(((px - ax) * ex + (pz - az) * ez) / np.maximum(ex * ex + ez * ez, 1), 0, 1)
            far = np.sqrt(((px - ax - ex * t) ** 2 + (pz - az - ez * t) ** 2).min())
            if far <= BESIDE / UNIT:
                inside.append(bases[key] + p)
            elif far < reach:
                near.append((far, bases[key] + p))
        return inside or ([min(near)[1]] if near else [])
    return under


def link_ends(cont):
    text = open(os.path.join(HERE, "..", "..", "Levelling", "Nav.lua"), encoding="utf-8").read()
    part = text[text.index("Nav.LINKS = {"):]
    part = part[:part.index("\n}")]
    first, second = part.split("[1] = {")
    for m in re.finditer(r'\{ "[^"]+", (-?\d+), (-?\d+), (-?\d+), (-?\d+) \}', (first, second)[cont]):
        x0, y0, x1, y1 = map(int, m.groups())
        yield x0, y0
        yield x1, y1


def prune(name):
    folder = os.path.join(grid.CACHE, "packed", name)
    full = os.path.join(grid.CACHE, "packed_full", name)
    mark = os.path.join(folder, "pruned")
    since = os.path.getmtime(mark) if os.path.exists(mark) else None
    if since is None:
        shutil.rmtree(full, ignore_errors=True)
    os.makedirs(full, exist_ok=True)
    for path in glob.glob(os.path.join(folder, "*.bin")):
        if since is None or os.path.getmtime(path) > since:
            shutil.copyfile(path, os.path.join(full, os.path.basename(path)))
    tiles, bases, records, total = {}, {}, {}, 0
    for path in glob.glob(os.path.join(full, "*.bin")):
        data = open(path, "rb").read()
        key = int(os.path.basename(path)[:-4])
        records[key] = data
        if data:
            tiles[key] = read_record(data)
            bases[key] = total
            total += len(tiles[key][3])
    label = components(tiles, bases, total)
    main = np.bincount(label, minlength=total).argmax()
    under = finder(tiles, bases)
    keep, seen, lost = {main}, set(), 0
    for _, _, quest, _, x, y in audit.spots(name):
        at = (round(x / 2), round(y / 2))
        if at in seen and not quest:
            continue
        seen.add(at)
        areas = {label[p] for p in under(x, y, SNAP)}
        if not areas:
            lost += 1
        elif main not in areas:
            keep |= areas
    for x, y in link_ends(audit.MAP_ID[name]):
        keep |= {label[p] for p in under(x, y, LINK_SNAP)}
    wanted = np.isin(label, list(keep))
    before, after = 0, 0
    for key, data in records.items():
        new = data
        if key in tiles:
            mine = wanted[bases[key]:bases[key] + len(tiles[key][3])]
            if not mine.all():
                new = write_record(tiles[key], mine)
        before += len(data)
        after += len(new)
        with open(os.path.join(folder, "%d.bin" % key), "wb") as f:
            f.write(new)
    with open(mark, "w"):
        pass
    print("%s: %d of %d polygons kept (%d areas), %.2f -> %.2f MB, %d spots off the mesh"
          % (name, wanted.sum(), total, len(keep), before / 1e6, after / 1e6, lost), flush=True)


if __name__ == "__main__":
    for name in sys.argv[1:] or ["azeroth", "kalimdor"]:
        prune(name)
