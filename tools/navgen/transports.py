"""The client's ships and zeppelins: their paths (TaxiPathNode.db2, read with db2.py from <cache>/db2) with stops,
and per leg the ride (at SPEED yards a second) and the average wait. The numbers behind Walk.lua's TRANSPORTS (add
60 s to a leg that changes continent: the loading screen).

Usage: python tools/navgen/transports.py   (extract TaxiPathNode.db2 first: wow-cli casc extract-fdid 1000437 ...)
"""
import sys, struct, math, collections
import db2
t = db2.read(r'D:/ai/navcache/db2/TaxiPathNode.db2')
paths = collections.defaultdict(list)
for k, (v, s) in t.items():
    loc = struct.unpack('<3f', v[0].to_bytes(12, 'little'))
    paths[v[2]].append((v[3], loc, v[4], v[5], v[6]))
for pid, nodes in sorted(paths.items()):
    nodes.sort()
    stops = [n for n in nodes if n[4] > 0]
    conts = sorted({n[2] for n in nodes})
    if not stops: continue
    length = 0
    for a, b in zip(nodes, nodes[1:]):
        if a[2] == b[2]:
            length += math.dist(a[1][:2], b[1][:2])
    print('path', pid, 'nodes', len(nodes), 'conts', conts, 'len', round(length),
          'stops', [(n[2], round(n[1][0]), round(n[1][1]), n[4], n[3]) for n in stops])

SPEED = 40.0   # yards a second (ships and zeppelins)
print('---')
for pid, nodes in sorted(paths.items()):
    nodes.sort()
    stops = [i for i, n in enumerate(nodes) if n[4] > 0]
    if len(stops) < 2: continue
    def seg(i, j):
        L = 0; k = i
        while k != j:
            a, b = nodes[k], nodes[(k + 1) % len(nodes)]
            # (a teleport - flag 1 - or the jump back to the start is no flight)
            d = math.dist(a[1][:2], b[1][:2])
            if a[2] == b[2] and not (a[3] & 1) and d < 1500: L += d
            k = (k + 1) % len(nodes)
        return L / SPEED
    rides = [seg(stops[i], stops[(i + 1) % len(stops)]) for i in range(len(stops))]
    cycle = sum(rides) + sum(nodes[s][4] for s in stops)
    for i in range(len(stops)):
        a, b = nodes[stops[i]], nodes[stops[(i + 1) % len(stops)]]
        if a[1] == b[1]: continue
        delay = a[4]
        wait = (cycle - delay) ** 2 / (2 * cycle)
        print(pid, '%d:(%d,%d) -> %d:(%d,%d) ride %d wait %d total %d' % (a[2], a[1][0], a[1][1], b[2], b[1][0], b[1][1], rides[i], wait, rides[i] + wait))
