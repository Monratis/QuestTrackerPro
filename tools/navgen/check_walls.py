"""What the buildings change (after build.py): the walk from a hub to every cell, with and without the walls. Lists
the places that have no walk any more or got much longer - each is a door or a bridge closed by mistake, or a real
wall. Also a picture of the walls round a place.

Usage: python tools/navgen/check_walls.py azeroth|kalimdor [x y ...]   (world x, y of places to draw)
"""
import heapq
import os
import sys

import numpy as np
from PIL import Image

import grid

HUBS = {"azeroth": (-9460, 60), "kalimdor": (-456, -2652)}     # Goldshire, The Crossroads


def walk_from(bits, start, jumps=None):
    S = grid.SIZE
    flat = bits.ravel()
    dist = np.full(S * S, np.inf, np.float32)
    moves = [(k, dr * S + dc, grid.CELL * (1.4142 if dr and dc else 1.0)) for k, (dr, dc) in enumerate(grid.DIRS)]
    s = start[0] * S + start[1]
    dist[s] = 0
    heap = [(0.0, s)]
    while heap:
        d, i = heapq.heappop(heap)
        if d > dist[i] + 0.01:
            continue
        for j, ln in (jumps or {}).get(i, ()):
            if d + ln < dist[j] - 0.01:
                dist[j] = d + ln
                heapq.heappush(heap, (d + ln, j))
        b = int(flat[i])
        for k, off, ln in moves:
            if b >> k & 1:
                j = i + off
                nd = d + ln
                if nd < dist[j] - 0.01:
                    dist[j] = nd
                    heapq.heappush(heap, (nd, j))
    return dist.reshape(S, S)


def picture(name, x, y, half=25):
    z = np.load(os.path.join(grid.CACHE, name, "walls.npz"))
    masks = dict(zip(z["cells"].tolist(), z["masks"].tolist()))
    after = np.load(os.path.join(grid.CACHE, name, "steps.npz"))["after"]
    r0, c0 = grid.cell_of(x, y)
    img = np.zeros((2 * half * 8, 2 * half * 8, 3), np.uint8)
    img[:] = (70, 120, 70)
    for i in range(2 * half):
        for j in range(2 * half):
            r, c = r0 - half + i, c0 - half + j
            if not after[r, c]:
                img[i * 8:i * 8 + 8, j * 8:j * 8 + 8] = (40, 40, 40)
            m = masks.get(r * grid.SIZE + c, 0)
            for p in range(64):
                if m >> p & 1:
                    img[i * 8 + p // 8, j * 8 + p % 8] = (240, 240, 240)
    out = os.path.join(grid.CACHE, name, "walls_%d_%d.png" % (x, y))
    Image.fromarray(img).resize((1200, 1200), Image.NEAREST).save(out)
    print(out)


def main(name, places):
    z = np.load(os.path.join(grid.CACHE, name, "steps.npz"))
    for x, y in places:
        picture(name, x, y)
    hub = grid.cell_of(*HUBS[name])
    a, b = walk_from(z["before"], hub), walk_from(z["after"], hub)
    had = np.isfinite(a)
    lost = had & ~np.isfinite(b) & (z["after"] != 0)
    with np.errstate(invalid="ignore"):
        longer = had & np.isfinite(b) & (b > a * 1.3 + 100)
    print(name, "cells walked to before:", int(had.sum()), "no walk now:", int(lost.sum()), "much longer:", int(longer.sum()))
    # The places, as 533-yard tiles with the most such cells.
    for label, what in (("no walk", lost), ("longer", longer)):
        r, c = np.nonzero(what)
        keys, counts = np.unique((r // 64) * 64 + c // 64, return_counts=True)
        for k, n in sorted(zip(keys.tolist(), counts.tolist()), key=lambda t: -t[1])[:8]:
            sel = (r // 64) * 64 + c // 64 == k
            wx, wy = grid.world_of(float(np.median(r[sel])), float(np.median(c[sel])))
            print("  %s: %5d cells round (%d, %d)" % (label, n, wx, wy))


if __name__ == "__main__":
    a = sys.argv[1:]
    main(a[0], [(float(a[i]), float(a[i + 1])) for i in range(1, len(a) - 1, 2)])
