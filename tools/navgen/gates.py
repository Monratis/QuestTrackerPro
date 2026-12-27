"""Zone borders one cannot walk over: the terrain is low enough there, but the game keeps players out (invisible walls,
mountain ridges with no way down). Pairs of zones (top-level areas, names from the client's AreaTable) whose whole
shared border is closed; a pair not listed stays open (also every zone not known well enough: the zones new in
Forever - Riverglades, Gilneas, Gillijim's Isle - and the sea).

The open ways between these zones (roads, passes, tunnels) are taken from how the classic world is walked:
Elwynn - Westfall / Duskwood / Redridge / Stormwind, Westfall - Duskwood, Duskwood - Stranglethorn / Deadwind,
Redridge - Burning Steppes, Deadwind - Swamp of Sorrows, Swamp - Blasted Lands, Burning Steppes - Searing Gorge
(Blackrock Mountain), Searing Gorge - Badlands / Loch Modan, Loch Modan - Dun Morogh / Wetlands / Badlands,
Wetlands - Arathi, Arathi - Hillsbrad, Hillsbrad - Alterac / Silverpine / Hinterlands, Alterac - Western
Plaguelands, Silverpine - Tirisfal, Tirisfal - Western Plaguelands, Western - Eastern Plaguelands.
Kalimdor: Durotar - Orgrimmar / Barrens, Barrens - Mulgore / Ashenvale / Stonetalon / Dustwallow / Thousand Needles,
Mulgore - Thunder Bluff, Ashenvale - Darkshore / Felwood / Stonetalon / Azshara, Stonetalon - Desolace,
Desolace - Feralas, Feralas - Thousand Needles, Thousand Needles - Tanaris, Tanaris - Un'Goro, Un'Goro - Silithus,
Silithus - Gates of Ahn'Qiraj, Felwood - Winterspring / Moonglade (Timbermaw), Moonglade - Winterspring,
Teldrassil - Darnassus.
"""
import numpy as np

import grid

CLOSED = {
    "azeroth": [
        ("Elwynn Forest", "Burning Steppes"),
        ("Stormwind City", "Westfall"),
        ("Westfall", "Stranglethorn Vale"),
        ("Westfall", "Dun Morogh"),
        ("Westfall", "Burning Steppes"),
        ("Duskwood", "Redridge Mountains"),
        ("Redridge Mountains", "Swamp of Sorrows"),
        ("Redridge Mountains", "Deadwind Pass"),
        ("Deadwind Pass", "Stranglethorn Vale"),
        ("Deadwind Pass", "Blasted Lands"),
        ("Blasted Lands", "Stranglethorn Vale"),
        ("Burning Steppes", "Badlands"),
        ("Searing Gorge", "Dun Morogh"),
        ("Dun Morogh", "Wetlands"),
        ("Badlands", "Wetlands"),
        ("Arathi Highlands", "The Hinterlands"),
        ("Alterac Mountains", "Silverpine Forest"),
        ("Alterac Mountains", "The Hinterlands"),
        ("Alterac Mountains", "Tirisfal Glades"),
        ("Eastern Plaguelands", "Tirisfal Glades"),
        ("Eastern Plaguelands", "The Hinterlands"),
        ("Burning Steppes", "Searing Gorge"),     # through Blackrock Mountain: a hand link
        ("Dun Morogh", "Loch Modan"),             # through the South Gate tunnel: a hand link
        ("Searing Gorge", "Badlands"),
        ("Searing Gorge", "Loch Modan"),          # a locked gate (a key from a quest): not a way for the route
        ("The Hinterlands", "Western Plaguelands"),
    ],
    "kalimdor": [
        ("Ashenvale", "Durotar"),
        ("Ashenvale", "Desolace"),
        ("Ashenvale", "Winterspring"),
        ("Azshara", "Durotar"),
        ("Azshara", "The Barrens"),
        ("Azshara", "Winterspring"),
        ("Darkshore", "Felwood"),
        ("Darkshore", "Moonglade"),
        ("Felwood", "Mount Hyjal"),
        ("Mount Hyjal", "Winterspring"),
        ("Desolace", "Mulgore"),
        ("Dustwallow Marsh", "Tanaris"),
        ("Dustwallow Marsh", "Thousand Needles"),
        ("Feralas", "Mulgore"),
        ("Feralas", "Silithus"),
        ("Mulgore", "Stonetalon Mountains"),
        ("Silithus", "Tanaris"),
        ("Thousand Needles", "Un'Goro Crater"),
        ("The Barrens", "Thousand Needles"),      # the Great Lift: a hand link
        ("Mulgore", "Shen'dralas"),
        ("Felwood", "Winterspring"),              # through Timbermaw Hold: hand links
        ("Felwood", "Moonglade"),
        ("Moonglade", "Winterspring"),
        ("Ashenvale", "Stonetalon Mountains"),    # the Talondeep Path tunnel: a hand link
    ],
}

# Heights of a zone one gets onto only by lift (a mesa): (zone, lowest z of the top); no step joins them to the
# ground round them, hand links (lifts, rope bridges) do.
ISLANDS = {
    "kalimdor": [("Thunder Bluff", 90)],
}

# Zone borders open only at their real way across (a road, a pass, a bridge): circles (x, y, radius in yards) on the
# border; the rest of that border is closed (ridges the terrain alone lets one over). Places from the client's own
# subzones (AreaTable): Blackrock Pass, Thoradin's Wall, The Bulwark, Dun Algaz, The Mor'shan Rampart ...
OPEN_AT = {
    "azeroth": [
        ("Redridge Mountains", "Burning Steppes", [(-8600, -2530, 260)]),          # Blackrock Pass
        ("Elwynn Forest", "Stormwind City", [(-9058, 483, 220)]),                  # the city gate
        ("Loch Modan", "Wetlands", [(-4560, -2760, 300)]),                         # Dun Algaz
        ("Hillsbrad Foothills", "Arathi Highlands", [(-820, -1620, 280)]),         # Thoradin's Wall
        ("Arathi Highlands", "Wetlands", [(-2375, -2460, 250)]),                   # under Thandol Span
        ("Tirisfal Glades", "Western Plaguelands", [(1650, -760, 380)]),           # The Bulwark
        ("Swamp of Sorrows", "Blasted Lands", [(-10667, -2950, 260), (-10817, -3583, 260)]),
        ("Duskwood", "Stranglethorn Vale", [(-11283, -383, 280)]),                 # the road south
        ("Deadwind Pass", "Swamp of Sorrows", [(-10400, -2317, 260)]),
    ],
    "kalimdor": [
        ("Ashenvale", "The Barrens", [(1325, -2242, 300), (1492, -2892, 260)]),     # The Mor'shan Rampart, the east road
        ("Mulgore", "The Barrens", [(-2342, -1525, 280)]),                         # the road in from Camp Taurajo's side
    ],
}


# Ridges inside one zone the terrain alone lets one over: lines (x0, y0, x1, y1) no step crosses. A hand link's
# tunnel goes under them.
RIDGES = {
    "azeroth": [
        (-3900, -2150, -3900, -2580),             # north of Dun Algaz: in by its tunnel from the road's end
        (-3900, -2580, -4400, -2580),
    ],
    "kalimdor": [
        (2350, -3640, 2825, -3640),               # Azshara's west ridge, south of the road through it
    ],
}


def cut_ridges(name, st):
    """Steps across a RIDGES line are taken out of st (changed in place) -> how many."""
    S = grid.SIZE
    gone = 0
    for x0, y0, x1, y1 in RIDGES.get(name) or []:
        side = np.zeros((S, S), bool)
        r0, c0 = grid.cell_of(max(x0, x1), max(y0, y1))
        r1, c1 = grid.cell_of(min(x0, x1), min(y0, y1))
        if x0 == x1:                              # a line west - east: the rows past it, within its columns
            side[r0 + 1:r0 + 3, c0:c1 + 1] = True
        else:                                     # a line north - south: the columns past it, within its rows
            side[r0:r1 + 1, c0 + 1:c0 + 3] = True
        for k, (dr, dc) in enumerate(grid.DIRS):
            rs, cs = slice(max(0, -dr), S - max(0, dr)), slice(max(0, -dc), S - max(0, dc))
            rt, ct = slice(max(0, dr), S - max(0, -dr)), slice(max(0, dc), S - max(0, -dc))
            hit = (side[rs, cs] ^ side[rt, ct]) & st[k][rs, cs]
            gone += int(hit.sum())
            st[k][rs, cs] &= ~hit
    return gone


def zone_ids(name):
    """-> int array of top-level zone ids per cell (0 = none) and {zone name -> [ids]}."""
    import borders
    h, cost, area = grid.load(name)
    z = borders.zone_grid(area)
    names = {}
    for i in np.unique(z):
        names.setdefault(borders.name_of(int(i)), []).append(int(i))
    return z, names


def close(name, st, heights=None):
    """Steps across a closed border are taken out of st (the 8 direction arrays, changed in place)."""
    pairs = CLOSED.get(name) or []
    z, names = zone_ids(name)
    bad = set()
    # Ground in no zone at all (area 0: terrain outside the world the game uses) is a way round every closed border:
    # it joins no zone.
    for i in np.unique(z):
        if i:
            bad.add((0, int(i)))
            bad.add((int(i), 0))
    for a, b in pairs:
        if a not in names or b not in names:
            raise SystemExit("gates.py: no zone called %r or %r on %s" % (a, b, name))
        for i in names[a]:
            for j in names[b]:
                bad.add((i, j))
                bad.add((j, i))
    S = grid.SIZE
    # Borders open only at their circles: every other cell of theirs is closed for that pair.
    allow = np.zeros((S, S), bool)
    only = set()
    for a, b, circles in OPEN_AT.get(name) or []:
        if a not in names or b not in names:
            raise SystemExit("gates.py: no zone called %r or %r on %s" % (a, b, name))
        for i in names[a]:
            for j in names[b]:
                only.add((i, j))
                only.add((j, i))
        for x, y, rad in circles:
            r, c = grid.cell_of(x, y)
            k = int(rad / grid.CELL) + 1
            rr, cc = np.ogrid[r - k:r + k + 1, c - k:c + k + 1]
            disk = (rr - r) ** 2 + (cc - c) ** 2 <= (rad / grid.CELL) ** 2
            allow[r - k:r + k + 1, c - k:c + k + 1] |= disk
    onlyk = np.array(sorted(i * 100000 + j for i, j in only), np.int64)
    isl = np.zeros((S, S), bool)
    if ISLANDS.get(name):
        h = grid.load(name)[0] if heights is None else heights   # (with the decks: a bridge is up there too)
        for zn, zmin in ISLANDS[name]:
            for i in names[zn]:
                isl |= (z == i) & (h > zmin)
    gone = 0
    key = z.astype(np.int64)
    badk = np.array(sorted(i * 100000 + j for i, j in bad), np.int64)
    for k, (dr, dc) in enumerate(grid.DIRS):
        rs = slice(max(0, -dr), S - max(0, dr))
        cs = slice(max(0, -dc), S - max(0, dc))
        rt = slice(max(0, dr), S - max(0, -dr))
        ct = slice(max(0, dc), S - max(0, -dc))
        pair = key[rs, cs] * 100000 + key[rt, ct]
        hit = np.isin(pair, badk) & st[k][rs, cs]
        hit |= (isl[rs, cs] ^ isl[rt, ct]) & st[k][rs, cs]
        if len(onlyk):
            hit |= np.isin(pair, onlyk) & ~(allow[rs, cs] & allow[rt, ct]) & st[k][rs, cs]
        gone += int(hit.sum())
        st[k][rs, cs] &= ~hit
    return gone
