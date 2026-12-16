"""Draws Media/Shape<Name>.tga: the corner pieces of the shaped cards and bars (Core/Shapes.lua).

One 256x256 atlas per shape. A cell is a top-left corner (the other three are the same cell flipped), 24x24 texels
on a 32 px pitch with the edge pixels repeated around it. Columns: the corner sizes (SIZES). Rows: ROWS - the fill
without an outline, then the fill and the outline for each outline width, so the two never overlap (translucent
colours would double up). A cell stands for (size + width) units square: the offset outline then meets the straight
sides exactly. White only, tinted in game.
Run: python tools/media/shapes.py
"""
import math
import os

from PIL import Image, ImageDraw

OUT = os.path.join(os.path.dirname(__file__), "..", "..", "Media")
CELL, PITCH, PAD, SS = 24, 32, 4, 8
SIZES = [4, 6, 8, 10, 12, 16]
ROWS = [(0, "fill"), (1, "fill"), (1, "ring"), (2, "fill"), (2, "ring"), (3, "fill"), (3, "ring")]


def outer(shape, r, x, y):
    if x < 0 or y < 0:
        return False
    if shape == "Round":
        return x >= r or y >= r or math.hypot(r - x, r - y) <= r
    if shape == "Chamfer":
        return x + y >= r
    if shape == "Scoop":
        return math.hypot(x, y) >= r
    return x >= r or y >= r  # Step


def inner(shape, r, e, x, y):
    if x < e or y < e:
        return False
    if e == 0:
        return outer(shape, r, x, y)
    if shape == "Round":
        ri = r - e
        return x >= r or y >= r or math.hypot(r - x, r - y) <= ri
    if shape == "Chamfer":
        return x + y >= r + e * math.sqrt(2)
    if shape == "Scoop":
        return math.hypot(x, y) >= r + e
    return x >= r + e or y >= r + e


def cell(shape, r, e, part):
    units = r + e
    n = CELL * SS
    mask = Image.new("L", (n, n), 0)
    px = mask.load()
    for j in range(n):
        y = (j + 0.5) / n * units
        for i in range(n):
            x = (i + 0.5) / n * units
            inside = inner(shape, r, e, x, y)
            if part == "fill":
                on = inside
            else:
                on = outer(shape, r, x, y) and not inside
            if on:
                px[i, j] = 255
    return mask.resize((CELL, CELL), Image.BOX)


def atlas(shape):
    alpha = Image.new("L", (256, 256), 0)
    for col, r in enumerate(SIZES):
        for row, (e, part) in enumerate(ROWS):
            a = cell(shape, r, e, part)
            x, y = col * PITCH + PAD, row * PITCH + PAD
            # the edge texels repeated outwards, so filtering at the rim reads the same shape
            alpha.paste(a.resize((CELL + 2 * PAD, CELL + 2 * PAD), Image.NEAREST), (x - PAD, y - PAD))
            for k in range(1, PAD + 1):
                alpha.paste(a.crop((0, 0, CELL, 1)), (x, y - k))
                alpha.paste(a.crop((0, CELL - 1, CELL, CELL)), (x, y + CELL - 1 + k))
            for k in range(1, PAD + 1):
                alpha.paste(alpha.crop((x, y - PAD, x + 1, y + CELL + PAD)), (x - k, y - PAD))
                alpha.paste(alpha.crop((x + CELL - 1, y - PAD, x + CELL, y + CELL + PAD)), (x + CELL - 1 + k, y - PAD))
            alpha.paste(a, (x, y))
    img = Image.new("RGBA", (256, 256), (255, 255, 255, 0))
    img.putalpha(alpha)
    img.save(os.path.join(OUT, "Shape" + shape + ".tga"))


def save(alpha, name):
    img = Image.new("RGBA", alpha.size, (255, 255, 255, 0))
    img.putalpha(alpha)
    img.save(os.path.join(OUT, name + ".tga"))
    print("Media/%s.tga" % name)


def drawn(size, paint):
    big = Image.new("L", (size * SS, size * SS), 0)
    paint(ImageDraw.Draw(big), size * SS / 32.0)
    return big.resize((size, size), Image.LANCZOS)


def poly(points):
    return lambda d, s: d.polygon([(x * s, y * s) for x, y in points], fill=255)


def ring(d, s):
    d.ellipse([3 * s, 3 * s, 29 * s, 29 * s], fill=255)
    d.ellipse([10 * s, 10 * s, 22 * s, 22 * s], fill=0)


def heart(d, s):
    d.ellipse([2 * s, 5 * s, 17 * s, 20 * s], fill=255)
    d.ellipse([15 * s, 5 * s, 30 * s, 20 * s], fill=255)
    d.polygon([(x * s, y * s) for x, y in ((3, 16), (29, 16), (16, 29))], fill=255)


# Bullets and icons (32 px, tinted in game).
GLYPHS = {
    "Ring": ring,
    "Triangle": poly(((16, 3), (30, 28), (2, 28))),
    "Hexagon": poly(((16, 2), (28, 9), (28, 23), (16, 30), (4, 23), (4, 9))),
    "Plus": poly(((12, 3), (20, 3), (20, 12), (29, 12), (29, 20), (20, 20), (20, 29), (12, 29), (12, 20), (3, 20),
                  (3, 12), (12, 12))),
    "Chevron": poly(((8, 3), (26, 16), (8, 29), (8, 21), (15, 16), (8, 11))),
    "Heart": heart,
}
# Item button masks (64 px with a clear rim of 1 px, as masks want).
MASKS = {
    "Round": lambda d, s: d.rounded_rectangle([0.5 * s, 0.5 * s, 31.5 * s, 31.5 * s], radius=8 * s, fill=255),
    "Circle": lambda d, s: d.ellipse([0.5 * s, 0.5 * s, 31.5 * s, 31.5 * s], fill=255),
    "Hex": poly(((16, 0.5), (30.5, 8.5), (30.5, 23.5), (16, 31.5), (1.5, 23.5), (1.5, 8.5))),
}


if __name__ == "__main__":
    for name, paint in GLYPHS.items():
        save(drawn(32, paint), "Glyph" + name)
    for name, paint in MASKS.items():
        save(drawn(64, paint), "Mask" + name)
    # a dotted divider: tiled sideways
    dash = Image.new("L", (8, 8), 0)
    dash.paste(255, (0, 0, 4, 8))
    save(dash, "Dashes")
    for name in ("Round", "Chamfer", "Scoop", "Step"):
        atlas(name)
        print("Media/Shape%s.tga" % name)
