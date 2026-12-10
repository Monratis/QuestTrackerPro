"""Read a root ADT (terrain heights, holes, water) into a 128x128 grid of ground classes, one cell per terrain quad
(533.33 / 128 = 4.17 yards).

World frame: the one C_Map.GetWorldPosFromMapPos / UnitPosition use - x to the north, y to the west. A chunk's MCNK
position is its north-west corner; rows go south (x falls), columns go east (y falls).

Classes (uint8):
  0 NONE (no terrain), 1 FLAT, 2 SLOPE (walkable, costs more), 3 SHALLOW water (walk), 4 DEEP water (swim),
  5 OCEAN (deep sea water), 6 STEEP (too steep to walk up), 7 HOLE (a gap in the terrain: caves, WMO entrances),
  8 HAZARD (magma, slime)
"""
import struct

import numpy as np

TILE = 1600.0 / 3.0          # yards
CHUNK = TILE / 16.0
QUAD = CHUNK / 8.0
CELLS = 128

NONE, FLAT, SLOPE, SHALLOW, DEEP, OCEAN, STEEP, HOLE, HAZARD = range(9)

# Slope limits (degrees), calibrated against the game later.
SLOPE_EASY = 30.0
SLOPE_MAX = 50.0
SWIM_DEPTH = 1.6             # yards of water above the ground: swimming
SEA_DEPTH = 25.0             # yards: water this deep is open sea (not swum across)
# (liquid types are LiquidType.db2 ids in this client: not told apart; magma and slime are left as water)


def chunks(data, start=0, end=None):
    end = len(data) if end is None else end
    i = start
    while i + 8 <= end:
        tag = data[i:i + 4][::-1].decode("latin1")
        n = struct.unpack_from("<I", data, i + 4)[0]
        yield tag, i + 8, n
        i += 8 + n


def tile_origin(tx, ty):
    """World x (north), y (west) of the tile's north-west corner."""
    return (32 - ty) * TILE, (32 - tx) * TILE


def _triangle_slopes(o, c):
    """o: 9x9 outer heights, c: 8x8 inner (centre) heights of one chunk -> 8x8 max slope (degrees) of each quad's
    four triangles."""
    h = QUAD
    tl, tr, bl, br = o[:-1, :-1], o[:-1, 1:], o[1:, :-1], o[1:, 1:]
    worst = np.zeros((8, 8))
    # Each triangle: the centre and two corners. Gradient from the plane through three points.
    # Local coords: x along columns (east), y along rows (south); corners at (0,0),(h,0),(0,h),(h,h), centre (h/2,h/2).
    tris = [
        ((0, 0), tl, (h, 0), tr),     # north
        ((h, 0), tr, (h, h), br),     # east
        ((h, h), br, (0, h), bl),     # south
        ((0, h), bl, (0, 0), tl),     # west
    ]
    cx, cy = h / 2, h / 2
    for (ax, ay), za, (bx, by), zb in tris:
        # vectors from centre
        ux, uy, uz = ax - cx, ay - cy, za - c
        vx, vy, vz = bx - cx, by - cy, zb - c
        nx = uy * vz - uz * vy
        ny = uz * vx - ux * vz
        nz = ux * vy - uy * vx
        nz = np.abs(nz) + 1e-9
        ang = np.degrees(np.arctan(np.sqrt(nx * nx + ny * ny) / nz))
        worst = np.maximum(worst, ang)
    return worst


def read_adt(path):
    """-> (classes uint8 128x128, heights float32 128x128 (quad centres), area ids uint32 16x16) or None."""
    data = open(path, "rb").read()
    classes = np.zeros((CELLS, CELLS), np.uint8)
    heights = np.zeros((CELLS, CELLS), np.float32)
    areas = np.zeros((16, 16), np.uint32)
    water = np.full((CELLS, CELLS), np.nan, np.float32)
    wtype = np.zeros((CELLS, CELLS), np.int32)
    mh2o = None
    for tag, at, n in chunks(data):
        if tag == "MH2O":
            mh2o = (at, n)
        elif tag == "MCNK":
            flags, ix, iy = struct.unpack_from("<III", data, at)
            area = struct.unpack_from("<I", data, at + 0x34)[0]
            areas[iy, ix] = area
            base = struct.unpack_from("<fff", data, at + 0x68)[2]
            if flags & 0x10000:
                bits = struct.unpack_from("<Q", data, at + 0x14)[0]
                holes = np.array([[(bits >> (r * 8 + c)) & 1 for c in range(8)] for r in range(8)], bool)
            else:
                low = struct.unpack_from("<H", data, at + 0x3C)[0]
                holes = np.array([[(low >> ((r // 2) * 4 + (c // 2))) & 1 for c in range(8)] for r in range(8)], bool)
            mcvt = None
            for stag, sat, sn in chunks(data, at + 128, at + n):
                if stag == "MCVT":
                    mcvt = np.frombuffer(data, "<f4", 145, sat)
            if mcvt is None:
                continue
            o = np.empty((9, 9))
            c = np.empty((8, 8))
            for r in range(17):
                row = mcvt[r // 2 * 17 + (0 if r % 2 == 0 else 9):]
                if r % 2 == 0:
                    o[r // 2] = row[:9]
                else:
                    c[r // 2] = row[:8]
            o += base
            c += base
            slope = _triangle_slopes(o, c)
            cls = np.where(slope >= SLOPE_MAX, STEEP, np.where(slope >= SLOPE_EASY, SLOPE, FLAT)).astype(np.uint8)
            cls[holes] = HOLE
            rs, cs = iy * 8, ix * 8
            classes[rs:rs + 8, cs:cs + 8] = cls
            heights[rs:rs + 8, cs:cs + 8] = c
    if mh2o:
        _water(data, mh2o[0], water, wtype)
        depth = water - heights
        wet = ~np.isnan(water) & (depth > 0.2)
        hazard = np.zeros_like(wet)
        ocean = wet & (depth > SEA_DEPTH)
        deep = wet & (depth > SWIM_DEPTH) & ~ocean & ~hazard
        shallow = wet & ~deep & ~ocean & ~hazard
        land = (classes != HOLE) & (classes != NONE)
        classes[shallow & land & (classes != STEEP)] = SHALLOW
        classes[deep & land] = DEEP
        classes[ocean & land] = OCEAN
        classes[hazard & land] = HAZARD
    return classes, heights, areas


def _water(data, base, water, wtype):
    for k in range(256):
        ofs_inst, layers, _ = struct.unpack_from("<III", data, base + k * 12)
        if not layers or not ofs_inst:
            continue
        iy, ix = k // 16, k % 16
        for l in range(layers):
            p = base + ofs_inst + l * 24
            ltype, lvf, hmin, hmax, xo, yo, w, h, ofs_exist, ofs_vert = struct.unpack_from("<HHffBBBBII", data, p)
            if ltype == 0 or w == 0 or h == 0:
                continue
            exist = None
            if ofs_exist:
                nbytes = (w * h + 7) // 8
                raw = data[base + ofs_exist:base + ofs_exist + nbytes]
                exist = [(raw[b // 8] >> (b % 8)) & 1 for b in range(w * h)]
            # Water level: the top of the layer (its vertex format depends on db2 data we do not read).
            level = None
            for r in range(h):
                for cc in range(w):
                    if exist is not None and not exist[r * w + cc]:
                        continue
                    rr, col = iy * 8 + yo + r, ix * 8 + xo + cc
                    if rr >= CELLS or col >= CELLS:
                        continue
                    if level is not None:
                        lv = float(level[r:r + 2, cc:cc + 2].mean())
                    else:
                        lv = hmax if hmax > hmin else hmin
                    if np.isnan(water[rr, col]) or lv > water[rr, col]:
                        water[rr, col] = lv
                        wtype[rr, col] = ltype
