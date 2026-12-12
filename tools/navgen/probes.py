"""Walks from the hub to places that need decks, gates and doors, on the last build (steps.npz), next to an older
one when given: python tools/navgen/probes.py azeroth|kalimdor [old_steps.npz]"""
import os
import sys

import numpy as np

import check_walls
import grid
import links

PLACES = {
    "azeroth": [("Goldshire inn", -9462, 16), ("Stormwind trade district", -8835, 630), ("Stormwind harbour side", -8600, 990),
                ("Booty Bay", -14300, 530), ("Menethil Harbor", -3740, -760), ("Southshore", -850, -530),
                ("Lakeshire", -9230, -2200), ("Refuge Pointe", -1250, -2525), ("Light's Hope", 2280, -5310),
                ("Brill", 2250, 290)],
    "kalimdor": [("Orgrimmar valley", 1600, -4400), ("Razor Hill", 340, -4700), ("Ratchet", -960, -3750),
                 ("Theramore", -3700, -4400), ("Thunder Bluff", -1280, 70), ("Auberdine", 6500, 500),
                 ("Gadgetzan", -7150, -3780), ("Feathermoon", -4370, 3280), ("Astranaar", 2730, -380)],
}


def near(dist, x, y):
    """The shortest walk to a cell within 6 cells (50 yards) of the place."""
    r, c = grid.cell_of(x, y)
    return float(np.min(dist[r - 6:r + 7, c - 6:c + 7]))


def jumps_of(name, bits):
    """The hand links as extra ways: each end at the nearest walkable cell."""
    out = {}
    for link in links.LINKS.get(name, []):
        ends = []
        for x, y in (link["a"], link["b"]):
            r, c = grid.cell_of(x, y)
            rr, cc = np.nonzero(bits[r - 10:r + 11, c - 10:c + 11])
            if len(rr):
                k = int(np.argmin((rr - 10) ** 2 + (cc - 10) ** 2))
                ends.append((r - 10 + int(rr[k])) * grid.SIZE + c - 10 + int(cc[k]))
        if len(ends) == 2:
            (ax, ay), (bx, by) = link["a"], link["b"]
            yards = link.get("yards") or ((ax - bx) ** 2 + (ay - by) ** 2) ** 0.5 * link.get("factor", 1.2)
            out.setdefault(ends[0], []).append((ends[1], yards))
            out.setdefault(ends[1], []).append((ends[0], yards))
    return out


def walk(name, path):
    bits = np.load(path)["after"]
    return check_walls.walk_from(bits, grid.cell_of(*check_walls.HUBS[name]), jumps_of(name, bits))


def main(name, old=None):
    new = walk(name, os.path.join(grid.CACHE, name, "steps.npz"))
    was = walk(name, old) if old else None
    for label, x, y in PLACES[name]:
        print("  %-26s %7.0f yd%s" % (label, near(new, x, y), "  (before %7.0f)" % near(was, x, y) if old else ""))


if __name__ == "__main__":
    main(*sys.argv[1:])
