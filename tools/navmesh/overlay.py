"""The mesh over the game's own minimap picture of the tile, to see whether trees, fences, houses and water lie
where they should: python tools/navmesh/overlay.py azeroth|kalimdor in.mesh out.png [u0 v0 u1 v1]
(u, v: the part of the tile to show, 0..1 from its north-west corner). Red: no mesh there (not walkable)."""
import os
import struct
import sys

from PIL import Image, ImageDraw

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "navgen"))
import extract
import grid
import terrain

SIZE = 1400


def minimap(name, tx, ty):
    wdt = os.path.join(grid.CACHE, name, "map.wdt")
    extract.extract(extract.WDT[name], wdt)
    data = open(wdt, "rb").read()
    for tag, at, n in terrain.chunks(data):
        if tag == "MAID":
            ids = struct.unpack_from("<8I", data, at + (ty * 64 + tx) * 32)
            path = os.path.join(grid.CACHE, name, "minimap_%d_%d.blp" % (tx, ty))
            extract.extract(ids[7], path)
            return Image.open(path).convert("RGB")


def main(name, mesh, out, u0=0, v0=0, u1=1, v1=1):
    u0, v0, u1, v1 = float(u0), float(v0), float(u1), float(v1)
    verts, polys, box = [], [], None
    for line in open(mesh):
        p = line.split()
        if p[0] == "b":
            box = [float(v) for v in p[1:]]
        elif p[0] == "v":
            verts.append(tuple(float(v) for v in p[1:]))
        elif p[1] != "0":
            polys.append((int(p[1]), [int(v) for v in p[2:]]))
    tx, ty = int(round(32 - box[2] / terrain.TILE)), int(round(32 - box[3] / terrain.TILE))
    img = minimap(name, tx, ty)
    w = img.width
    img = img.crop((u0 * w, v0 * w, u1 * w, v1 * w)).resize((SIZE, SIZE), Image.BICUBIC)
    side = box[2] - box[0]
    px = lambda v: (((box[2] - v[0]) / side - u0) / (u1 - u0) * SIZE, ((box[3] - v[2]) / side - v0) / (v1 - v0) * SIZE)
    covered = Image.new("L", (SIZE, SIZE), 0)
    d = ImageDraw.Draw(covered)
    for _, idx in polys:
        d.polygon([px(verts[i]) for i in idx], fill=255)
    red = Image.blend(img, Image.new("RGB", img.size, (230, 30, 30)), 0.45)
    img = Image.composite(img, red, covered)
    d = ImageDraw.Draw(img)
    for area, idx in polys:
        pts = [px(verts[i]) for i in idx]
        d.line(pts + pts[:1], fill=(90, 200, 255) if area == 2 else (255, 255, 120), width=1)
    img.save(out)
    print("tile", tx, ty, "minimap", w)


if __name__ == "__main__":
    main(*sys.argv[1:])
