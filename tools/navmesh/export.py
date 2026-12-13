"""The geometry of one ADT tile (533 yards) with a margin, for the mesh builder: terrain at full resolution, the
collision of the buildings (WMO), of the props placed on the terrain and inside the buildings (M2), and the liquid
surfaces of both.

Frame of the file (Recast's, y up, same handedness as the world): X = world y (west), Y = height, Z = world x (north).
Format: b"QGEO", u32 triangle count, 4 f32 (tile min X, min Z, max X, max Z), count * 9 f32, count * u8 area
(1 ground, 2 water surface).

Usage: python tools/navmesh/export.py azeroth|kalimdor <world x> <world y> <out.geo>
"""
import math
import os
import struct
import sys

import numpy as np

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "navgen"))
import caves
import grid
import objects
import terrain
from extract import extract

MARGIN = 8.0          # yards past the tile, so that neighbouring tiles line up
GROUND, WATER = 1, 2
CLOSED = 4             # ground of a closed zone border: in the way, never walked
ROAD = 5               # ground on a road (tools/navgen/roads.py): its own polygons, cheaper to walk
WADE = 0.8            # yards of water one walks through; deeper is swum, on the surface


def terrain_triangles(path, tx, ty):
    """Full resolution: 9x9 corner and 8x8 centre heights per chunk, four triangles a quad, holes cut."""
    data = open(path, "rb").read()
    ox, oy = terrain.tile_origin(tx, ty)
    out = []
    for tag, at, n in terrain.chunks(data):
        if tag != "MCNK":
            continue
        flags, ix, iy = struct.unpack_from("<III", data, at)
        base = struct.unpack_from("<fff", data, at + 0x68)[2]
        if flags & 0x10000:
            bits = struct.unpack_from("<Q", data, at + 0x14)[0]
            hole = lambda r, c: (bits >> (r * 8 + c)) & 1
        else:
            low = struct.unpack_from("<H", data, at + 0x3C)[0]
            hole = lambda r, c: (low >> ((r // 2) * 4 + c // 2)) & 1
        mcvt = None
        for stag, sat, sn in terrain.chunks(data, at + 128, at + n):
            if stag == "MCVT":
                mcvt = np.frombuffer(data, "<f4", 145, sat) + base
        if mcvt is None:
            continue
        north, west = ox - iy * terrain.CHUNK, oy - ix * terrain.CHUNK
        q = terrain.QUAD
        for r in range(8):
            for c in range(8):
                if hole(r, c):
                    continue
                o = r * 17
                corner = lambda dr, dc: (north - (r + dr) * q, west - (c + dc) * q, mcvt[o + dr * 17 + c + dc])
                nw, ne, sw, se = corner(0, 0), corner(0, 1), corner(1, 0), corner(1, 1)
                mid = (north - (r + .5) * q, west - (c + .5) * q, mcvt[o + 9 + c])
                out.extend([(mid, nw, ne), (mid, ne, se), (mid, se, sw), (mid, sw, nw)])
    tris = np.array(out, np.float64).reshape(-1, 3, 3)
    down = np.cross(tris[:, 1] - tris[:, 0], tris[:, 2] - tris[:, 0])[:, 2] < 0
    tris[down] = tris[down][:, ::-1]
    return tris


def water_of(path):
    """(water level, too deep to wade) per 4 yard quad, or (None, None)."""
    got = terrain.read_adt(path)
    if not got:
        return None, None
    data = open(path, "rb").read()
    water = np.full((terrain.CELLS, terrain.CELLS), np.nan, np.float32)
    kind = np.zeros((terrain.CELLS, terrain.CELLS), np.int32)
    for tag, at, n in terrain.chunks(data):
        if tag == "MH2O":
            terrain._water(data, at, water, kind)
    with np.errstate(invalid="ignore"):
        return water, water - got[1] > WADE


def quads(n0, w0, n1, w1, z):
    """Flat rectangles (arrays of corners and height) as triangles facing up."""
    a, b, d, e = (np.stack([n0, w0, z], 1), np.stack([n0, w1, z], 1), np.stack([n1, w1, z], 1),
                  np.stack([n1, w0, z], 1))
    return upward(np.concatenate([np.stack([a, b, d], 1), np.stack([a, d, e], 1)]))


def upward(tris):
    down = np.cross(tris[:, 1] - tris[:, 0], tris[:, 2] - tris[:, 0])[:, 2] < 0
    tris[down] = tris[down][:, ::-1]
    return tris


def water_triangles(water, deep, tx, ty):
    """The liquid surface where it is deeper than one wades, a flat quad per 4 yard cell."""
    ox, oy = terrain.tile_origin(tx, ty)
    r, c = np.nonzero(deep)
    n0, w0 = ox - r * terrain.QUAD, oy - c * terrain.QUAD
    return quads(n0, w0, n0 - terrain.QUAD, w0 - terrain.QUAD, water[r, c])


def turn(axis, degrees):
    a = math.radians(degrees)
    c, s = math.cos(a), math.sin(a)
    if axis == 0:
        return np.array([[1, 0, 0], [0, c, -s], [0, s, c]])
    return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])


def place(m, pts):
    """objects.to_world with the placement's tilt too (fitted on the 590 tilted WMOs: 0.003 yd median)."""
    return objects.to_world(m, pts @ (turn(1, m["rot"][0]) @ turn(0, m["rot"][2])).T)


def collision(fdid, cache):
    """All the collision triangles of a model (also the low ones: a fence of 1.3 yd stops a walker)."""
    got = cache.get(fdid)
    if got is None:
        got = np.zeros((0, 3, 3), np.float32)
        if os.path.exists(objects.m2_path(fdid)):
            data = open(objects.m2_path(fdid), "rb").read()
            base = 8 if data[:4] == b"MD21" else 0
            ni, oi, nv, ov = struct.unpack_from("<4I", data, base + 216)
            if ni and nv:
                index = np.frombuffer(data, np.uint16, ni, base + oi).astype(np.int64)
                verts = np.frombuffer(data, np.float32, nv * 3, base + ov).reshape(-1, 3)
                tri = index[:ni // 3 * 3].reshape(-1, 3)
                got = verts[tri[(tri < nv).all(axis=1)]]
        cache[fdid] = got
    return got


def wmo_extras(fdid):
    """Of a building: (doodad sets [(first, count)], doodads [(model fdid, pos, quaternion, scale)], liquid
    triangles in the building's own frame)."""
    sets, doodads, models, liquids = [], [], [], []
    if not os.path.exists(objects.root_path(fdid)):
        return sets, doodads, np.zeros((0, 3, 3))
    data = open(objects.root_path(fdid), "rb").read()
    raw = []
    for tag, at, n in caves.chunks(data):
        if tag == "MODS":
            sets = [struct.unpack_from("<II", data, at + k * 32 + 20) for k in range(n // 32)]
        elif tag == "MODI":
            models = struct.unpack_from("<%dI" % (n // 4), data, at)
        elif tag == "MODD":
            raw = [struct.unpack_from("<I3f4ff", data, at + k * 40) for k in range(n // 40)]
    for d in raw:
        i = d[0] & 0xFFFFFF
        doodads.append((models[i] if i < len(models) else 0, np.array(d[1:4]), np.array(d[4:8]), d[8]))
    for g in objects.group_ids(objects.root_path(fdid)):
        if not os.path.exists(objects.root_path(g)):
            continue
        data = open(objects.root_path(g), "rb").read()
        for tag, at, n in caves.chunks(data):
            if tag != "MOGP":
                continue
            for stag, sat, sn in terrain.chunks(data, at + 68, at + n):
                if stag != "MLIQ":
                    continue
                xv, yv, xt, yt = struct.unpack_from("<4I", data, sat)
                cx, cy, _ = struct.unpack_from("<3f", data, sat + 16)
                heights = np.frombuffer(data, "<f4", xv * yv * 2, sat + 30)[1::2].reshape(yv, xv)
                flags = np.frombuffer(data, np.uint8, xt * yt, sat + 30 + xv * yv * 8).reshape(yt, xt)
                j, i = np.nonzero((flags & 0x0F) != 0x0F)
                x0, y0 = cx + i * terrain.QUAD, cy + j * terrain.QUAD
                z = heights[j, i]
                liquids.append(quads(x0, y0, x0 + terrain.QUAD, y0 + terrain.QUAD, z))
    return sets, doodads, np.concatenate(liquids) if liquids else np.zeros((0, 3, 3))


def rotate(q, pts):
    v, w = q[:3], q[3]
    return pts + 2 * np.cross(v, np.cross(v, pts) + w * pts)


def furniture(m, sets, doodads, models):
    """The collision of the doodads of a placed building (its set 0 and the one the placement picks)."""
    out = []
    for k in {0, m["set"]}:
        if k >= len(sets):
            continue
        first, count = sets[k]
        for fdid, pos, quat, scale in doodads[first:first + count]:
            if not fdid:
                continue
            if not os.path.exists(objects.m2_path(fdid)):
                extract(fdid, objects.m2_path(fdid))
            local = collision(fdid, models)
            if len(local):
                out.append(rotate(quat, local.astype(np.float64) * scale) + pos)
    return out


def overlapping(tx, ty, wmos, props):
    """The buildings and props that reach into tile (tx, ty) with its margin."""
    ox, oy = terrain.tile_origin(tx, ty)
    x0, x1, y0, y1 = ox - terrain.TILE - MARGIN, ox + MARGIN, oy - terrain.TILE - MARGIN, oy + MARGIN
    w = [m for m in wmos if not (m["x1"] < x0 or m["x0"] > x1 or m["y1"] < y0 or m["y0"] > y1)]
    p = [m for m in props if x0 - 60 <= 17066.666 - m["pos"][2] <= x1 + 60 and y0 - 60 <= 17066.666 - m["pos"][0] <= y1 + 60]
    return w, p


ROADS = {}


def road_cells(name):
    """The 8 yard cells that are road (roads.npz of tools/navgen/roads.py), loaded once a process."""
    if name not in ROADS:
        ROADS[name] = np.load(os.path.join(grid.CACHE, name, "roads.npz"))["road"]
    return ROADS[name]


def cells_at(cells, tris):
    """Per triangle: the value of the 8 yard cell its middle lies in."""
    mid = tris.mean(axis=1)
    row = np.clip(((32 - mid[:, 0] / terrain.TILE) * grid.N).astype(int), 0, grid.SIZE - 1)
    col = np.clip(((32 - mid[:, 1] / terrain.TILE) * grid.N).astype(int), 0, grid.SIZE - 1)
    return cells[row, col]


def geometry(name, tx, ty, wmos, props, models, extras, closed=None):
    """-> the .geo bytes of tile (tx, ty) from the placements that reach it, or None (nothing there). closed: a bool
    grid of the continent's 8 yard cells (grid.py) whose ground is not walked: the game's closed zone borders."""
    ox, oy = terrain.tile_origin(tx, ty)
    x0, x1, y0, y1 = ox - terrain.TILE - MARGIN, ox + MARGIN, oy - terrain.TILE - MARGIN, oy + MARGIN
    folder = os.path.join(grid.CACHE, name)
    ground, wet, shut, roads = [], [], [], []
    for dx in (-1, 0, 1):
        for dy in (-1, 0, 1):
            path = os.path.join(folder, "%d_%d.adt" % (tx + dx, ty + dy))
            if os.path.exists(path):
                ground.append(terrain_triangles(path, tx + dx, ty + dy))
                water, deep = water_of(path)
                if deep is not None:
                    wet.append(water_triangles(water, deep, tx + dx, ty + dy))
    # (a closed border shuts the land, not the tunnel under it or the bridge over it: those are buildings)
    terrain_parts = len(ground)
    road = road_cells(name)
    for k in range(terrain_parts):
        if closed is not None:
            off = cells_at(closed, ground[k])
            shut.append(ground[k][off])
            ground[k] = ground[k][~off]
        on = cells_at(road, ground[k])
        roads.append(ground[k][on])
        ground[k] = ground[k][~on]
    cache = {}
    for m in wmos:
        local = objects.wmo_triangles(m["fdid"], cache)
        if len(local):
            ground.append(place(m, local))
        if m["fdid"] not in extras:
            extras[m["fdid"]] = wmo_extras(m["fdid"])
        sets, doodads, liquid = extras[m["fdid"]]
        ground.extend(place(m, part) for part in furniture(m, sets, doodads, models))
        if len(liquid):
            wet.append(upward(place(m, liquid)))
    for m in props:
        local = collision(m["fdid"], models)
        if len(local):
            ground.append(place(m, local))
    tris, area = [], []
    for parts, kind in ((ground, GROUND), (wet, WATER), (shut, CLOSED), (roads, ROAD)):
        if not parts:
            continue
        t = np.concatenate(parts)
        kinds = np.full(len(t), kind, np.uint8)
        lo, hi = t.min(axis=1), t.max(axis=1)
        keep = (hi[:, 0] >= x0) & (lo[:, 0] <= x1) & (hi[:, 1] >= y0) & (lo[:, 1] <= y1)
        tris.append(t[keep])
        area.append(kinds[keep])
    if not terrain_parts and not tris:
        return None
    t = np.concatenate(tris)[:, :, [1, 2, 0]].astype("<f4")
    if not len(t):
        return None
    return (b"QGEO" + struct.pack("<I4f", len(t), oy - terrain.TILE, ox - terrain.TILE, oy, ox) + t.tobytes()
            + np.concatenate(area).tobytes())


def main(name, wx, wy, out):
    tx, ty = int(32 - float(wy) / terrain.TILE), int(32 - float(wx) / terrain.TILE)
    wmos, props = overlapping(tx, ty, caves.placements(name), objects.prop_placements(name))
    data = geometry(name, tx, ty, wmos, props, {}, {})
    with open(out, "wb") as f:
        f.write(data)
    print("tile", tx, ty, "triangles", struct.unpack_from("<I", data, 4)[0])


if __name__ == "__main__":
    main(*sys.argv[1:])
