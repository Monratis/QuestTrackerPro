"""Build the mesh records of a whole continent: per tile the geometry (export.py), the mesh (meshgen) and the packed
record (pack.py), in parallel. Records land in <cache>/packed/<continent>/<row * 64 + column>.bin; a tile already
there is left out (delete the folder to build again).

Usage: python tools/navmesh/world.py [azeroth|kalimdor ...] [--jobs N]
"""
import json
import multiprocessing
import os
import subprocess
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "navgen"))
import caves
import export
import gates
import grid
import objects
import pack
from extract import extract

MESHGEN = os.path.join(HERE, "meshgen", "target", "release", "meshgen.exe")


def whole(fdid, out):
    """extract() through a file of this process's own: another one may want the same model at the same time."""
    if os.path.exists(out) and os.path.getsize(out) > 0:
        return True
    mine = "%s.%d" % (out, os.getpid())
    if not extract(fdid, mine):
        return False
    try:
        if not os.path.exists(out):
            os.rename(mine, out)          # (never over one already there: somebody may be reading it)
    except OSError:
        pass
    if os.path.exists(mine):
        os.remove(mine)
    return True


def closed_cells(name):
    """The 8 yard cells beside a closed zone border, as a bool grid (made once)."""
    path = os.path.join(grid.CACHE, name, "closed.npy")
    if os.path.exists(path):
        return np.load(path)
    steps = [np.ones((grid.SIZE, grid.SIZE), bool) for _ in grid.DIRS]
    islands, gates.ISLANDS = gates.ISLANDS, {}      # (mesas need no cut: the mesh has their height)
    gates.close(name, steps)
    gates.ISLANDS = islands
    cut = np.zeros((grid.SIZE, grid.SIZE), bool)
    for s in steps:
        cut |= ~s
    np.save(path, cut)
    return cut


state = {}


def start(name, wmos, props):
    export.extract = caves.extract = objects.extract = whole
    state.update(name=name, wmos=wmos, props=props, models={}, extras={}, closed=closed_cells(name))


def one(tile):
    tx, ty = tile
    name = state["name"]
    folder = os.path.join(grid.CACHE, "packed", name)
    out = os.path.join(folder, "%d.bin" % (ty * 64 + tx))
    if os.path.exists(out):
        return tile, None, 0, 0, os.path.getsize(out)
    wmos, props = export.overlapping(tx, ty, state["wmos"], state["props"])
    geo, mesh = out + ".geo", out + ".mesh"
    try:
        data = export.geometry(name, tx, ty, wmos, props, state["models"], state["extras"], state["closed"])
        if data is None:
            record = None
        else:
            with open(geo, "wb") as f:
                f.write(data)
            r = subprocess.run([MESHGEN, geo, mesh], capture_output=True, text=True,
                               env=dict(os.environ, RAYON_NUM_THREADS="2"))
            if r.returncode:
                return tile, r.stderr.strip()[-300:], 0, 0, 0
            record, polys, seams = pack.pack(mesh)
        with open(out + ".part", "wb") as f:
            f.write(record or b"")
        os.replace(out + ".part", out)
        return (tile, None, 0, 0, 0) if record is None else (tile, None, polys, seams, len(record))
    except Exception as e:                      # one bad tile is reported, the rest go on
        return tile, "%s: %s" % (type(e).__name__, e), 0, 0, 0
    finally:
        for path in (geo, mesh):
            if os.path.exists(path):
                os.remove(path)


def main(args):
    broken = []
    jobs = max(1, os.cpu_count() // 2)
    if "--jobs" in args:
        at = args.index("--jobs")
        jobs = int(args[at + 1])
        del args[at:at + 2]
    for name in args or ["azeroth", "kalimdor"]:
        begin = time.time()
        os.makedirs(os.path.join(grid.CACHE, "packed", name), exist_ok=True)
        tiles = [(t["x"], t["y"]) for t in json.load(open(os.path.join(grid.CACHE, name, "tiles.json")))]
        closed_cells(name)
        wmos, props = list(caves.placements(name)), list(objects.prop_placements(name))
        total, polys, failed = 0, 0, []
        with multiprocessing.Pool(jobs, start, (name, wmos, props)) as pool:
            for i, (tile, error, n, seams, size) in enumerate(pool.imap_unordered(one, tiles, 1)):
                total += size
                polys += n
                if error:
                    failed.append((tile, error))
                    print("FAILED", tile, error, flush=True)
                if i % 100 == 0:
                    print(name, i, "/", len(tiles), "%.1f MB" % (total / 1e6), "%.0f s" % (time.time() - begin),
                          flush=True)
        print(name, "done:", len(tiles), "tiles,", polys, "new polygons, %.1f MB," % (total / 1e6),
              len(failed), "failed, %.0f s" % (time.time() - begin), flush=True)
        broken += failed
    if broken:
        sys.exit("%d tiles failed: do not run emit.py" % len(broken))


if __name__ == "__main__":
    main(sys.argv[1:])
