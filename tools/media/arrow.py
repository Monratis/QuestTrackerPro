"""Draws Media/Arrow.tga and Media/ArrowHere.tga: the waypoint arrow (pointing up) and its "you are there" mark.

White and greys only, so SetVertexColor tints them; a dark outline and a soft dark halo keep them readable over snow
and sand. Everything stays inside the inscribed circle: SetRotation turns the texture coordinates, corners get cut.
Run: python tools/media/arrow.py
"""
import os
from PIL import Image, ImageDraw, ImageFilter, ImageChops

OUT = os.path.join(os.path.dirname(__file__), "..", "..", "Media")
SS = 8            # supersampling
SIZE = 128


def scaled(pts, s):
    return [(x * s, y * s) for x, y in pts]


def finish(img, name):
    img = img.resize((SIZE, SIZE), Image.LANCZOS)
    img.save(os.path.join(OUT, name + ".tga"))
    img.save(os.path.join(os.environ.get("PREVIEW", OUT), name + "_preview.png")) if os.environ.get("PREVIEW") else None


def halo(mask, grow, blur, alpha):
    """A soft dark shadow around a shape mask (L)."""
    m = mask.filter(ImageFilter.MaxFilter(grow * 2 + 1)).filter(ImageFilter.GaussianBlur(blur))
    m = m.point(lambda v: int(v * alpha))
    out = Image.new("RGBA", mask.size, (0, 0, 0, 0))
    out.putalpha(m)
    return out


def arrow():
    W = SIZE * SS
    s = SS
    # The shape, on a 128 grid: a navigation arrow with a notched tail.
    tip, rw, notch, lw = (64, 14), (104, 106), (64, 86), (24, 106)
    full = Image.new("L", (W, W), 0)
    ImageDraw.Draw(full).polygon(scaled([tip, rw, notch, lw], s), fill=255)
    # Outline: the shape grown by ~2.5 px, dark.
    outline = full.filter(ImageFilter.MaxFilter(int(2.5 * s) * 2 + 1))
    # Bevel: left half bright, right half shaded (a ridge down the middle), a thin highlight along the left edge.
    left = Image.new("L", (W, W), 0)
    ImageDraw.Draw(left).polygon(scaled([tip, notch, lw], s), fill=255)
    right = Image.new("L", (W, W), 0)
    ImageDraw.Draw(right).polygon(scaled([tip, rw, notch], s), fill=255)
    img = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    img.alpha_composite(halo(full, int(4 * s), 5 * s, 0.55))
    dark = Image.new("RGBA", (W, W), (18, 16, 12, 255))
    img.paste(dark, (0, 0), outline)
    # Vertical shade: lighter at the tip, a touch darker at the tail.
    grad = Image.linear_gradient("L").resize((W, W))  # 0 top -> 255 bottom
    lshade = grad.point(lambda v: 255 - int(v * 0.12))
    rshade = grad.point(lambda v: 178 - int(v * 0.14))
    lface = Image.merge("RGBA", (lshade, lshade, lshade, Image.new("L", (W, W), 255)))
    rface = Image.merge("RGBA", (rshade, rshade, rshade, Image.new("L", (W, W), 255)))
    img.paste(lface, (0, 0), left)
    img.paste(rface, (0, 0), right)
    # A fine inner rim: the shape shrunk, a hair brighter edge on the bright face.
    inner = full.filter(ImageFilter.MinFilter(int(1.5 * s) * 2 + 1))
    rim = ImageChops.subtract(left, inner)
    img.paste(Image.new("RGBA", (W, W), (255, 255, 255, 255)), (0, 0), rim)
    finish(img, "Arrow")


def here():
    W = SIZE * SS
    s = SS
    c = W / 2
    ring = Image.new("L", (W, W), 0)
    d = ImageDraw.Draw(ring)
    r1, r2 = 38 * s, 29 * s
    d.ellipse((c - r1, c - r1, c + r1, c + r1), fill=255)
    d.ellipse((c - r2, c - r2, c + r2, c + r2), fill=0)
    dot = Image.new("L", (W, W), 0)
    r3 = 11 * s
    ImageDraw.Draw(dot).ellipse((c - r3, c - r3, c + r3, c + r3), fill=255)
    shape = ImageChops.lighter(ring, dot)
    outline = shape.filter(ImageFilter.MaxFilter(int(2.5 * s) * 2 + 1))
    img = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    img.alpha_composite(halo(shape, int(4 * s), 5 * s, 0.5))
    img.paste(Image.new("RGBA", (W, W), (18, 16, 12, 255)), (0, 0), outline)
    grad = Image.linear_gradient("L").resize((W, W)).point(lambda v: 255 - int(v * 0.3))
    face = Image.merge("RGBA", (grad, grad, grad, Image.new("L", (W, W), 255)))
    img.paste(face, (0, 0), shape)
    finish(img, "ArrowHere")


if __name__ == "__main__":
    arrow()
    here()
