"""Roads of a continent from the terrain's own textures: the _tex0 ADT files (their MDID diffuse textures and each
chunk's MCLY/MCAL alpha layers) give, per 8.33-yard grid cell, how much of each texture covers it. A road is a texture
that lies in long, narrow strips (most of its cover gone after an erosion by about a road's half width); the cells it
covers become road cells, cheaper to walk (build.py: the path keeps to them).

No texture names are needed (the client's file names are not in the local listfile): the shape tells.

Usage: python tools/navgen/roads.py fetch azeroth|kalimdor     (the _tex0 files into the cache; once)
       python tools/navgen/roads.py build azeroth|kalimdor     (-> <cache>/<continent>/roads.npz, previews)
"""
import json
import os
import struct
import sys

import numpy as np

import grid
from extract import extract

N = grid.N


def tiles_of(name):
    folder = os.path.join(grid.CACHE, name)
    data = open(os.path.join(folder, name + ".wdt"), "rb").read()
    out = []
    i = 0
    while i + 8 <= len(data):
        tag = data[i:i + 4][::-1].decode("latin1")
        n = struct.unpack_from("<I", data, i + 4)[0]
        if tag == "MAID":
            for k in range(4096):
                vals = struct.unpack_from("<8I", data, i + 8 + k * 32)
                if vals[0] and vals[3]:
                    out.append({"x": k % 64, "y": k // 64, "tex0": vals[3]})
        i += 8 + n
    return out


def fetch(name):
    folder = os.path.join(grid.CACHE, name)
    tiles = tiles_of(name)
    bad = 0
    for k, t in enumerate(tiles):
        out = os.path.join(folder, "%d_%d_tex0.adt" % (t["x"], t["y"]))
        if not extract(t["tex0"], out):
            bad += 1
        if k % 100 == 0:
            print(name, k, "/", len(tiles), flush=True)
    print(name, "tex0 files:", len(tiles) - bad, "failed:", bad)


# ---------------------------------------------------------------------------
# Reading a _tex0 file: per texture (file id), its weight over the tile at RES x RES
# ---------------------------------------------------------------------------
RES = 256                 # pixels a tile side (2.08 yards each) for the shape test
ERODE = 3                 # pixels: a strip narrower than 2 * ERODE + 1 pixels (~15 yards) is gone after erosion
ROAD_SHARE = 0.12         # a texture with at most this share of its cover left after erosion: lies in strips
MIN_COVER = 1500          # pixels over the continent: smaller textures are decals, not roads
CELL_ROAD = 0.2           # a grid cell this much covered by road textures is a road cell (then widened by a cell)
MASK = 0.3                # a pixel this much of a texture is covered by it (roads are often blended thin)
STRIP_SHARE = 0.5         # of a road texture's cover in long narrow parts (not blobs, not a net of thin lines)
# Roads the two tests above miss (painted also in patches or cracks: the Durotar road among them), picked by eye from
# the textures that came close. Only their long parts count (LONG cells across), which leaves the patches out.
EXTRA = {186975, 186994, 187000, 187035, 188729, 188854, 304640}
LONG = 20


def _chunks(data, start=0, end=None):
    i = start
    end = len(data) if end is None else end
    while i + 8 <= end:
        tag = data[i:i + 4][::-1].decode("latin1")
        n = struct.unpack_from("<I", data, i + 4)[0]
        yield tag, i + 8, n
        i += 8 + n


def _alpha_rle(data, at):
    out = bytearray()
    p = at
    while len(out) < 4096:
        b = data[p]
        p += 1
        cnt = b & 0x7f
        if b & 0x80:
            out += bytes([data[p]]) * cnt
            p += 1
        else:
            out += data[p:p + cnt]
            p += cnt
    return np.frombuffer(bytes(out[:4096]), np.uint8).reshape(64, 64)


def tex_weights(path):
    """-> { fdid: float32 [1024, 1024] } (the share of each texture per alpha pixel), {} when unreadable."""
    data = open(path, "rb").read()
    mdid = []
    weights = {}
    ci = 0
    for tag, at, n in _chunks(data):
        if tag == "MDID":
            mdid = list(struct.unpack_from("<%dI" % (n // 4), data, at))
        elif tag == "MCNK":
            iy, ix = divmod(ci, 16)
            ci += 1
            layers, mcal = [], None
            for t2, a2, n2 in _chunks(data, at, at + n):
                if t2 == "MCLY":
                    for k in range(n2 // 16):
                        tid, fl, off, _ = struct.unpack_from("<IIII", data, a2 + k * 16)
                        layers.append((tid, fl, off))
                elif t2 == "MCAL":
                    mcal = a2
            if not layers:
                continue
            alphas = [None]
            for tid, fl, off in layers[1:]:
                if fl & 0x200:
                    a = _alpha_rle(data, mcal + off)
                else:
                    a = np.frombuffer(data[mcal + off:mcal + off + 4096], np.uint8).reshape(64, 64)
                alphas.append(a.astype(np.float32) / 255)
            rest = np.ones((64, 64), np.float32)
            w = [None] * len(layers)
            for li in range(len(layers) - 1, 0, -1):
                w[li] = alphas[li] * rest
                rest = rest * (1 - alphas[li])
            w[0] = rest
            for li, (tid, _, _) in enumerate(layers):
                fd = mdid[tid] if tid < len(mdid) else -1
                W = weights.get(fd)
                if W is None:
                    W = np.zeros((1024, 1024), np.float32)
                    weights[fd] = W
                W[iy * 64:(iy + 1) * 64, ix * 64:(ix + 1) * 64] += w[li]
    return weights


def _erode(mask, r):
    """Square erosion of a bool array by r pixels (numpy only)."""
    out = mask.copy()
    for axis in (0, 1):
        acc = out.copy()
        for k in range(1, r + 1):
            acc &= np.roll(out, k, axis) & np.roll(out, -k, axis)
        out = acc
    return out


def _components(mask):
    """Connected parts (4-neighbours) of a bool array: int labels (-1 outside), by min-label flooding with pointer
    jumping (numpy only)."""
    h, w = mask.shape
    lab = np.where(mask, np.arange(h * w).reshape(h, w), h * w)
    big = h * w
    while True:
        m = lab.copy()
        m[1:, :] = np.minimum(m[1:, :], lab[:-1, :])
        m[:-1, :] = np.minimum(m[:-1, :], lab[1:, :])
        m[:, 1:] = np.minimum(m[:, 1:], lab[:, :-1])
        m[:, :-1] = np.minimum(m[:, :-1], lab[:, 1:])
        m = np.where(mask, m, big)
        # (pointer jumping: a label takes its label's label)
        flat = m.ravel()
        ok = flat < big
        flat2 = flat.copy()
        flat2[ok] = np.minimum(flat[ok], flat[flat[ok]])
        m = flat2.reshape(h, w)
        if np.array_equal(m, lab):
            break
        lab = m
    return np.where(mask, lab, -1)


ROAD_DIAG = 60            # pixels (125 yards): a road part is long...
ROAD_WIDTH = 12           # ...and narrow: its area / its length (the box's diagonal) at most this many pixels


def _road_area(mask):
    """Pixels of the mask in parts that are long and narrow (roads), not blobs or nets."""
    lab = _components(mask)
    ids = lab[lab >= 0]
    if ids.size == 0:
        return 0
    uniq, inv = np.unique(ids, return_inverse=True)
    area = np.bincount(inv)
    rr, cc = np.nonzero(lab >= 0)
    r0 = np.full(len(uniq), 1 << 30)
    r1 = np.full(len(uniq), -1)
    c0 = np.full(len(uniq), 1 << 30)
    c1 = np.full(len(uniq), -1)
    np.minimum.at(r0, inv, rr)
    np.maximum.at(r1, inv, rr)
    np.minimum.at(c0, inv, cc)
    np.maximum.at(c1, inv, cc)
    diag = np.hypot(r1 - r0 + 1, c1 - c0 + 1)
    roadish = (diag >= ROAD_DIAG) & (area <= diag * ROAD_WIDTH)
    return int(area[roadish].sum())


def _long(mask):
    """The parts of a cell mask (joined also corner to corner) at least LONG cells across."""
    wide = mask | np.roll(mask, 1, 0) | np.roll(mask, 1, 1)
    lab = _components(wide)
    rr, cc = np.nonzero(wide)
    uniq, inv = np.unique(lab[rr, cc], return_inverse=True)
    lo = [np.full(len(uniq), 1 << 30), np.full(len(uniq), 1 << 30)]
    hi = [np.full(len(uniq), -1), np.full(len(uniq), -1)]
    for k, v in enumerate((rr, cc)):
        np.minimum.at(lo[k], inv, v)
        np.maximum.at(hi[k], inv, v)
    keep = np.hypot(hi[0] - lo[0], hi[1] - lo[1]) >= LONG
    out = np.zeros_like(mask)
    out[rr[keep[inv]], cc[keep[inv]]] = True
    return out & mask


def _down(W, size):
    f = W.shape[0] // size
    return W.reshape(size, f, size, f).mean(axis=(1, 3))


def build(name):
    folder = os.path.join(grid.CACHE, name)
    tiles = tiles_of(name)
    cover, core = {}, {}       # fdid -> pixels covered (> MASK), pixels left after erosion
    strips = {}                 # fdid -> pixels in long narrow parts
    cells = {}                  # (tx, ty) -> { fdid: float32 [64, 64] }
    for k, t in enumerate(tiles):
        path = os.path.join(folder, "%d_%d_tex0.adt" % (t["x"], t["y"]))
        if not os.path.exists(path):
            continue
        try:
            W = tex_weights(path)
        except Exception as e:  # (a broken file: that tile without roads)
            print("unreadable", path, e)
            continue
        mine = {}
        for fd, w in W.items():
            m = _down(w, RES) > MASK
            n = int(m.sum())
            if n:
                cover[fd] = cover.get(fd, 0) + n
                core[fd] = core.get(fd, 0) + int(_erode(m, ERODE).sum())
                if n >= 200:
                    strips[fd] = strips.get(fd, 0) + _road_area(m)
            mine[fd] = _down(w, N).astype(np.float32)
        cells[(t["x"], t["y"])] = mine
        if k % 100 == 0:
            print(name, "textures", k, "/", len(tiles), flush=True)
    roads = sorted(fd for fd in cover if fd not in EXTRA and cover[fd] >= MIN_COVER and core[fd] <= cover[fd] * ROAD_SHARE
                   and strips.get(fd, 0) >= cover[fd] * STRIP_SHARE)
    print(name, "road textures:", len(roads), "of", len(cover))
    for fd in sorted(cover, key=lambda f: -cover[f])[:60]:
        print("  %s %d cover %d core %.3f strips %.3f" % ("ROAD" if fd in roads else "    ", fd, cover[fd],
              core[fd] / cover[fd], strips.get(fd, 0) / cover[fd]))
    road = np.zeros((grid.SIZE, grid.SIZE), np.float32)
    rs = set(roads)
    for (tx, ty), mine in cells.items():
        acc = np.zeros((N, N), np.float32)
        for fd, w in mine.items():
            if fd in rs:
                acc += w
        road[ty * N:(ty + 1) * N, tx * N:(tx + 1) * N] = acc
    mask = road >= CELL_ROAD
    extra = np.zeros((grid.SIZE, grid.SIZE), np.float32)
    for (tx, ty), mine in cells.items():
        for fd, w in mine.items():
            if fd in EXTRA:
                extra[ty * N:(ty + 1) * N, tx * N:(tx + 1) * N] += w
    mask |= _long(extra >= CELL_ROAD)
    # (widened by a cell: a thin road's cells join up; the walk keeps to the band along it)
    wide = mask.copy()
    for dr, dc in grid.DIRS:
        wide |= np.roll(np.roll(mask, dr, 0), dc, 1)
    mask = wide
    np.savez_compressed(os.path.join(folder, "roads.npz"), road=mask, textures=np.array(roads))
    print(name, "road cells:", int(mask.sum()))
    return mask, roads


if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "build":
        for n in sys.argv[2:]:
            build(n)
    if len(sys.argv) >= 3 and sys.argv[1] == "fetch":
        for n in sys.argv[2:]:
            fetch(n)
