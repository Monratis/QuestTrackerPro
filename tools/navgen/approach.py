"""The last yards: every cave entrance and every placed NPC or object that no walk reaches gets the cheapest short way
in from the main ground (the ramp of a cave mouth too steep for the slope rule, a doorway a pixel too narrow). Never
through a closed zone border, never up a cliff, never further than REACH."""
import heapq
import math
import os
import re

import numpy as np

import audit
import grid

NEAR = 2            # cells round a spot: as near as the way has to bring one
REACH = 6           # cells (50 yards): a way in is never longer than this from the spot
CLIMB = 12.0        # yards in one step at most, where the terrain rules said no (a ramp, not a cliff)
CAVES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "Data", "CavesData.lua")


def entrances(name):
    """(x, y) of the cave entrances on a continent."""
    cont, out = None, []
    for line in open(CAVES, encoding="utf-8"):
        m = re.match(r"\s*\[(\d)\] = \{", line)
        if m:
            cont = int(m.group(1))
            continue
        m = re.search(r"\be = \{ ([^}]*) \}", line)
        if m and cont == audit.MAP_ID[name]:
            v = [float(t) for t in m.group(1).split(",")]
            out.extend(zip(v[::2], v[1::2]))
    return out


def open_ways(name, h, cost, before, st, shut):
    """before: the steps before the buildings took theirs; shut: bool step arrays never to be given. st is changed
    in place. -> (spots given a way, spots still without one)."""
    z = np.load(os.path.join(grid.CACHE, name, "walls.npz"))
    full = dict(zip(z["cells"].tolist(),
                    np.unpackbits(z["masks"].view(np.uint8).reshape(-1, 8), axis=1).sum(axis=1).tolist()))
    lab, size = grid.components(h, cost, st)
    big = (size >= audit.BIG)[lab]
    targets = entrances(name) + [(s[4], s[5]) for s in audit.spots(name)]
    done, given, failed = set(), 0, 0
    for x, y in targets:
        row, col = grid.cell_of(x, y)
        if (row, col) in done or not (REACH <= row < grid.SIZE - REACH and REACH <= col < grid.SIZE - REACH):
            continue
        done.add((row, col))
        if big[row - NEAR:row + NEAR + 1, col - NEAR:col + NEAR + 1].any():
            continue
        heap = [(0.0, r, c) for r in range(row - NEAR, row + NEAR + 1) for c in range(col - NEAR, col + NEAR + 1)
                if cost[r, c] > 0]
        dist = {(r, c): 0.0 for _, r, c in heap}
        parent, end = {}, None
        heapq.heapify(heap)
        while heap:
            d, r, c = heapq.heappop(heap)
            if d > dist[(r, c)]:
                continue
            if big[r, c]:
                end = (r, c)
                break
            for k, (dr, dc) in enumerate(grid.DIRS):
                rr, cc = r + dr, c + dc
                if max(abs(rr - row), abs(cc - col)) > REACH or not cost[rr, cc] > 0:
                    continue
                if st[k][r, c]:
                    step = 0.001
                elif before[k][r, c]:
                    step = 1.0 + full.get(r * grid.SIZE + c, 0) + full.get(rr * grid.SIZE + cc, 0)
                else:
                    dz = abs(float(h[r, c]) - float(h[rr, cc]))
                    if shut[k][r, c] or not dz <= CLIMB or math.isnan(dz):
                        continue
                    step = 200.0 + 20.0 * dz
                if d + step < dist.get((rr, cc), 1e18):
                    dist[(rr, cc)] = d + step
                    parent[(rr, cc)] = (r, c, k)
                    heapq.heappush(heap, (d + step, rr, cc))
        if end is None:
            failed += 1
            continue
        given += 1
        while end in parent:
            r, c, k = parent.pop(end)
            dr, dc = grid.DIRS[k]
            st[k][r, c] = True
            st[grid.DIRS.index((-dr, -dc))][end] = True
            end = (r, c)
    return given, failed
