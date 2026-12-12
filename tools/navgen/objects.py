"""What stands on the terrain: the collision geometry of the buildings (WMOs, obj0 MODF) and of the props (fences,
rocks, trees: M2 collision meshes, obj0 MDDF) placed on a continent, laid over the walking grid.

Walls: each grid cell that upright geometry touches gets a fine 8x8 mask (1.04 yards a pixel); a wall pixel is at
body height (BAND) over the surface there. build.py takes a step between two such cells only when one can get from
one to the other through the free pixels (block()), so doors and gates stay open.

Heights: the surface is the terrain, or a building's floor. Floors that can be walked to from the ground (a chain of
neighbouring floor pixels, each at most CLIMB yards higher or lower) carry the way over water, gorges and through the
raised streets of the cities: those cells ("decks") get the floor's height and are walkable.

Usage: python tools/navgen/objects.py fetch azeroth|kalimdor    (the model files into the cache; once)
       python tools/navgen/objects.py build azeroth|kalimdor    (-> <cache>/<continent>/walls.npz)
"""
import heapq
import math
import os
import struct
import sys
from concurrent.futures import ThreadPoolExecutor

import numpy as np

import caves
import grid
import terrain
from extract import extract

N = grid.N
S = 8                        # fine pixels per grid cell side
FINE = grid.SIZE * S         # fine pixels across a continent
PIXEL = grid.CELL / S        # 1.04 yards
SPACING = 0.5                # yards between samples on a triangle
TILT = caves.TILT
FLOOR = (-1.0, 4.0)          # a building floor this far from the terrain is the surface one stands on
BAND = (1.2, 2.2)            # yards over the surface: geometry here stops a walker (lower ones are stepped over)
WALKABLE_NZ = 0.65           # a triangle facing up more than this is a floor
WALL_NZ = 0.5                # only near-upright triangles are walls (never ceilings, undersides, slopes)
ZSTEP = 0.25                 # heights are kept at this resolution

WMO_DIR = caves.WMO_DIR
M2_DIR = os.path.join(grid.CACHE, "m2")
PROP_TILT = 20               # degrees: props tilted more are left out (the placement is applied without the tilt)
UNDERGROUND = {1537, 1497}   # Ironforge, Undercity: inside a mountain / under ground (Walk.lua CITIES)
CLIMB = 1.0                  # yards between neighbouring floor pixels of one walk (a stair, a ramp)
DECK_PIXELS = 16             # a cell with this much floor to walk on is a deck (a quarter: narrow bridges)
DECK_UP = 2.0                # yards over walkable ground (cities): the floor is the street, not the ground
DECK_DZ = 8.5                # yards: outside the cities on stilts a floor higher than this over walkable ground is left
                             # out (a walkway over Orgrimmar's canyon must not take the canyon floor away)
STILTS = {1519, 1638}        # Stormwind, Thunder Bluff: their raised streets and bridges go in at any height
GAP = 3.0                    # yards between the floor heights of two neighbour cells at most, for a step
LEVEL = 2.0                  # yards: floors in a cell further apart than this (and nothing between) are two levels
HIDDEN = 1519                # Stormwind: the flat ground under the city shows through the gaps of its streets
PROP_HIGH, PROP_WIDE = 1.5, 0.5   # yards: a prop lower or thinner than this stops nobody


def root_path(fdid):
    return os.path.join(WMO_DIR, "%d.wmo" % fdid)


def group_ids(path):
    """The group files of a WMO root (the full detail ones)."""
    data = open(path, "rb").read()
    count, ids = 0, []
    for tag, at, n in caves.chunks(data):
        if tag == "MOHD":
            count = struct.unpack_from("<I", data, at + 4)[0]
        elif tag == "GFID":
            ids = list(struct.unpack_from("<%dI" % (n // 4), data, at))
    return [i for i in ids[:count] if i]


def group_triangles(path):
    """The collidable triangles of a group file: float array [n, 3, 3] (local x, y, z up)."""
    data = open(path, "rb").read()
    flags = index = verts = None
    for tag, at, n in caves.chunks(data):
        if tag != "MOGP" or struct.unpack_from("<I", data, at + 8)[0] & 0x4000000:  # (an antiportal: not solid)
            continue
        i, end = at + 68, at + n
        while i + 8 <= end:
            sub = data[i:i + 4][::-1].decode("latin1")
            size = struct.unpack_from("<I", data, i + 4)[0]
            body = data[i + 8:i + 8 + size]
            if sub == "MOPY":
                flags = np.frombuffer(body, np.uint8)[0::2].astype(np.uint16)
            elif sub == "MPY2":
                flags = np.frombuffer(body, np.uint16)[0::2]
            elif sub == "MOVI":
                index = np.frombuffer(body, np.uint16).astype(np.int64)
            elif sub == "MOVX":
                index = np.frombuffer(body, np.uint32).astype(np.int64)
            elif sub == "MOVT":
                verts = np.frombuffer(body, np.float32).reshape(-1, 3)
            i += 8 + size
    if flags is None or index is None or verts is None:
        return np.zeros((0, 3, 3), np.float32)
    tri = index[:len(flags) * 3].reshape(-1, 3)
    # collidable: the collision flag, or drawn and not mere detail
    keep = ((flags & 0x08) != 0) | (((flags & 0x20) != 0) & ((flags & 0x04) == 0))
    return verts[tri[keep[:len(tri)]]]


def wmo_triangles(fdid, cache):
    got = cache.get(fdid)
    if got is None:
        parts = []
        if os.path.exists(root_path(fdid)):
            for g in group_ids(root_path(fdid)):
                if os.path.exists(root_path(g)):
                    parts.append(group_triangles(root_path(g)))
        got = cache[fdid] = np.concatenate(parts) if parts else np.zeros((0, 3, 3), np.float32)
    return got


def upright(m):
    return abs(math.remainder(m["rot"][0], 360)) <= TILT and abs(math.remainder(m["rot"][2], 360)) <= TILT


def to_world(m, pts):
    """caves.transform for an array [..., 3] of local points."""
    a = math.radians(-m["rot"][1])
    ca, sa, s = math.cos(a), math.sin(a), m["scale"]
    px, py, pz = m["pos"]
    x, y, z = pts[..., 0], pts[..., 1], pts[..., 2]
    out = np.empty(pts.shape, np.float64)
    out[..., 0] = 17066.666 - (pz + (y * sa + x * ca) * s)
    out[..., 1] = 17066.666 - (px + (y * ca - x * sa) * s)
    out[..., 2] = py + z * s
    return out


def sample(tris):
    """Points every SPACING yards over each triangle (edges too): [m, 3], and each point's triangle."""
    a, b, c = tris[:, 0], tris[:, 1], tris[:, 2]
    longest = np.maximum(np.maximum(np.linalg.norm(b - a, axis=1), np.linalg.norm(c - a, axis=1)),
                         np.linalg.norm(c - b, axis=1))
    steps = np.clip(np.ceil(longest / SPACING).astype(int), 1, 512)
    pts, who = [], []
    for k in np.unique(steps):
        at = np.flatnonzero(steps == k)
        i, j = np.meshgrid(np.arange(k + 1), np.arange(k + 1), indexing="ij")
        inside = (i + j) <= k
        u, v = i[inside] / k, j[inside] / k
        p = a[at, None, :] + u[None, :, None] * (b - a)[at, None, :] + v[None, :, None] * (c - a)[at, None, :]
        pts.append(p.reshape(-1, 3))
        who.append(np.repeat(at, len(u)))
    return np.concatenate(pts), np.concatenate(who)


def packed(pts):
    """Unique (pixel, height) of the points, as one int64 each."""
    fr = ((32 - pts[:, 0] / terrain.TILE) * N * S).astype(np.int64)
    fc = ((32 - pts[:, 1] / terrain.TILE) * N * S).astype(np.int64)
    ok = (fr >= 0) & (fr < FINE) & (fc >= 0) & (fc < FINE)
    z = np.round(pts[ok, 2] / ZSTEP).astype(np.int64) + 20000
    return np.unique((fr[ok] * FINE + fc[ok]) * 65536 + z)


def unpack(keys):
    pixel, z = np.divmod(keys, 65536)
    fr, fc = np.divmod(pixel, FINE)
    return pixel, fr, fc, (z - 20000) * ZSTEP


def quad_heights(name):
    """Terrain height per quad (4.17 yards) over the continent, nan where there is none."""
    import json
    folder = os.path.join(grid.CACHE, name)
    hq = np.full((grid.SIZE * 2, grid.SIZE * 2), np.nan, np.float32)
    for t in json.load(open(os.path.join(folder, "tiles.json"))):
        path = os.path.join(folder, "%d_%d.adt" % (t["x"], t["y"]))
        if os.path.exists(path):
            _, h, _ = terrain.read_adt(path)
            hq[t["y"] * 2 * N:(t["y"] + 1) * 2 * N, t["x"] * 2 * N:(t["x"] + 1) * 2 * N] = h
    return hq


def prop_placements(name):
    """The MDDF records of a continent (each once)."""
    import json
    folder = os.path.join(grid.CACHE, name)
    seen = set()
    for t in json.load(open(os.path.join(folder, "tiles.json"))):
        path = os.path.join(folder, "%d_%d_obj0.adt" % (t["x"], t["y"]))
        if not os.path.exists(path):
            continue
        data = open(path, "rb").read()
        for tag, at, n in caves.chunks(data):
            if tag != "MDDF":
                continue
            for i in range(n // 36):
                p = at + i * 36
                nid, uid = struct.unpack_from("<II", data, p)
                scale, flags = struct.unpack_from("<HH", data, p + 32)
                if uid in seen or not flags & 0x40:   # (0x40: the name is a file id)
                    continue
                seen.add(uid)
                yield {"fdid": nid, "pos": struct.unpack_from("<3f", data, p + 8),
                       "rot": struct.unpack_from("<3f", data, p + 20), "scale": (scale or 1024) / 1024.0}


def m2_path(fdid):
    return os.path.join(M2_DIR, "%d.m2" % fdid)


def m2_triangles(fdid, cache):
    """The collision mesh of a model: [n, 3, 3] local; empty for what one walks through (grass, bushes)."""
    got = cache.get(fdid)
    if got is None:
        got = np.zeros((0, 3, 3), np.float32)
        if os.path.exists(m2_path(fdid)):
            data = open(m2_path(fdid), "rb").read()
            base = 8 if data[:4] == b"MD21" else 0
            ni, oi, nv, ov = struct.unpack_from("<4I", data, base + 216)
            if ni and nv and base + oi + ni * 2 <= len(data) and base + ov + nv * 12 <= len(data):
                index = np.frombuffer(data, np.uint16, ni, base + oi).astype(np.int64)
                verts = np.frombuffer(data, np.float32, nv * 3, base + ov).reshape(-1, 3)
                tri = index[:ni // 3 * 3].reshape(-1, 3)
                size = verts.max(axis=0) - verts.min(axis=0)
                if size[2] >= PROP_HIGH and max(size[0], size[1]) >= PROP_WIDE:
                    got = verts[tri[(tri < nv).all(axis=1)]]
        cache[fdid] = got
    return got


def fetch(name):
    os.makedirs(WMO_DIR, exist_ok=True)
    ids = sorted({m["fdid"] for m in caves.placements(name)})
    with ThreadPoolExecutor(8) as pool:
        list(pool.map(lambda i: extract(i, root_path(i)), ids))
        groups = sorted({g for i in ids if os.path.exists(root_path(i)) for g in group_ids(root_path(i))})
        print(name, len(ids), "buildings,", len(groups), "group files", flush=True)
        failed = list(pool.map(lambda i: extract(i, root_path(i)), groups)).count(False)
    print(name, "failed:", failed + sum(not os.path.exists(root_path(i)) for i in ids))
    os.makedirs(M2_DIR, exist_ok=True)
    models = sorted({m["fdid"] for m in prop_placements(name)})
    with ThreadPoolExecutor(8) as pool:
        missing = list(pool.map(lambda i: extract(i, m2_path(i)), models)).count(False)
    print(name, len(models), "prop models, failed:", missing)


def split_normals(tris):
    """Triangles without the empty ones, and the up part of each one's unit normal."""
    normal = np.cross(tris[:, 1] - tris[:, 0], tris[:, 2] - tris[:, 0])
    length = np.linalg.norm(normal, axis=1)
    ok = length > 1e-6
    return tris[ok], normal[ok, 2] / length[ok]


def reachable(keys, seeds):
    """keys: sorted floor points (pixel * 65536 + height); seeds: bool, those the ground leads onto. -> bool: all
    reached from them through neighbouring pixels at most CLIMB higher or lower."""
    seen = seeds.copy()
    front = keys[seeds]
    reach = int(round(CLIMB / ZSTEP))
    while len(front):
        found = []
        for off in (1, -1, FINE, -FINE):
            lo = np.searchsorted(keys, front + off * 65536 - reach, "left")
            hi = np.searchsorted(keys, front + off * 65536 + reach, "right")
            n = hi - lo
            if not n.sum():
                continue
            at = np.repeat(lo - np.cumsum(n) + n, n) + np.arange(n.sum())
            at = np.unique(at[~seen[at]])
            seen[at] = True
            found.append(keys[at])
        front = np.concatenate(found) if found else keys[:0]
    return seen


def merged(parts):
    return [np.unique(np.concatenate(parts))] if len(parts) > 1 else parts


def build(name):
    hq = quad_heights(name)
    cache, floors, walls = {}, [], []
    used = tilted = 0
    heights, cost, areas = grid.load(name)
    city = []          # boxes of the city-sized buildings (world x0, x1, y0, y1, on stilts)
    skipped = 0
    for m in caves.placements(name):
        r0, c0 = grid.cell_of((m["x0"] + m["x1"]) / 2, (m["y0"] + m["y1"]) / 2)
        area = int(areas[r0, c0]) if 0 <= r0 < grid.SIZE and 0 <= c0 < grid.SIZE else 0
        if area in UNDERGROUND:
            skipped += 1
            continue
        if not upright(m):
            tilted += 1
            continue
        local = wmo_triangles(m["fdid"], cache)
        if not len(local):
            continue
        used += 1
        if m["x1"] - m["x0"] > caves.MAXSIZE or m["y1"] - m["y0"] > caves.MAXSIZE or area in caves.SKIP_AREAS:
            city.append((m["x0"], m["x1"], m["y0"], m["y1"], area in STILTS))
        tris, nz = split_normals(to_world(m, local))
        for which, out in ((nz > WALKABLE_NZ, floors), (np.abs(nz) < WALL_NZ, walls)):
            if which.any():
                out.append(packed(sample(tris[which])[0]))
        if used % 500 == 0:
            print(name, used, "buildings placed", flush=True)

    models, props = {}, 0
    walls[:] = merged(walls)
    done = len(walls)
    for m in prop_placements(name):
        if abs(math.remainder(m["rot"][0], 360)) > PROP_TILT or abs(math.remainder(m["rot"][2], 360)) > PROP_TILT:
            continue
        local = m2_triangles(m["fdid"], models)
        if not len(local):
            continue
        tris, nz = split_normals(to_world(m, local))
        upright_ = np.abs(nz) < WALL_NZ
        if upright_.any():
            walls.append(packed(sample(tris[upright_])[0]))
            props += 1
            if len(walls) - done > 4000:
                walls[done:] = merged(walls[done:])      # (only the new ones: merging all again each time is slow)
                done += 1
            if props % 20000 == 0:
                print(name, props, "props placed", flush=True)

    def terrain_at(fr, fc):
        """Terrain height under each pixel, between the quads' centres."""
        q = S // 2                                       # pixels per quad
        y, x = (fr + 0.5) / q - 0.5, (fc + 0.5) / q - 0.5
        top = hq.shape[0] - 1
        y0, x0 = np.clip(np.floor(y).astype(np.int64), 0, top - 1), np.clip(np.floor(x).astype(np.int64), 0, top - 1)
        fy, fx = np.clip(y - y0, 0, 1), np.clip(x - x0, 0, 1)
        v = ((hq[y0, x0] * (1 - fx) + hq[y0, x0 + 1] * fx) * (1 - fy)
             + (hq[y0 + 1, x0] * (1 - fx) + hq[y0 + 1, x0 + 1] * fx) * fy)
        return np.where(np.isnan(v), hq[fr // q, fc // q], v)

    floors = np.unique(np.concatenate(floors))
    pixel, fr, fc, z = unpack(floors)
    ground = terrain_at(fr, fc)
    cell_cost = cost[fr // S, fc // S]
    with np.errstate(invalid="ignore"):
        dry = (cell_cost > 0) & (cell_cost != np.float32(grid.COST[terrain.DEEP])) & ~np.isnan(ground)
        near = (z - ground >= FLOOR[0]) & (z - ground <= FLOOR[1])
        lowest = np.ones(len(floors), bool)          # (sorted: the first of a pixel; a roof over a floor is not)
        lowest[1:] = pixel[1:] != pixel[:-1]
        seeds = dry & (np.abs(z - ground) <= CLIMB) & lowest
    seen = reachable(floors, seeds)

    def pick(mask, rank):
        """One height per pixel out of the floors in mask: the one with the smallest rank."""
        p, h, k = pixel[mask], z[mask], rank[mask]
        order = np.lexsort((k, p))
        p, h = p[order], h[order]
        first = np.ones(len(p), bool)
        first[1:] = p[1:] != p[:-1]
        return p[first], h[first]

    # On walkable ground: the floor nearest the terrain (not a porch roof or a balcony over a doorway, which would put
    # the wall above the door at body height). Elsewhere: of the floors one can walk to from the ground, the highest
    # over water (a bridge, not the canal bed), else the lowest (the ground floor).
    near_at, near_z = pick(near, np.abs(np.nan_to_num(z - ground)))
    wet_floor = (cell_cost == np.float32(grid.COST[terrain.DEEP])) | (cell_cost == np.float32(grid.COST[terrain.SHALLOW]))
    deck_at, deck_z = pick(seen, np.where(wet_floor, -z, z))

    def look(at, what, keys):
        """(found, value) of each key in the sorted pixel list `at`."""
        if not len(at):
            return np.zeros(len(keys), bool), np.zeros(len(keys))
        i = np.minimum(np.searchsorted(at, keys), len(at) - 1)
        return at[i] == keys, what[i]

    # The deck cells: floor one can walk to where the ground does not carry (water, gorge, no terrain), and in the
    # cities also well over walkable ground with no floor near it.
    _, dfr, dfc, _ = unpack(deck_at * 65536)
    dground = terrain_at(dfr, dfc)
    dcost = cost[dfr // S, dfc // S]
    with np.errstate(invalid="ignore"):
        wet = (dcost == 0) | (dcost == np.float32(grid.COST[terrain.DEEP])) | np.isnan(dground)
        wet |= (deck_z - dground > FLOOR[1]) & ((dcost == np.float32(grid.COST[terrain.SHALLOW])))
        in_city = np.zeros(len(deck_at), bool)
        wx, wy = (32 - (dfr + 0.5) / (N * S)) * terrain.TILE, (32 - (dfc + 0.5) / (N * S)) * terrain.TILE
        stilts = np.zeros(len(deck_at), bool)
        for x0, x1, y0, y1, high in city:
            inside = (wx >= x0) & (wx <= x1) & (wy >= y0) & (wy <= y1)
            in_city |= inside
            if high:
                stilts |= inside
        raised = in_city & (deck_z - dground > DECK_UP) & ~look(near_at, near_z, deck_at)[0]
        raised &= stilts | (deck_z - dground <= DECK_DZ)
    carry = wet | raised
    cells = (dfr[carry] // S) * grid.SIZE + dfc[carry] // S
    order = np.lexsort((deck_z[carry], cells))
    cells, zs = cells[order], deck_z[carry][order]
    where, first, count = np.unique(cells, return_index=True, return_counts=True)
    enough = count >= DECK_PIXELS
    deck_cells, deck_height = where[enough], zs[(first + count // 2)[enough]]

    # The heights each deck cell spans: the level (of the floors reached in it) that holds its height. A stair or a
    # ramp makes the levels one, so the way up starts and ends at the right heights.
    reached = floors[seen]
    _, rfr, rfc, rz = unpack(reached)
    rcell = (rfr // S) * grid.SIZE + rfc // S

    def slot_of(cells_):
        """(is a deck cell, its index in deck_cells)."""
        if not len(deck_cells):
            return np.zeros(len(cells_), bool), np.zeros(len(cells_), np.int64)
        i = np.minimum(np.searchsorted(deck_cells, cells_), len(deck_cells) - 1)
        return deck_cells[i] == cells_, i

    in_deck, rslot = slot_of(rcell)
    rslot, rz, rfr, rfc = rslot[in_deck], rz[in_deck], rfr[in_deck], rfc[in_deck]
    order = np.lexsort((rz, rslot))
    rslot, rz, rfr, rfc = rslot[order], rz[order], rfr[order], rfc[order]
    new = np.ones(len(rz), bool)
    new[1:] = (rslot[1:] != rslot[:-1]) | (rz[1:] - rz[:-1] > LEVEL)
    start = np.flatnonzero(new)
    end = np.append(start[1:], len(rz)) - 1
    mid = deck_height[rslot[start]]
    holds = (rz[start] <= mid) & (mid <= rz[end])
    deck_low, deck_high = deck_height.astype(np.float64), deck_height.astype(np.float64)
    deck_low[rslot[start][holds]] = rz[start][holds]
    deck_high[rslot[start][holds]] = rz[end][holds]

    walls = np.unique(np.concatenate(walls))
    pixel_w, fr, fc, z_w = unpack(walls)
    surface = terrain_at(fr, fc).astype(np.float64)
    on_deck, value = look(deck_at, deck_z, pixel_w)
    on_deck &= slot_of((fr // S) * grid.SIZE + fc // S)[0]      # (not under a bridge: its rails are no wall there)
    surface[on_deck] = value[on_deck]
    on_near, value = look(near_at, near_z, pixel_w)
    surface[on_near] = value[on_near]
    with np.errstate(invalid="ignore"):
        hit = (z_w - surface >= BAND[0]) & (z_w - surface <= BAND[1])
    fr, fc = fr[hit], fc[hit]
    fr_all, fc_all = fr, fc
    cells = (fr // S) * grid.SIZE + fc // S
    bit = np.uint64(1) << ((fr % S) * S + fc % S).astype(np.uint64)
    # On a deck only its floor carries: every other pixel of the cell is as good as a wall (so the way follows a
    # narrow bridge, and its own ropes and rails do not shut it).
    on = (rz >= deck_low[rslot] - 1) & (rz <= deck_high[rslot] + 1)
    floor_mask = np.zeros(len(deck_cells), np.uint64)
    np.bitwise_or.at(floor_mask, rslot[on], np.uint64(1) << ((rfr[on] % S) * S + rfc[on] % S).astype(np.uint64))
    # Walls in a deck cell (a city's houses) stand as well, except on the floor's outline (a rail along a bridge).
    # Ground at the floor's height beside it (the beach a pier starts from) carries too.
    k = np.arange(S * S)
    dr_, dc_ = np.divmod(deck_cells, grid.SIZE)
    under = terrain_at((dr_[:, None] * S + k // S).ravel(), (dc_[:, None] * S + k % S).ravel()).reshape(-1, S * S)
    base = cost[dr_, dc_]
    with np.errstate(invalid="ignore"):
        carried = ((base > 0) & (base != np.float32(grid.COST[terrain.DEEP])))[:, None]
        carried = carried & (np.abs(under - deck_height[:, None]) <= DECK_UP)
    floor_mask |= (carried.astype(np.uint64) << k.astype(np.uint64)).sum(axis=1, dtype=np.uint64)
    inner = floor_mask.copy()
    u = np.uint64
    not_first, not_last = u(0xFEFEFEFEFEFEFEFE), u(0x7F7F7F7F7F7F7F7F)
    inner &= ((floor_mask << u(1)) & not_first) | u(0x0101010101010101)
    inner &= ((floor_mask >> u(1)) & not_last) | u(0x8080808080808080)
    inner &= (floor_mask << u(S)) | u(0xFF)
    inner &= (floor_mask >> u(S)) | u(0xFF00000000000000)
    deck_wall = np.zeros(len(deck_cells), np.uint64)
    deck_i = np.minimum(np.searchsorted(deck_cells, cells), max(0, len(deck_cells) - 1))
    on_wall = deck_cells[deck_i] == cells if len(deck_cells) else cells < 0
    np.bitwise_or.at(deck_wall, deck_i[on_wall], bit[on_wall])
    cells, bit = cells[~on_wall], bit[~on_wall]
    deck_mask = ~floor_mask | (deck_wall & inner)
    cells = np.concatenate([cells, deck_cells])
    bit = np.concatenate([bit, deck_mask])
    order = np.argsort(cells, kind="stable")
    cells, bit = cells[order], bit[order]
    where, first = np.unique(cells, return_index=True)
    masks = np.bitwise_or.reduceat(bit, first)
    np.savez_compressed(os.path.join(grid.CACHE, name, "walls.npz"), cells=where, masks=masks,
                        deck_cells=deck_cells, deck_height=deck_height.astype(np.float32),
                        deck_low=deck_low.astype(np.float32), deck_high=deck_high.astype(np.float32))
    print(name, "props", props, "deck cells", len(deck_cells), "city buildings", len(city))
    print(name, "buildings", used, "(left out: tilted", tilted, ", underground", skipped, ") wall cells", len(where))
    # How well building floors at the ground meet the terrain (a check of the placement transform).
    off = z - ground
    near = off[np.abs(off) < 3]
    print(name, "floor over terrain, near the ground: median %.2f yd, within 1 yd %.0f%%" % (
        float(np.median(near)), 100 * float((np.abs(near) < 1).mean())))


def flood(seed, free, width, not_first, not_last):
    """The free pixels reached from seed (4-neighbours) in a window `width` pixels wide, as bit masks."""
    while True:
        more = (seed | ((seed & not_last) << 1) | ((seed & not_first) >> 1) | (seed << width) | (seed >> width)) & free
        if more == seed:
            return seed
        seed = more


def edges_of(width, height):
    """(all, not the first column, not the last column) of a window."""
    row = (1 << width) - 1
    full = first = last = 0
    for r in range(height):
        full |= row << (r * width)
        first |= 1 << (r * width)
        last |= 1 << (r * width + width - 1)
    return full, full & ~first, full & ~last


def main_part(mask):
    """A walled cell's biggest free area (the one nearer the middle on a tie) as an 8x8 bit mask."""
    full, nf, nl = edges_of(S, S)
    free = full & ~mask
    best, score = 0, (0, 0)
    while free:
        part = flood(free & -free, free, S, nf, nl)
        middle = -min((i // S - 3.5) ** 2 + (i % S - 3.5) ** 2 for i in range(S * S) if part >> i & 1)
        got = (bin(part).count("1"), middle)
        if got > score:
            best, score = part, got
        free &= ~part
    return best


def placed(mask8, row, col, width):
    """An 8x8 mask put at cell (row, col) of a window `width` pixels wide."""
    out = 0
    for r in range(S):
        out |= ((mask8 >> (r * S)) & 0xFF) << ((row * S + r) * width + col * S)
    return out


def block(name, st, free):
    """Takes the steps through walls out of st (the 8 direction arrays, changed in place). Cells stay walkable (a
    goal inside a house is still found through its neighbourhood). free: cells left alone (water, bridges, hand
    links' ends). -> steps taken out."""
    path = os.path.join(grid.CACHE, name, "walls.npz")
    if not os.path.exists(path):
        raise SystemExit("no walls.npz: run objects.py fetch and build first")
    z = np.load(path)
    masks = {}
    for cell, mask in zip(z["cells"].tolist(), z["masks"].tolist()):
        r, c = divmod(cell, grid.SIZE)
        if not free[r, c]:
            masks[(r, c)] = mask
    parts = {cell: main_part(mask) for cell, mask in masks.items()}
    all8 = (1 << (S * S)) - 1
    gone = 0
    for dr, dc in ((1, 0), (0, 1), (1, 1), (1, -1)):
        k, back = grid.DIRS.index((dr, dc)), grid.DIRS.index((-dr, -dc))
        rows, cols = 1 + abs(dr), 1 + abs(dc)
        width, height = cols * S, rows * S
        full, nf, nl = edges_of(width, height)
        ac = 1 if dc < 0 else 0          # a's column in the window
        # the steps that have a walled cell among the two (or four) they cross
        near = set()
        for r, c in masks:
            for i in range(rows):
                for j in range(cols):
                    near.add((r - i, c - j + ac))
        for r, c in near:
            br, bc = r + dr, c + dc
            if not (0 <= r < grid.SIZE and 0 <= c < grid.SIZE and 0 <= br < grid.SIZE and 0 <= bc < grid.SIZE):
                continue
            if not st[k][r, c]:
                continue
            open_ = full
            for i in range(rows):
                for j in range(cols):
                    mask = masks.get((r + i, c - ac + j))
                    if mask:
                        open_ &= ~placed(mask, i, j, width)
            a = placed(parts.get((r, c), all8), 0, ac, width)
            b = placed(parts.get((br, bc), all8), dr, ac + dc, width)
            if not (a and b and flood(a, open_, width, nf, nl) & b):
                st[k][r, c] = False
                st[back][br, bc] = False
                gone += 2
    return gone


CUT = 100      # cells (about 80 x 80 yards): a bigger area is never cut off by buildings


def decks(name, h, cost):
    """The deck cells' heights and ground put into h and cost (copies). -> h, cost, bool mask of them."""
    z = np.load(os.path.join(grid.CACHE, name, "walls.npz"))
    h, cost = h.copy(), cost.copy()
    mask = np.zeros(cost.shape, bool)
    r, c = np.divmod(z["deck_cells"], grid.SIZE)
    h[r, c] = z["deck_height"]
    cost[r, c] = 1.0
    mask[r, c] = True
    print(name, "hidden ground cells shut:", shut_hidden(h, cost, mask, grid.load(name)[2]))
    return h, cost, mask


def shut_hidden(h, cost, deck, areas):
    """Stormwind stands on stilts over flat ground: the gaps between its floor cells would be little islands at the
    wrong height. From under the streets along that flat ground, those cells are made unwalkable. -> how many."""
    free = (areas == HIDDEN) & ~deck & (cost > 0)
    around = [(dr, dc) for dr, dc in grid.DIRS]
    high = np.where(deck, h, -np.inf)
    top = np.full(h.shape, -np.inf)
    for dr, dc in around:
        top = np.fmax(top, np.roll(np.roll(high, dr, 0), dc, 1))
    with np.errstate(invalid="ignore"):
        shut = free & (top > h + 15)
    while True:
        level_ = np.where(shut, h, np.nan)
        more = np.zeros_like(shut)
        for dr, dc in around:
            with np.errstate(invalid="ignore"):
                more |= np.abs(np.roll(np.roll(level_, dr, 0), dc, 1) - h) < 1.5
        more &= free & ~shut
        if not more.any():
            break
        shut |= more
    cost[shut] = 0
    return int(shut.sum())




def level(name, st, h, cost, deck):
    """The steps onto, off and along the decks, by the floor heights each cell spans (changed in place): there if the
    two spans are at most GAP apart, however far apart their middle heights are. -> steps taken out, added."""
    z = np.load(os.path.join(grid.CACHE, name, "walls.npz"))
    r, c = np.divmod(z["deck_cells"], grid.SIZE)
    low, high = h.astype(np.float32), h.astype(np.float32)
    low[r, c], high[r, c] = z["deck_low"], z["deck_high"]
    walk = cost > 0
    gone = added = 0
    for k, (dr, dc) in enumerate(grid.DIRS):
        rs, rt = slice(max(0, -dr), grid.SIZE - max(0, dr)), slice(max(0, dr), grid.SIZE - max(0, -dr))
        cs, ct = slice(max(0, -dc), grid.SIZE - max(0, dc)), slice(max(0, dc), grid.SIZE - max(0, -dc))
        of = deck[rs, cs] | deck[rt, ct]
        with np.errstate(invalid="ignore"):
            ok = (walk[rs, cs] & walk[rt, ct]
                  & (np.maximum(low[rs, cs] - high[rt, ct], low[rt, ct] - high[rs, cs]) <= GAP))
        if dr and dc:
            ok &= walk[rs, ct] & walk[rt, cs]
        was = st[k][rs, cs]
        gone += int((of & was & ~ok).sum())
        added += int((of & ~was & ok).sum())
        st[k][rs, cs] = np.where(of, ok, was)
    return gone, added


def keep_open(name, h, cost, before, st):
    """Buildings may make a way longer, never cut a larger area off: where one does (a narrow pass through a ruin, a
    gate shut by a pixel), the cheapest way to the rest is given back (through as little as possible). -> steps given back."""
    z = np.load(os.path.join(grid.CACHE, name, "walls.npz"))
    full = np.zeros(grid.SIZE * grid.SIZE, np.int16)
    full[z["cells"]] = np.unpackbits(z["masks"].view(np.uint8).reshape(-1, 8), axis=1).sum(axis=1)
    old, _ = grid.components(h, cost, before)
    given = 0
    offs = [dr * grid.SIZE + dc for dr, dc in grid.DIRS]
    new, size = grid.components(h, cost, st)
    # (of each area as it was, the biggest piece stays the main one)
    main = {}
    ids, first = np.unique(new.ravel(), return_index=True)
    for i, at in zip(ids.tolist(), first.tolist()):
        if i:
            was = int(old.ravel()[at])
            if was not in main or size[i] > size[main[was]]:
                main[was] = i
    cut = size >= CUT
    # (nor a small piece reaching a tile's edge: it gets crossing nodes there, and whoever stands in it would be in
    # an area of its own, with no walk anywhere - Nav.lua)
    edge = np.zeros(new.shape, bool)
    edge[0::N, :] = edge[N - 1::N, :] = edge[:, 0::N] = edge[:, N - 1::N] = True
    cut[np.unique(new[edge])] = True
    cut[list(main.values())] = False
    cut[0] = False
    # From the main pieces outwards over the steps as they were, one that a building took counting by what stands
    # in its two cells: the first cell reached of a cut piece has the cheapest way back.
    is_main = np.zeros(len(size), bool)
    is_main[list(main.values())] = True
    flat = new.ravel()
    inside = is_main[flat]
    was_ = [b_.ravel() for b_ in before]
    now = [s_.ravel() for s_ in st]
    border = np.zeros(flat.shape, bool)
    for k in range(8):
        at = np.flatnonzero(was_[k] & inside)
        border[at[~inside[at + offs[k]]]] = True
    heap = [(0.0, int(i)) for i in np.flatnonzero(border)]
    heapq.heapify(heap)
    dist, parent = {}, {}
    waiting = set(np.flatnonzero(cut).tolist())
    reached = []
    while heap and waiting:
        d, i = heapq.heappop(heap)
        if d > dist.get(i, 0.0):
            continue
        piece = int(flat[i])
        if piece in waiting:
            waiting.discard(piece)
            reached.append(i)
        for k in range(8):
            if not was_[k][i]:
                continue
            j = i + offs[k]
            if inside[j]:
                continue
            nd = d + (0.001 if now[k][i] else 1.0 + float(full[i]) + float(full[j]))
            if nd < dist.get(j, 1e18):
                dist[j] = nd
                parent[j] = (i, k)
                heapq.heappush(heap, (nd, j))
    given = 0
    for i in reached:
        while i in parent:
            a_, k = parent.pop(i)
            if not now[k][a_]:
                dr, dc = grid.DIRS[k]
                now[k][a_] = True
                st[grid.DIRS.index((-dr, -dc))].ravel()[i] = True
                given += 1
            i = a_
    return given


if __name__ == "__main__":
    {"fetch": fetch, "build": build}[sys.argv[1]](sys.argv[2])
