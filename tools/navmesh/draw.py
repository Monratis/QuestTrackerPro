"""A .mesh file of meshgen as a picture, north up: python tools/navmesh/draw.py in.mesh out.png [x y half]
(x, y: world yards of the centre of a part to show; half: its half size)."""
import sys

from PIL import Image, ImageDraw

SIZE = 1400


def main(path, out, x=None, y=None, half=None):
    verts, polys, box = [], [], None
    for line in open(path):
        p = line.split()
        if p[0] == "b":
            box = [float(v) for v in p[1:]]
        elif p[0] == "v":
            verts.append(tuple(float(v) for v in p[1:]))
        else:
            polys.append((int(p[1]), [int(v) for v in p[2:]]))
    # (file frame: X = world y (west), Y = height, Z = world x (north))
    if x is not None:
        cx, cz, h = float(y), float(x), float(half)
    else:
        cx, cz, h = (box[0] + box[2]) / 2, (box[1] + box[3]) / 2, (box[2] - box[0]) / 2
    px = lambda v: ((cx + h - v[0]) / (2 * h) * SIZE, (cz + h - v[2]) / (2 * h) * SIZE)
    lo = min(v[1] for v in verts)
    span = max(1.0, max(v[1] for v in verts) - lo)
    img = Image.new("RGB", (SIZE, SIZE), (30, 30, 30))
    d = ImageDraw.Draw(img)
    polys.sort(key=lambda q: sum(verts[i][1] for i in q[1]) / len(q[1]))
    for area, idx in polys:
        t = (sum(verts[i][1] for i in idx) / len(idx) - lo) / span
        fill = (60, 100, 190) if area == 2 else (int(50 + 150 * t), int(110 + 100 * t), int(60 + 60 * t))
        d.polygon([px(verts[i]) for i in idx], fill=fill, outline=(15, 15, 15))
    img.save(out)


main(*sys.argv[1:])
