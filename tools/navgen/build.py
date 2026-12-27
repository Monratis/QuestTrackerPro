"""Build the walking graph of a continent from its grid (grid.py) and write the addon's data file.

The graph (hierarchical: one cluster per ADT tile, 64x64 cells of 8.33 yards):
  * nodes: border crossings between tiles (a run of crossable border cells, split every RUN cells, one node at the
    middle on each side) and the ends of hand links (links.py);
  * edges: across a border (one cell), inside a tile (the shortest walk between two of its nodes, Dijkstra over its
    cells), and the hand links;
  * per tile, 8x8 subcells (66 yards): an anchor cell (the subcell's biggest walkable area, nearest its centre), the
    anchor's area inside the tile, and the walk from the anchor to each node of the tile in the same area (8-yard
    units, 255 = none). A point in game walks straight to its subcell's anchor, then on through the graph.

Output: Nav<Continent>.lua (base64 of a binary blob, see FORMAT at the end) in the addon's Data folder.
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

import approach
import gates
import grid
import links as hand
import objects

N = grid.N
RUN = 24                     # border cells per crossing node at most (200 yards)
SUB = 8                      # subcells per tile side
UNIT = 8.0                   # yards per unit in the 1-byte subcell costs
SQ2 = math.sqrt(2.0)
OUT = os.path.join(os.path.dirname(__file__), "..", "..", "Data")
CONT = {"azeroth": 0, "kalimdor": 1}


ROAD = 0.6     # a road cell's cost against the same ground off the road (Levelling/Walk.lua ROADS: keep the same)
SHAPE_OFF = 1.5   # cells (12.5 yards): an in-tile walk straying this far from the straight line gets its shape stored
SHAPE_TOL = 0.8   # cells: Douglas-Peucker tolerance of a stored shape
SHAPE_MAX = 12    # points of a stored shape at most
SWIM = 5.0     # a deep water cell's cost (the grid's 2.0 is too cheap: nobody swims a river next to a bridge)
BRIDGE = 8     # cells (66 yards): water at most this wide with a road leading to it on both banks, in a line, is a bridge
CLIMB = 1.0    # yards added per yard of height climbed or gone down (a way round a hill beats one over it)
STEEP = 0.7    # a step steeper than this (35 degrees)...
STEEP_COST = 3.0   # ...costs this many times its length (a slope the grid calls walkable may be a cliff in game)
LINK_DZ = 15   # yards: a "dz" link's end is snapped to ground at about the height of its given point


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


def dijkstra(src, tc, ts, th):
    """Walk (yards) from cell src to every cell of the tile, and each cell's previous cell on it (r*N+c, -1 none)."""
    dist = np.full((N, N), np.inf)
    prev = np.full((N, N), -1, np.int32)
    dist[src] = 0.0
    heap = [(0.0, src[0], src[1])]
    while heap:
        d, a, b = heapq.heappop(heap)
        if d > dist[a, b]:
            continue
        ca, ha = tc[a, b], th[a, b]
        for k, (dr, dc) in enumerate(grid.DIRS):
            if ts[k][a, b]:
                x, y = a + dr, b + dc
                ln = grid.CELL * (SQ2 if dr and dc else 1.0)
                dz = abs(float(th[x, y]) - float(ha))
                step = ln * (ca + tc[x, y]) * 0.5
                if dz > STEEP * ln:
                    step *= STEEP_COST
                nd = d + step + CLIMB * dz
                if nd < dist[x, y]:
                    dist[x, y] = nd
                    prev[x, y] = a * N + b
                    heapq.heappush(heap, (nd, x, y))
    return dist, prev


def _dp(pts, tol):
    """Douglas-Peucker: the points of a polyline that keep it within tol of the original."""
    if len(pts) < 3:
        return list(pts)
    (r0, c0), (r1, c1) = pts[0], pts[-1]
    dr, dc = r1 - r0, c1 - c0
    ln = math.hypot(dr, dc) or 1.0
    best, bi = -1.0, 0
    for i in range(1, len(pts) - 1):
        d = abs((pts[i][0] - r0) * dc - (pts[i][1] - c0) * dr) / ln
        if d > best:
            best, bi = d, i
    if best <= tol:
        return [pts[0], pts[-1]]
    return _dp(pts[:bi + 1], tol)[:-1] + _dp(pts[bi:], tol)


def shape_of(prev, a, b):
    """The inner points (cells of the tile) of the walk from cell a to cell b (prev from a's Dijkstra), or [] when
    it keeps near the straight line."""
    cells = []
    k = b[0] * N + b[1]
    start = a[0] * N + a[1]
    while k != start and k >= 0 and len(cells) < N * N:
        cells.append((k // N, k % N))
        k = int(prev[k // N, k % N])
    cells.append(a)
    cells.reverse()
    (r0, c0), (r1, c1) = cells[0], cells[-1]
    dr, dc = r1 - r0, c1 - c0
    ln = math.hypot(dr, dc) or 1.0
    off = max(abs((r - r0) * dc - (c - c0) * dr) / ln for r, c in cells)
    if off <= SHAPE_OFF:
        return []
    pts = _dp(cells, SHAPE_TOL)[1:-1]
    tol = SHAPE_TOL
    while len(pts) > SHAPE_MAX:
        tol *= 1.5
        pts = _dp(cells, tol)[1:-1]
    return pts


def shifted(a, dr, dc):
    """a moved so that out[r, c] = a[r + dr, c + dc] (False off the edge)."""
    out = np.zeros_like(a)
    n = a.shape[0]
    rs, rt = slice(max(0, -dr), n - max(0, dr)), slice(max(0, dr), n - max(0, -dr))
    cs, ct = slice(max(0, -dc), n - max(0, dc)), slice(max(0, dc), n - max(0, -dc))
    out[rs, cs] = a[rt, ct]
    return out


def build(name):
    h, cost, _ = grid.load(name)
    # Roads (roads.py, from the terrain's textures): cheaper, so the way keeps to them - a road up to 1 / ROAD
    # longer than across country is taken (and walks along roads count a little shorter).
    roads_at = os.path.join(grid.CACHE, name, "roads.npz")
    road = np.zeros(cost.shape, bool)
    bridge = np.zeros(cost.shape, bool)
    deep = cost == np.float32(grid.COST[grid.terrain.DEEP])
    water = deep | (cost == np.float32(grid.COST[grid.terrain.SHALLOW]))
    if os.path.exists(roads_at):
        road = np.load(roads_at)["road"]
        # Bridges: the terrain has the river under them, not the bridge - water in a line between road on both
        # banks (at most BRIDGE cells across) is walked as road.
        # (the bridge's height: halfway between the banks' road, not the river bed below it)
        bridge = np.zeros_like(road)
        h = h.copy()
        land_road = road & ~water
        for dr, dc in ((0, 1), (1, 0), (1, 1), (1, -1)):
            # (each side: the first road on land along the line, and the road going on away from the water past
            # it - a road along the bank is no bridge's end; both sides together at most BRIDGE cells apart)
            reach, bank, steps = [], [], []
            for sg in (1, -1):
                got = np.zeros_like(road)
                hv = np.full(h.shape, np.nan, np.float32)
                kv = np.zeros(h.shape, np.int16)
                still = np.ones_like(road)
                for k in range(1, BRIDGE + 1):
                    sr, sc = sg * k * dr, sg * k * dc
                    hit = still & ~got & shifted(land_road, sr, sc) & shifted(land_road, sr + sg * dr, sc + sg * dc)
                    hv[hit] = shifted(h, sr, sc)[hit]
                    kv[hit] = k
                    got |= hit
                    still &= shifted(water, sr, sc)
                reach.append(got)
                bank.append(hv)
                steps.append(kv)
            new = water & reach[0] & reach[1] & ~bridge & (steps[0] + steps[1] - 1 <= BRIDGE)
            h[new] = ((bank[0] + bank[1]) * 0.5)[new]
            bridge |= new
        road = road | bridge
        print(name, "bridge cells:", int(bridge.sum()))
        cost = np.where(road & water, 1.0, cost).astype(cost.dtype)
    cost = np.where(deep & ~road, SWIM, cost).astype(cost.dtype)
    if road.any():
        cost = np.where(road & (cost > 0), cost * ROAD, cost).astype(cost.dtype)
        print(name, "road cells:", int((road & (cost > 0)).sum()))
    # Bridges, piers and raised streets of the buildings (objects.py): walked at the floor's height.
    h, cost, deck = objects.decks(name, h, cost)
    cost = np.where(deck & road, ROAD, cost).astype(cost.dtype)
    print(name, "deck cells:", int(deck.sum()))
    st = grid.steps(h, cost)
    print(name, "steps at decks taken out, added:", objects.level(name, st, h, cost, deck))
    # Walls the cells' mean heights hide (a cliff a few yards high): checked at the terrain's own resolution. Not
    # between two water cells (swum) nor onto a bridge.
    east, south = grid.steep(name)
    # (nor out of water: the bank under it is the river bed, one swims at the top; nor at a hand link's end: a lift's
    # top or a ramp stays joined to its ledge)
    free = water | bridge | deck
    for L in hand.LINKS.get(name, []):
        for wx, wy in (L["a"], L["b"]):
            r, c = grid.cell_of(wx, wy)
            free[max(0, r - 2):r + 3, max(0, c - 2):c + 3] = True
    east = east & ~free & ~shifted(free, 0, 1)
    south = south & ~free & ~shifted(free, 1, 0)
    before = sum(int(x.sum()) for x in st)
    for k, (dr, dc) in enumerate(grid.DIRS):
        if dr == 0 and dc == 1:
            st[k] &= ~east
        elif dr == 0 and dc == -1:
            st[k] &= ~shifted(east, 0, -1)
        elif dr == 1 and dc == 0:
            st[k] &= ~south
        elif dr == -1 and dc == 0:
            st[k] &= ~shifted(south, -1, 0)
    # (a diagonal step: walled when both ways round its corner cross a wall - its height is checked already)
    wall = {(0, 1): east, (0, -1): shifted(east, 0, -1), (1, 0): south, (-1, 0): shifted(south, -1, 0)}
    for k, (dr, dc) in enumerate(grid.DIRS):
        if dr and dc:
            wh, wv = wall[(0, dc)], wall[(dr, 0)]
            st[k] &= ~((wh | shifted(wv, 0, dc)) & (wv | shifted(wh, dr, 0)))
    print(name, "steps over walls taken out:", before - sum(int(x.sum()) for x in st))
    print(name, "steps over ridges taken out:", gates.cut_ridges(name, st))
    open_ = [s.copy() for s in st]
    print(name, "steps over closed zone borders taken out:", gates.close(name, st, h))
    shut = [a & ~b for a, b in zip(open_, st)]
    before = [s.copy() for s in st]
    print(name, "steps through walls taken out:", objects.block(name, st, free & ~deck))
    print(name, "given back where they cut an area off:", objects.keep_open(name, h, cost, before, st))
    print(name, "spots and cave entrances given a way in, still without:", approach.open_ways(name, h, cost, before, st, shut))
    # (for check_walls.py: the steps with and without the buildings)
    bits = lambda a: sum(s.astype(np.uint8) << k for k, s in enumerate(a))
    np.savez_compressed(os.path.join(grid.CACHE, name, "steps.npz"), before=bits(before), after=bits(st))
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
            # (a link marked "dz": at the height of the given point, any area however small - the end of a bridge on
            # a small rise is not the ground below it; the others prefer the big areas, not a ledge)
            h0 = h[r, c] if L.get("dz") and walk0[r, c] else np.nan
            for rr in range(r - 10, r + 11):
                for cc in range(c - 10, c + 11):
                    if 0 <= rr < grid.SIZE and 0 <= cc < grid.SIZE and walk0[rr, cc] and glab[rr, cc] \
                            and (np.isnan(h0) or abs(h[rr, cc] - h0) <= LINK_DZ):
                        small = 0 if (gsz[glab[rr, cc]] >= 200 or not np.isnan(h0)) else 400
                        d = (rr - r) ** 2 + (cc - c) ** 2 + small
                        if best is None or d < best[0]:
                            best = (d, rr, cc)
            if best is None:
                raise SystemExit("link end not on walkable ground: %s %s %s" % (L["name"], wx, wy))
            ends.append(best[1:])
            print("link %s end (%d, %d): area of %d cells" % (L["name"], wx, wy, gsz[glab[best[1], best[2]]]))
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
                # (and where a road starts or ends on it: a road crossing the border gets a node in its middle)
                rd = bool(road[r, c] or road[r + dty, c + dtx])
                side.append((int(la[N - 1, i]), int(lb[0, i]), rd) if dty else (int(la[i, N - 1]), int(lb[i, 0]), rd))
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
        th = h[r0:r0 + N, c0:c0 + N]
        ts = tile_steps(cost, st, ty, tx)
        lab = labs.get(t)
        if lab is None:
            lab = local_components(tw, ts)
        mine = nodes_of[t]
        assert len(mine) <= 255, ("too many nodes in a tile", t, len(mine))
        runs = [dijkstra((nodes[i][2], nodes[i][3]), tc, ts, th) for i in mine]
        dists = [d for d, _ in runs]
        shapes = []              # (a, b, inner points) per walk between two nodes of the tile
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
                        shapes.append((a, b, shape_of(runs[a][1], (nodes[i][2], nodes[i][3]),
                                                      (nodes[j][2], nodes[j][3]))))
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
        tiledata[t] = (mine, [comp_of(ty * N + nodes[i][2], tx * N + nodes[i][3]) for i in mine], subs, shapes)
        if n_done % 50 == 0:
            print(name, n_done, "/", len(nodes_of), "tiles", flush=True)
    write(name, nodes, edges, tiledata)


def write(name, nodes, edges, tiledata):
    """FORMAT (all little-endian):
    header: 'QTPN', u8 version 3, u8 continent, u16 tile count, u16 node count, u32 edge count
    tiles (sorted by ty*64+tx), each: u16 key (ty*64+tx), u16 first node, u8 node count, u32 offset of its subcells,
    u32 offset of its shapes
    nodes, each: u8 r, u8 c (cell in its tile), u16 connected area of the continent, u32 edge offset, u8 edge count
    edges, each: u16 node, u16 yards
    subcells per tile: 64 entries: u8 anchor (r*8+c, 255 = none), u8 area in the tile (0 = joins no node), u16
    connected area of the continent, then one u8 per node of the tile (8-yard units, 255 = not reachable).
    shapes per tile: u16 count, then each: u8 node a, u8 node b (in the tile, a < b), u8 point count, the points as
    u8 r, u8 c (cells of the tile) from a towards b. Every walk between two nodes of the tile is listed (a walk near
    its straight line with no points), so a step between two nodes of a tile that is not listed is a hand link."""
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
    shape_blob = bytearray()
    tile_blob = bytearray()
    node_blob = bytearray()
    first = 0
    for t in order:
        mine, areas, subs, shapes = tiledata[t]
        tile_blob += struct.pack("<HHBII", t[0] * 64 + t[1], first, len(mine), len(sub_blob), len(shape_blob))
        shape_blob += struct.pack("<H", len(shapes))
        for a, b, pts in shapes:
            shape_blob += bytes([a, b, len(pts)])
            for r, c in pts:
                shape_blob += bytes([r, c])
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
    head = b"QTPN" + struct.pack("<BBHHI", 3, CONT[name], len(order), len(remap), len(edge_blob) // 4)
    blob = head + bytes(tile_blob) + bytes(node_blob) + bytes(edge_blob) + bytes(sub_blob) + bytes(shape_blob)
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
    print(path, "nodes", len(remap), "edges", len(edge_blob) // 4, "shapes", len(shape_blob), "raw", len(blob),
          "packed", len(packed), "text", len(text))


if __name__ == "__main__":
    build(sys.argv[1])
