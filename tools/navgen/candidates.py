"""Candidate hand links: buildings (WMOs, from the _obj0 files' MODF records) whose footprint touches two big walkable
areas the terrain alone does not join - bridges over gorges, tunnels, gates, lifts. Prints one line per candidate
(world coordinates of the two ends, their heights, the WMO's size) for a person to check and copy into links.py.

Usage: python tools/navgen/candidates.py azeroth|kalimdor [min area cells]
"""
import json
import math
import os
import struct
import sys

import numpy as np

import grid
import terrain

BIG = 1500                  # cells: smaller areas are islands of a mountain top, not worth a link
PAD = 3                     # cells round the WMO's box
MAXGAP = 600                # yards: ends further apart are not one link


def modf(path):
    data = open(path, "rb").read()
    for tag, at, n in terrain.chunks(data):
        if tag == "MODF":
            for i in range(n // 64):
                p = at + i * 64
                name, uid = struct.unpack_from("<II", data, p)
                px, py, pz = struct.unpack_from("<fff", data, p + 8)
                lo = struct.unpack_from("<fff", data, p + 32)
                hi = struct.unpack_from("<fff", data, p + 44)
                flags = struct.unpack_from("<H", data, p + 56)[0]
                yield {
                    "fdid": name, "uid": uid,
                    "x": 17066.666 - pz, "y": 17066.666 - px, "z": py,
                    "x0": 17066.666 - hi[2], "x1": 17066.666 - lo[2],
                    "y0": 17066.666 - hi[0], "y1": 17066.666 - lo[0],
                    "z0": lo[1], "z1": hi[1], "flags": flags,
                }


def main(name, big=BIG):
    folder = os.path.join(grid.CACHE, name)
    h, cost, area = grid.load(name)
    lab = np.load(os.path.join(folder, "lab.npy"))
    sizes = np.bincount(lab.ravel())
    sizes[0] = 0
    tiles = json.load(open(os.path.join(folder, "tiles.json")))
    seen = set()
    out = []
    for t in tiles:
        path = os.path.join(folder, "%d_%d_obj0.adt" % (t["x"], t["y"]))
        if not os.path.exists(path):
            continue
        for w in modf(path):
            if w["uid"] in seen:
                continue
            seen.add(w["uid"])
            r0, c0 = grid.cell_of(w["x1"], w["y1"])
            r1, c1 = grid.cell_of(w["x0"], w["y0"])
            r0, c0 = max(0, r0 - PAD), max(0, c0 - PAD)
            r1, c1 = min(grid.SIZE - 1, r1 + PAD), min(grid.SIZE - 1, c1 + PAD)
            if (r1 - r0) * (c1 - c0) > 200 * 200:
                continue  # (a whole city or a mountain hall: too big to read as one passage)
            blk = lab[r0:r1 + 1, c0:c1 + 1]
            comps = [int(v) for v in np.unique(blk) if v and sizes[v] >= big]
            if len(comps) < 2:
                continue
            for i in range(len(comps)):
                for j in range(i + 1, len(comps)):
                    A, B = comps[i], comps[j]
                    ra, ca = np.nonzero(blk == A)
                    rb, cb = np.nonzero(blk == B)
                    # the nearest pair of cells (in plan), a few samples are enough
                    sa = np.linspace(0, len(ra) - 1, min(len(ra), 300)).astype(int)
                    sb = np.linspace(0, len(rb) - 1, min(len(rb), 300)).astype(int)
                    d = (ra[sa][:, None] - rb[sb][None, :]) ** 2 + (ca[sa][:, None] - cb[sb][None, :]) ** 2
                    k = np.unravel_index(np.argmin(d), d.shape)
                    ia, ib = sa[k[0]], sb[k[1]]
                    ga, gb = (r0 + ra[ia], c0 + ca[ia]), (r0 + rb[ib], c0 + cb[ib])
                    wa, wb = grid.world_of(*ga), grid.world_of(*gb)
                    gap = math.hypot(wa[0] - wb[0], wa[1] - wb[1])
                    if gap > MAXGAP:
                        continue
                    out.append({
                        "fdid": w["fdid"], "a": [round(wa[0]), round(wa[1]), round(float(h[ga]), 1)],
                        "b": [round(wb[0]), round(wb[1]), round(float(h[gb]), 1)],
                        "comps": [A, B], "sizes": [int(sizes[A]), int(sizes[B])], "gap": round(gap),
                        "wmo": [round(w["x1"] - w["x0"]), round(w["y1"] - w["y0"]), round(w["z0"]), round(w["z1"])],
                        "area": int(area[ga]),
                    })
    out.sort(key=lambda c: (-min(c["sizes"]), c["gap"]))
    json.dump(out, open(os.path.join(folder, "candidates.json"), "w"), indent=1)
    for c in out:
        print(c["comps"], c["sizes"], "gap", c["gap"], "a", c["a"], "b", c["b"], "wmo", c["wmo"], "area", c["area"],
              "fdid", c["fdid"])
    print(len(out), "candidates")


if __name__ == "__main__":
    main(sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else BIG)
