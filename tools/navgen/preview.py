"""Debug picture of the ground classes: python tools/navgen/preview.py <continent> <out.png> [x0 y0 x1 y1 tiles]
(default: the whole continent at 1 pixel per 4 cells). Colours: green flat, yellow slope, red steep, light blue
shallow, blue deep, dark blue sea, black hole, grey no terrain."""
import json
import os
import sys

import numpy as np
from PIL import Image

import terrain

CACHE = os.environ.get("NAVGEN_CACHE", r"D:\ai\navcache")
COLORS = np.array([
    (60, 60, 60), (70, 160, 70), (200, 190, 60), (120, 190, 230), (40, 100, 200),
    (15, 30, 90), (200, 50, 40), (0, 0, 0), (230, 120, 0),
], np.uint8)


def main(name, out, box=None):
    folder = os.path.join(CACHE, name)
    tiles = json.load(open(os.path.join(folder, "tiles.json")))
    x0, y0, x1, y1 = box or (min(t["x"] for t in tiles), min(t["y"] for t in tiles),
                             max(t["x"] for t in tiles) + 1, max(t["y"] for t in tiles) + 1)
    step = 4 if box is None else 1
    n = terrain.CELLS // step
    img = np.zeros(((y1 - y0) * n, (x1 - x0) * n, 3), np.uint8)
    img[:] = COLORS[0]
    for t in tiles:
        if not (x0 <= t["x"] < x1 and y0 <= t["y"] < y1):
            continue
        path = os.path.join(folder, "%d_%d.adt" % (t["x"], t["y"]))
        if not os.path.exists(path):
            continue
        c, _, _ = terrain.read_adt(path)
        c = c[::step, ::step]
        oy, ox = (t["y"] - y0) * n, (t["x"] - x0) * n
        img[oy:oy + n, ox:ox + n] = COLORS[c]
    Image.fromarray(img).save(out)
    print(out, img.shape)


if __name__ == "__main__":
    a = sys.argv[1:]
    main(a[0], a[1], tuple(int(v) for v in a[2:6]) if len(a) >= 6 else None)
