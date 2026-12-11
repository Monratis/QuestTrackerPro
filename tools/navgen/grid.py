"""The walking grid of a continent: 8.33-yard cells (64 per tile), each with a height and a ground cost, and the steps
between neighbouring cells that a player can walk (the height change is small enough: under STEP_DZ yards, or a slope
under MAX_SLOPE degrees).

Array layout: [row, col] over the whole continent, row = tileY * 64 + cell row (south is +row), col = tileX * 64 +
cell col (east is +col). World x (north) = (32 - row / 64) * TILE, world y (west) = (32 - col / 64) * TILE.
"""
import json
import math
import os

import numpy as np

import terrain

CACHE = os.environ.get("NAVGEN_CACHE", r"D:\ai\navcache")
N = 64                       # cells per tile side
CELL = terrain.TILE / N      # 8.33 yards
SIZE = 64 * N
MAX_SLOPE = 50.0
STEP_DZ = 1.5
# Ground cost per class (yards walked per yard): None = not walkable.
COST = {
    terrain.FLAT: 1.0, terrain.SLOPE: 1.25, terrain.SHALLOW: 1.2, terrain.DEEP: 2.0, terrain.HOLE: 1.0,
}
# The eight steps: (drow, dcol)
DIRS = [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (-1, 1), (1, -1), (1, 1)]


def world_of(row, col):
    return (32 - row / N) * terrain.TILE, (32 - col / N) * terrain.TILE


def cell_of(wx, wy):
    return int((32 - wx / terrain.TILE) * N), int((32 - wy / terrain.TILE) * N)


def load(name):
    """-> heights float32 [SIZE,SIZE] (nan: no ground), cost float32 (0: not walkable), areas uint32 (per cell)."""
    folder = os.path.join(CACHE, name)
    cached = os.path.join(folder, "grid.npz")
    if os.path.exists(cached):
        z = np.load(cached)
        return z["h"], z["cost"], z["area"]
    tiles = json.load(open(os.path.join(folder, "tiles.json")))
    h = np.full((SIZE, SIZE), np.nan, np.float32)
    cost = np.zeros((SIZE, SIZE), np.float32)
    area = np.zeros((SIZE, SIZE), np.uint32)
    lut = np.zeros(16, np.float32)
    for k, v in COST.items():
        lut[k] = v
    for t in tiles:
        path = os.path.join(folder, "%d_%d.adt" % (t["x"], t["y"]))
        if not os.path.exists(path):
            continue
        cls, hq, ar = terrain.read_adt(path)
        # 2x2 quads -> one cell: the mean height; the cost of the worst walkable quad, unless 3+ quads are not
        # walkable (a cliff, the sea): then not walkable.
        q = cls.reshape(N, 2, N, 2).transpose(0, 2, 1, 3).reshape(N, N, 4)
        # (steepness is judged between cells by their heights - steps() - not per quad: a quad's own triangles
        # are too small and too spiky to tell a walkable hill from a cliff)
        q = np.where(q == terrain.STEEP, terrain.SLOPE, q)
        qc = lut[q]
        bad = (qc == 0).sum(axis=2)
        c = np.where(bad >= 3, 0.0, np.where(qc > 0, qc, 0).max(axis=2))
        hh = hq.reshape(N, 2, N, 2).mean(axis=(1, 3))
        r0, c0 = t["y"] * N, t["x"] * N
        h[r0:r0 + N, c0:c0 + N] = hh
        cost[r0:r0 + N, c0:c0 + N] = c
        area[r0:r0 + N, c0:c0 + N] = np.repeat(np.repeat(ar, 4, axis=0), 4, axis=1)
    np.savez_compressed(cached, h=h, cost=cost, area=area)
    return h, cost, area


QUAD_SLOPE = 52.0   # degrees between two neighbouring terrain quads (4.17 yards): steeper is a wall in game


def steep(name):
    """The steps between cells that cross a wall at the terrain's own resolution (cell heights are means of 2x2
    quads: a cliff a few yards high hides in them). -> (east, south) bool [SIZE,SIZE]: the step from [r,c] to
    [r,c+1] / [r+1,c] climbs a wall in both of its two lanes of quads. Holes (cave and building entrances) are no
    walls."""
    folder = os.path.join(CACHE, name)
    cached = os.path.join(folder, "steep.npz")
    if os.path.exists(cached):
        z = np.load(cached)
        if "slope" in z and float(z["slope"]) == QUAD_SLOPE:
            return z["east"], z["south"]
    tiles = json.load(open(os.path.join(folder, "tiles.json")))
    Q = SIZE * 2
    hq = np.full((Q, Q), np.nan, np.float32)
    for t in tiles:
        path = os.path.join(folder, "%d_%d.adt" % (t["x"], t["y"]))
        if not os.path.exists(path):
            continue
        cls, hh, _ = terrain.read_adt(path)
        hh = hh.astype(np.float32).copy()
        hh[(cls == terrain.HOLE) | (cls == terrain.NONE)] = np.nan
        r0, c0 = t["y"] * 2 * N, t["x"] * 2 * N
        hq[r0:r0 + 2 * N, c0:c0 + 2 * N] = hh
    lim = math.tan(math.radians(QUAD_SLOPE)) * terrain.QUAD
    with np.errstate(invalid="ignore"):
        we = np.abs(hq[:, 1:] - hq[:, :-1]) > lim      # [q, j]: between quad columns j and j+1
        ws = np.abs(hq[1:, :] - hq[:-1, :]) > lim      # [i, q]: between quad rows i and i+1
    we = np.concatenate([we, np.zeros((Q, 1), bool)], axis=1)
    ws = np.concatenate([ws, np.zeros((1, Q), bool)], axis=0)
    # east step of cell column c: quad transitions 2c, 2c+1, 2c+2 in lanes 2r and 2r+1
    lane = we[:, 0::2] | we[:, 1::2] | np.concatenate([we[:, 2::2], np.zeros((Q, 1), bool)], axis=1)
    east = lane[0::2, :] & lane[1::2, :]
    lane = ws[0::2, :] | ws[1::2, :] | np.concatenate([ws[2::2, :], np.zeros((1, Q), bool)], axis=0)
    south = lane[:, 0::2] & lane[:, 1::2]
    np.savez_compressed(cached, east=east, south=south, slope=np.float32(QUAD_SLOPE))
    return east, south


def steps(h, cost):
    """-> list of 8 bool arrays: may one walk from [r,c] to [r+dr,c+dc] (both ways)."""
    out = []
    walk = cost > 0
    for dr, dc in DIRS:
        dist = CELL * math.hypot(dr, dc)
        lim = max(STEP_DZ, math.tan(math.radians(MAX_SLOPE)) * dist)
        ok = np.zeros_like(walk)
        rs = slice(max(0, -dr), SIZE - max(0, dr))
        cs = slice(max(0, -dc), SIZE - max(0, dc))
        rt = slice(max(0, dr), SIZE - max(0, -dr))
        ct = slice(max(0, dc), SIZE - max(0, -dc))
        dz = np.abs(h[rs, cs] - h[rt, ct])
        ok[rs, cs] = walk[rs, cs] & walk[rt, ct] & (dz < lim)
        if dr and dc:
            # (a diagonal step needs both side cells walkable: no cutting corners of cliffs)
            ok[rs, cs] &= walk[rs, ct] & walk[rt, cs]
        out.append(ok)
    return out


def components(h, cost, st):
    """Connected areas of walkable cells (over the walkable steps): int32 labels, 0 = not walkable; and their sizes."""
    lab = np.zeros(SIZE * SIZE, np.int32)
    okf = [s.ravel() for s in st]
    offs = [dr * SIZE + dc for dr, dc in DIRS]
    walk = np.flatnonzero((cost > 0).ravel())
    sizes = [0]
    cur = 0
    for start in walk:
        if lab[start]:
            continue
        cur += 1
        lab[start] = cur
        stack = [start]
        n = 0
        while stack:
            i = stack.pop()
            n += 1
            for k in range(8):
                if okf[k][i]:
                    j = i + offs[k]
                    if not lab[j]:
                        lab[j] = cur
                        stack.append(j)
        sizes.append(n)
    return lab.reshape(SIZE, SIZE), np.array(sizes)
