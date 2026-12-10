"""Where the terrain lets one walk from one zone into another: the crossable stretches of each zone border, for a
person to keep (real roads and passes) or drop (mountain ridges behind invisible walls) in gates.py.

Usage: python tools/navgen/borders.py azeroth|kalimdor  -> prints, writes <cache>/<cont>/borders.json
"""
import json
import os
import sys

import numpy as np

import grid

AREAS = json.load(open(os.path.join(grid.CACHE, "areas.json")))
GAP = 6                      # cells: crossings this close are one stretch


def zone_of(area):
    a, seen = str(int(area)), 0
    while a in AREAS and AREAS[a][1] and seen < 10:
        a, seen = str(AREAS[a][1]), seen + 1
    return int(a)


def name_of(zone):
    return AREAS.get(str(zone), ["?"])[0]


def zone_grid(area):
    ids = np.unique(area)
    lut = {int(i): zone_of(i) for i in ids}
    z = np.zeros_like(area)
    for i, v in lut.items():
        z[area == i] = v
    return z


def crossings(name):
    h, cost, area = grid.load(name)
    st = grid.steps(h, cost)
    import gates
    gates.close(name, st)
    zone = zone_grid(area)
    np.save(os.path.join(grid.CACHE, name, "zone.npy"), zone)
    found = {}
    for k, (dr, dc) in enumerate(grid.DIRS[:4]):
        ok = st[k]
        S = grid.SIZE
        rs = slice(max(0, -dr), S - max(0, dr))
        cs = slice(max(0, -dc), S - max(0, dc))
        rt = slice(max(0, dr), S - max(0, -dr))
        ct = slice(max(0, dc), S - max(0, -dc))
        za, zb = zone[rs, cs], zone[rt, ct]
        m = ok[rs, cs] & (za != zb) & (za > 0) & (zb > 0)
        rr, cc = np.nonzero(m)
        rr = rr + rs.start
        cc = cc + cs.start
        for r, c in zip(rr, cc):
            a, b = int(zone[r, c]), int(zone[r + dr, c + dc])
            key = (min(a, b), max(a, b))
            found.setdefault(key, []).append((int(r), int(c)))
    return found


def stretches(cells):
    """Group cells into stretches (cells within GAP of each other)."""
    left = set(cells)
    out = []
    while left:
        start = left.pop()
        group = [start]
        stack = [start]
        while stack:
            r, c = stack.pop()
            near = [p for p in left if abs(p[0] - r) <= GAP and abs(p[1] - c) <= GAP]
            for p in near:
                left.discard(p)
                group.append(p)
                stack.append(p)
        out.append(group)
    return out


def main(name):
    found = crossings(name)
    h, _, _ = grid.load(name)
    report = []
    for (a, b), cells in sorted(found.items(), key=lambda kv: -len(kv[1])):
        for g in stretches(cells):
            rs = np.array([p[0] for p in g])
            cs = np.array([p[1] for p in g])
            r, c = int(rs.mean()), int(cs.mean())
            wx, wy = grid.world_of(r, c)
            report.append({"a": a, "b": b, "an": name_of(a), "bn": name_of(b), "cells": len(g),
                           "x": round(wx), "y": round(wy), "z": round(float(np.nanmean(h[rs, cs])), 1),
                           "len": round(len(g) * grid.CELL)})
    json.dump(report, open(os.path.join(grid.CACHE, name, "borders.json"), "w"), indent=1)
    for e in report:
        print("%-22s | %-22s %4d cells (%5d yd)  at %7d %7d z %6.1f" % (e["an"][:22], e["bn"][:22], e["cells"],
              e["len"], e["x"], e["y"], e["z"]))
    print(len(report), "stretches,", len(found), "zone pairs")


if __name__ == "__main__":
    main(sys.argv[1])
