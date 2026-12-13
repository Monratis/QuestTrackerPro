"""The level-up screen's textures (our own art): white, alpha-shaped TGAs, tinted in game with SetVertexColor.
Run from the repo root: python -P tools/gen_levelup_art.py
"""
import math
import random

from PIL import Image


def save(name, w, h, alpha):
    img = Image.new("RGBA", (w, h))
    pix = img.load()
    for y in range(h):
        for x in range(w):
            v = max(0.0, min(1.0, alpha((x + 0.5) / w * 2 - 1, (y + 0.5) / h * 2 - 1)))
            pix[x, y] = (255, 255, 255, int(round(v * 255)))
    img.save("Media/%s.tga" % name, format="TGA", rle=False)


def smooth(t):
    t = max(0.0, min(1.0, t))
    return t * t * (3 - 2 * t)


# The ground: solid in the middle, fading out softly to every side.
def soft(x, y):
    return smooth((1 - abs(x)) / 0.22) * smooth((1 - abs(y)) / 0.14)


# A rule that glows in the middle and fades out to both ends.
def line(x, y):
    core = math.exp(-(y / 0.13) ** 2)
    glow = 0.4 * math.exp(-(y / 0.55) ** 2)
    return (core + glow) * smooth(1 - abs(x)) * smooth((1 - abs(y)) / 0.3)


# The portrait's ring (at half the texture's radius) with a halo round it.
def halo(x, y):
    r = math.hypot(x, y)
    ring = smooth(1 - (abs(r - 0.515) - 0.022) / 0.012)
    outer = 0.75 * math.exp(-max(0.0, r - 0.53) / 0.11) if r > 0.5 else 0.0
    return max(ring, outer * smooth((1 - r) / 0.2))


random.seed(7)
RAYS = [(random.uniform(0, math.tau), random.uniform(0.012, 0.045), random.uniform(0.55, 1.0),
         random.uniform(0.35, 1.0)) for _ in range(34)]


# Thin beams of different length out of the middle.
def rays(x, y):
    r, a = math.hypot(x, y), math.atan2(y, x)
    v = 0.0
    for angle, width, length, strength in RAYS:
        d = math.atan2(math.sin(a - angle), math.cos(a - angle))
        if r < length:
            v = max(v, strength * math.exp(-(d / width) ** 2) * (1 - r / length))
    return v * smooth((r - 0.2) / 0.1) * 1.6


save("LuSoft", 256, 256, soft)
save("LuLine", 256, 16, line)
save("LuHalo", 256, 256, halo)
save("LuRays", 256, 256, rays)
print("wrote Media/LuSoft, LuLine, LuHalo, LuRays")
