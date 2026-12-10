"""Build the walking graph of a continent from its grid (grid.py) and write the addon's data file.

The graph (hierarchical: one cluster per ADT tile, 64x64 cells of 8.33 yards):
  * nodes: border crossings between tiles (a run of crossable border cells, split every RUN cells, one node at the
    middle on each side) and the ends of hand links (links.py);
  * edges: across a border (one cell), inside a tile (the shortest walk between two of its nodes, Dijkstra over its
    cells), and the hand links;
  * per tile, 8x8 subcells (66 yards): an anchor cell (the subcell's biggest walkable area, nearest its centre), the
    anchor's area inside the tile, and the walk from the anchor to each node of the tile in the same area (8-yard
    units, 255 = none). A point in game walks straight to its subcell's anchor, then on through the graph.

Output: Nav<Continent>.lua (base64 of a binary blob, see FORMAT at the end) in the addon folder.
Usage: python tools/navgen/build.py azeroth|kalimdor
"""
import base64
import heapq
import math
import os
import struct
import sys
import zlib

import numpy as np

import gates
import grid
import links as hand

N = grid.N
RUN = 24                     # border cells per crossing node at most (200 yards)
SUB = 8                      # subcells per tile side
UNIT = 8.0                   # yards per unit in the 1-byte subcell costs
SQ2 = math.sqrt(2.0)
OUT = os.path.join(os.path.dirname(__file__), "..", "..")
CONT = {"azeroth": 0, "kalimdor": 1}


def tile_steps(cost, st, ty, tx):
    """Walkable steps inside one tile: list of (k, ok[64x64]) for the 8 directions (targets inside the tile)."""
    r0, c0 = ty * N, tx * N
    out = []
    for k, (dr, dc) in enumerate(grid.DIRS):
        ok = st[k][r0:r0 + N, c0:c0 + N].copy()
        if dr < 0: ok[0, :] = False
        if dr > 0: ok[-1, :] = False
        if dc < 0: ok[:, 0] = False
        if dc > 0: ok[:, -1] = False
        out.append(ok)
    return out


def local_components(walk, ts):
    lab = np.zeros((N, N), np.int32)
    cur = 0
    for r in range(N):
        for c in range(N):
            if walk[r, c] and not lab[r, c]:
                cur += 1
                lab[r, c] = cur
                stack = [(r, c)]
                while stack:
                    a, b = stack.pop()
                    for k, (dr, dc) in enumerate(grid.DIRS):
                        if ts[k][a, b]:
                            x, y = a + dr, b + dc
                            if not lab[x, y]:
                                lab[x, y] = cur
                                stack.append((x, y))
    return lab


def dijkstra(src, tc, ts):
    """Walk (yards) from cell src to every cell of the tile."""
    dist = np.full((N, N), np.inf)
    dist[src] = 0.0
    heap = [(0.0, src[0], src[1])]
    while heap:
        d, a, b = heapq.heappop(heap)
        if d > dist[a, b]:
            continue
        ca = tc[a, b]
        for k, (dr, dc) in enumerate(grid.DIRS):
            if ts[k][a, b]:
                x, y = a + dr, b + dc
                nd = d + grid.CELL * (SQ2 if dr and dc else 1.0) * (ca + tc[x, y]) * 0.5
                if nd < dist[x, y]:
                    dist[x, y] = nd
                    heapq.heappush(heap, (nd, x, y))
    return dist


def build(name):
    h, cost, _ = grid.load(name)
    st = grid.steps(h, cost)
    print(name, "steps over closed zone borders taken out:", gates.close(name, st))
    walk = cost > 0
    walk0 = walk
    # Connected areas of the whole continent (a goal in another one has no walk: no search needed), numbered by size.
    glab, gsz = grid.components(h, cost, st)
    # Hand links: each end snapped to walkable ground near it, preferring the big connected areas (not a ledge);
    # the areas a link joins count as one.
    link_ends = []
    par = list(range(len(gsz)))

    def find(a):
        while par[a] != a:
            par[a] = par[par[a]]
            a = par[a]
        return a
    for L in hand.LINKS.get(name, []):
        ends = []
        for wx, wy in (L["a"], L["b"]):
            r, c = grid.cell_of(wx, wy)
            best = None
            for rr in range(r - 10, r + 11):
                for cc in range(c - 10, c + 11):
                    if 0 <= rr < grid.SIZE and 0 <= cc < grid.SIZE and walk0[rr, cc] and glab[rr, cc]:
                        d = (rr - r) ** 2 + (cc - c) ** 2 + (0 if gsz[glab[rr, cc]] >= 200 else 400)
                        if best is None or d < best[0]:
                            best = (d, rr, cc)
            if best is None:
                raise SystemExit("link end not on walkable ground: %s %s %s" % (L["name"], wx, wy))
            ends.append(best[1:])
        link_ends.append((L, ends))
        pa, pb = find(glab[ends[0]]), find(glab[ends[1]])
        if pa != pb:
            par[pa] = pb
    roots = np.array([find(i) for i in range(len(gsz))])
    glab = roots[glab]
    glab[(cost > 0) == False] = 0
    gsz = np.bincount(glab.ravel(), minlength=len(gsz))
    gsz[0] = 0
    rank = np.zeros(len(gsz), np.int64)
    order = np.argsort(-gsz)
    rank[order] = np.arange(len(gsz))
    comp_of = lambda r, c: int(min(65535, rank[glab[r, c]] + 1)) if glab[r, c] else 0
    tiles = sorted({(r // N, c // N) for r, c in zip(*np.nonzero(walk))})
    tileset = set(tiles)
    nodes = []                   # (ty, tx, r, c)
    nodes_of = {t: [] for t in tiles}
    edges = {}                   # node -> {node: yards}

    def node(ty, tx, r, c):
        nodes.append((ty, tx, r, c))
        i = len(nodes) - 1
        nodes_of[(ty, tx)].append(i)
        edges[i] = {}
        return i

    def link(a, b, yards):
        if b not in edges[a] or yards < edges[a][b]:
            edges[a][b] = yards
            edges[b][a] = yards

    # The areas inside each tile (a crossing node belongs to one area on each side).
    labs = {}
    for ty, tx in tiles:
        r0, c0 = ty * N, tx * N
        labs[(ty, tx)] = local_components(walk[r0:r0 + N, c0:c0 + N], tile_steps(cost, st, ty, tx))
    # Border crossings: east and south border of each tile (straight across steps, both ways the same); a run is
    # also cut where the area on either side changes, so every area that touches a crossing gets its own node.
    for ty, tx in tiles:
        for (dty, dtx, k) in ((0, 1, 3), (1, 0, 1)):
            nt = (ty + dty, tx + dtx)
            if nt not in tileset:
                continue
            ok = []
            la, lb = labs[(ty, tx)], labs[nt]
            side = []
            for i in range(N):
                r = ty * N + (N - 1 if dty else i)
                c = tx * N + (N - 1 if dtx else i)
                ok.append(bool(st[k][r, c]))
                side.append((int(la[N - 1, i]), int(lb[0, i])) if dty else (int(la[i, N - 1]), int(lb[i, 0])))
            i = 0
            while i < N:
                if not ok[i]:
                    i += 1
                    continue
                j = i
                while j < N and ok[j] and side[j] == side[i]:
                    j += 1
                # the run [i, j): split into pieces of at most RUN
                pieces = max(1, math.ceil((j - i) / RUN))
                for p in range(pieces):
                    a0 = i + (j - i) * p // pieces
                    a1 = i + (j - i) * (p + 1) // pieces
                    m = (a0 + a1 - 1) // 2
                    if dty:
                        na = node(ty, tx, N - 1, m)
                        nb = node(nt[0], nt[1], 0, m)
                    else:
                        na = node(ty, tx, m, N - 1)
                        nb = node(nt[0], nt[1], m, 0)
                    link(na, nb, grid.CELL)
                i = j
    # Hand links: an end in each tile (snapped to the nearest walkable cell), joined at their cost.
    for L, cells in link_ends:
        ends = []
        for rr, cc in cells:
            if (rr // N, cc // N) not in nodes_of:
                nodes_of[(rr // N, cc // N)] = []
            ends.append(node(rr // N, cc // N, rr % N, cc % N))
        if ends:
            ax, ay = L["a"]
            bx, by = L["b"]
            yards = L.get("yards") or math.hypot(ax - bx, ay - by) * L.get("factor", 1.2)
            link(ends[0], ends[1], yards)
    # Inside each tile: walks between its nodes, and from each subcell anchor.
    tiledata = {}
    for n_done, t in enumerate(sorted(nodes_of)):
        ty, tx = t
        r0, c0 = ty * N, tx * N
        tw = walk[r0:r0 + N, c0:c0 + N]
        tc = cost[r0:r0 + N, c0:c0 + N]
        ts = tile_steps(cost, st, ty, tx)
        lab = labs.get(t)
        if lab is None:
            lab = local_components(tw, ts)
        mine = nodes_of[t]
        dists = [dijkstra((nodes[i][2], nodes[i][3]), tc, ts) for i in mine]
        # Areas renumbered 1..k: only those a node stands in (the others cannot be joined: 0).
        renum = {}
        for i in mine:
            a = int(lab[nodes[i][2], nodes[i][3]])
            if a and a not in renum:
                renum[a] = len(renum) + 1
        for a, i in enumerate(mine):
            for b, j in enumerate(mine):
                if a < b:
                    d = dists[a][nodes[j][2], nodes[j][3]]
                    if np.isfinite(d):
                        link(i, j, float(d))
        subs = []
        s = N // SUB
        for sr in range(SUB):
            for sc in range(SUB):
                blk = lab[sr * s:(sr + 1) * s, sc * s:(sc + 1) * s]
                if not blk.any():
                    subs.append(None)
                    continue
                vals, counts = np.unique(blk[blk > 0], return_counts=True)
                comp = int(vals[np.argmax(counts)])
                rr, cc = np.nonzero(blk == comp)
                k = int(np.argmin((rr - (s - 1) / 2) ** 2 + (cc - (s - 1) / 2) ** 2))
                ar, ac = int(rr[k]), int(cc[k])
                cs = []
                for a, i in enumerate(mine):
                    d = dists[a][sr * s + ar, sc * s + ac]
                    cs.append(255 if not np.isfinite(d) else min(254, int(round(d / UNIT))))
                subs.append((ar, ac, renum.get(comp, 0), cs,
                             comp_of(r0 + sr * s + ar, c0 + sc * s + ac)))
        tiledata[t] = (mine, [comp_of(ty * N + nodes[i][2], tx * N + nodes[i][3]) for i in mine], subs)
        if n_done % 50 == 0:
            print(name, n_done, "/", len(nodes_of), "tiles", flush=True)
    write(name, nodes, edges, tiledata)


def write(name, nodes, edges, tiledata):
    """FORMAT (all little-endian):
    header: 'QTPN', u8 version 2, u8 continent, u16 tile count, u16 node count, u32 edge count
    tiles (sorted by ty*64+tx), each: u16 key (ty*64+tx), u16 first node, u8 node count, u32 offset of its subcells
    nodes, each: u8 r, u8 c (cell in its tile), u16 connected area of the continent, u32 edge offset, u8 edge count
    edges, each: u16 node, u16 yards
    subcells per tile: 64 entries: u8 anchor (r*8+c, 255 = none), u8 area in the tile (0 = joins no node), u16
    connected area of the continent, then one u8 per node of the tile (8-yard units, 255 = not reachable)."""
    order = sorted(tiledata)
    remap = {}
    for t in order:
        for i in tiledata[t][0]:
            remap[i] = len(remap)
    inv = {v: k for k, v in remap.items()}
    edge_blob = bytearray()
    edge_at = {}
    for new in range(len(remap)):
        old = inv[new]
        edge_at[new] = (len(edge_blob) // 4, len(edges[old]))
        for j, yards in sorted(edges[old].items(), key=lambda kv: remap[kv[0]]):
            edge_blob += struct.pack("<HH", remap[j], min(65535, int(round(yards))))
    sub_blob = bytearray()
    tile_blob = bytearray()
    node_blob = bytearray()
    first = 0
    for t in order:
        mine, areas, subs = tiledata[t]
        tile_blob += struct.pack("<HHBI", t[0] * 64 + t[1], first, len(mine), len(sub_blob))
        for s in subs:
            if s is None:
                sub_blob += bytes([255, 0, 0, 0]) + bytes([255] * len(mine))
            else:
                ar, ac, comp, cs, gc = s
                sub_blob += bytes([ar * 8 + ac, comp]) + struct.pack("<H", gc) + bytes(cs)
        for a, i in enumerate(mine):
            e0, ec = edge_at[remap[i]]
            node_blob += struct.pack("<BBHIB", nodes[i][2], nodes[i][3], areas[a], e0, min(255, ec))
        first += len(mine)
    head = b"QTPN" + struct.pack("<BBHHI", 2, CONT[name], len(order), len(remap), len(edge_blob) // 4)
    blob = head + bytes(tile_blob) + bytes(node_blob) + bytes(edge_blob) + bytes(sub_blob)
    open(os.path.join(grid.CACHE, name, "graph.bin"), "wb").write(blob)
    packed = zlib.compress(blob, 9)
    text = base64.b64encode(packed).decode("ascii")
    var = {"azeroth": "EK", "kalimdor": "Kalimdor"}[name]
    path = os.path.normpath(os.path.join(OUT, "Nav%s.lua" % var))
    lines = ["-- Quest Tracker Pro: walking graph of %s, generated by tools/navgen from the game's terrain. Do not edit." % var,
             "local _, ns = ...",
             "ns.NavData = ns.NavData or {}",
             "ns.NavData[%d] = {" % CONT[name]]
    for i in range(0, len(text), 4000):
        lines.append('    "%s",' % text[i:i + 4000])
    lines.append("}")
    open(path, "w", newline="\n").write("\n".join(lines) + "\n")
    print(path, "nodes", len(remap), "edges", len(edge_blob) // 4, "raw", len(blob), "packed", len(packed), "text", len(text))


if __name__ == "__main__":
    build(sys.argv[1])
