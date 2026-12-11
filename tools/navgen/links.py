"""Hand links: walks the terrain cannot see (bridges over gorges, tunnels, lifts, gates). World coordinates (x north,
y west, yards), each end on walkable ground near the opening (the build snaps it to the nearest big walkable area
within 80 yards; with "dz", to ground at the given point's own height, however small the area: a bridge to a rise). yards: the walk's length (default: straight * factor, factor 1.2).
Places from the client's own subzones (AreaTable cells: South Gate Pass, Dun Algaz, Blackrock Mountain, The Great Lift,
The Talondeep Path, Thandol Span, Timbermaw Hold, Rut'theran Village, Darnassus); the Thunder Bluff lifts from the
city's WMOs, its bridges from the terrain (the mesa's nearest edge to each rise)."""

LINKS = {
    "azeroth": [
        # Dun Morogh - Loch Modan: the South Gate tunnel
        {"name": "South Gate tunnel", "a": (-5615, -2208), "b": (-5651, -2546), "factor": 1.15},
        # Loch Modan - Wetlands: Dun Algaz (the road through the mountain)
        {"name": "Dun Algaz", "a": (-4646, -2707), "b": (-4282, -2484), "factor": 1.2},
        # Wetlands - Arathi: Thandol Span (over the gorge)
        {"name": "Thandol Span", "a": (-2560, -2450), "b": (-2190, -2470), "factor": 1.05},
        # Stormwind (Dwarven District) - Ironforge (out at its gates): the Deeprun Tram, the ride (about 70 s) as yards
        # run, and the walk through Ironforge
        {"name": "Deeprun Tram", "a": (-8380, 580), "b": (-5079, -796), "yards": 900},
        # Burning Steppes - Searing Gorge: through Blackrock Mountain
        {"name": "Blackrock Mountain", "a": (-7734, -1098), "b": (-7318, -1121), "yards": 750},
    ],
    "kalimdor": [
        # The Barrens - Thousand Needles: the Great Lift (the ride and the wait)
        {"name": "The Great Lift", "a": (-4562, -1875), "b": (-4662, -1833), "yards": 300},
        # Ashenvale - Stonetalon: the Talondeep Path tunnel
        {"name": "Talondeep Path", "a": (1899, -746), "b": (1575, -683), "factor": 1.2},
        # Thunder Bluff: the two lifts up onto the mesa (the ride and the wait) - their top landings are the groups
        # named "elevator" in the city's own WMOs (113782 north-east, 113761 south-west), the bottom the nearest
        # walkable ground below - and the rope bridges from the main mesa to the three rises (ends: the nearest
        # ground of each, from the terrain)
        {"name": "Thunder Bluff lift", "a": (-1054, -38), "b": (-1104, -38), "yards": 150},
        {"name": "Thunder Bluff lift", "a": (-1279, 179), "b": (-1246, 154), "yards": 150},
        {"name": "Thunder Bluff bridge north", "dz": True, "a": (-1083, 217), "b": (-1142, 208), "factor": 1.1},
        {"name": "Thunder Bluff bridge south", "dz": True, "a": (-1083, -200), "b": (-1142, -158), "factor": 1.1},
        {"name": "Thunder Bluff bridge west", "dz": True, "a": (-1362, -104), "b": (-1308, -100), "factor": 1.1},
        # Freewind Post (Thousand Needles): the lift up from the canyon floor - the WMO 112647, its groups "bottom"
        # (the landing below) and "elevator" (the shaft at the mesa's edge) - and the rope bridge between its two mesas
        # (over a gorge 125 yards deep: ends from the terrain)
        {"name": "Freewind Post lift", "dz": True, "a": (-5388, -2504), "b": (-5412, -2462), "yards": 150},
        {"name": "Freewind Post bridge", "dz": True, "a": (-5421, -2404), "b": (-5421, -2288), "factor": 1.1},
        # Timbermaw Hold (Felwood): the tunnel on to Moonglade and to Winterspring (the walk through the hold)
        {"name": "Timbermaw to Moonglade", "a": (6754, -2111), "b": (7075, -2108), "yards": 450},
        {"name": "Timbermaw to Winterspring", "a": (6754, -2111), "b": (6758, -2200), "yards": 600},
        # Rut'theran Village - Darnassus: the portal (and the walk to it)
        {"name": "Rut'theran portal", "a": (8653, 970), "b": (9952, 2419), "yards": 150},
    ],
}
