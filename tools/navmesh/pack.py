"""One tile's mesh (meshgen's text) as the record the addon reads: zlib of a CBOR array of integer arrays.

  { vx, vz, vy, sizes, idx, near, seams }
  vx, vz   vertex deltas in units of TILE/1024 yards from the tile's south-east corner (world y, world x)
  vy       vertex height deltas in units of 0.4 yards
  sizes    per polygon: corners (3..6), plus 8 when it is water, plus 16 when it is road
  idx      vertex indices of all polygons, one after the other, each as (vertices seen so far - index): 0 is the
           next new vertex
  near     per corner: the polygon over the edge that starts there, as (other - this), 0 for none
  seams    quadruples (polygon, edge, polygon, edge), 0-based: edges that only partly lie on each other

The tile frame: polygons are wound as meshgen wrote them; the addon does not depend on the winding.
"""
import zlib

import terrain

UNIT = terrain.TILE / 1024
HEIGHT = 0.4


def cbor(value, out):
    def head(major, n):
        if n < 24:
            out.append(major << 5 | n)
        elif n < 256:
            out.extend((major << 5 | 24, n))
        elif n < 65536:
            out.append(major << 5 | 25)
            out.extend(n.to_bytes(2, "big"))
        else:
            out.append(major << 5 | 26)
            out.extend(n.to_bytes(4, "big"))
    if isinstance(value, list):
        head(4, len(value))
        for v in value:
            cbor(v, out)
    elif value >= 0:
        head(0, value)
    else:
        head(1, -1 - value)


def deltas(values):
    last, out = 0, []
    for v in values:
        out.append(v - last)
        last = v
    return out


def seen(values):
    high, out = 0, []
    for v in values:
        out.append(high - v)
        if v == high:
            high += 1
    return out


def read_mesh(path):
    verts, polys, links, box = [], [], [], None
    for line in open(path):
        p = line.split()
        if p[0] == "b":
            box = [float(v) for v in p[1:]]
        elif p[0] == "v":
            verts.append(tuple(float(v) for v in p[1:]))
        elif p[0] == "l":
            links.append((int(p[1]), int(p[2]), tuple(float(v) for v in p[3:6]), tuple(float(v) for v in p[6:9])))
        else:
            polys.append((int(p[1]), [int(v) for v in p[2:]]))
    return box, verts, polys, links


def pack(path):
    """-> (record bytes, polygon count, seam count), or (None, 0, 0) for a tile with nothing to walk on."""
    box, verts, polys, links = read_mesh(path)
    number, vertex_of, vx, vz, vy = {}, {}, [], [], []
    kept = []
    for i, (area, idx) in enumerate(polys):
        if not area:
            continue
        number[i] = len(kept)
        mine = []
        for v in idx:
            x, y, z = verts[v]
            q = (round((x - box[0]) / UNIT), round((z - box[1]) / UNIT), round(y / HEIGHT))
            at = vertex_of.get(q)
            if at is None:
                at = vertex_of[q] = len(vx)
                vx.append(q[0])
                vz.append(q[1])
                vy.append(q[2])
            mine.append(at)
        kept.append((area, mine))
    if not kept:
        return None, 0, 0
    near = [[0] * len(idx) for _, idx in kept]
    seams = []

    def edge_of(p, a, b):
        """The edge of polygon p that the stretch a-b (in tile units) lies on best."""
        idx = kept[p][1]
        best, at = None, 0
        for k in range(len(idx)):
            u, v = idx[k], idx[(k + 1) % len(idx)]
            ux, uz, dx, dz = vx[u], vz[u], vx[v] - vx[u], vz[v] - vz[u]
            n = dx * dx + dz * dz or 1
            far = 0.0
            for px, pz in (a, b):
                t = min(1.0, max(0.0, ((px - ux) * dx + (pz - uz) * dz) / n))
                far += (px - ux - t * dx) ** 2 + (pz - uz - t * dz) ** 2
            if best is None or far < best:
                best, at = far, k
        return at

    for i, j, a, b in links:
        if i not in number or j not in number:
            continue
        p, q = number[i], number[j]
        a = ((a[0] - box[0]) / UNIT, (a[2] - box[1]) / UNIT)
        b = ((b[0] - box[0]) / UNIT, (b[2] - box[1]) / UNIT)
        k, m = edge_of(p, a, b), edge_of(q, a, b)
        one = {kept[p][1][k], kept[p][1][(k + 1) % len(near[p])]}
        other = {kept[q][1][m], kept[q][1][(m + 1) % len(near[q])]}
        if one == other and not near[p][k] and not near[q][m]:
            near[p][k], near[q][m] = q - p, p - q
        else:
            seams.extend((p, k, q, m))
    flat = [v for _, idx in kept for v in idx]
    out = bytearray()
    cbor([deltas(vx), deltas(vz), deltas(vy), [len(idx) + {2: 8, 5: 16}.get(area, 0) for area, idx in kept],
          seen(flat), [v for row in near for v in row], seams], out)
    return zlib.compress(bytes(out), 9), len(kept), len(seams) // 4
