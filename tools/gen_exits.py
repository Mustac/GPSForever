"""Zone crossings from Shortest Path Forever's walking graph: every walkable edge whose ends lie in
different zones, grouped per zone pair. An exit is two points (one in each zone) and the walk between."""
import math
from collections import defaultdict

REVERSE_NEAR = 100
GROUP = 300        # yards: crossings of one zone pair closer than this are one exit
CONTINENTS = (1414, 1415, 0, None)


ROAD_NEAR = 60     # yards: a crossing with painted road this close on either side is a road crossing


class RoadIndex:
    def __init__(self, spf, m, min_cover=0.2):
        cells, (x0, y0, cs) = spf.road_cells(m)
        self.x0, self.y0, self.cs = x0, y0, cs
        self.cells = {(gx, gy) for gx, gy, c in cells if c >= min_cover}

    def dist(self, x, y, limit=120):
        gx, gy = int((x - self.x0) // self.cs), int((y - self.y0) // self.cs)
        r = int(limit // self.cs) + 1
        best = 1e9
        for dx in range(-r, r + 1):
            for dy in range(-r, r + 1):
                if (gx + dx, gy + dy) in self.cells:
                    best = min(best, math.hypot(dx, dy) * self.cs)
        return best


def exits(spf, m, nodes, edges, roads=None):
    zone = {}
    roads = roads or RoadIndex(spf, m)
    crossings = []

    def z(n):
        v = zone.get(n)
        if v is None:
            x, y = nodes[n]
            v = spf.zone_at(m, x, y) or 0
            zone[n] = v
        return v

    cand = defaultdict(list)
    for a, b, walk, cost in edges:
        za, zb = z(a), z(b)
        if za == zb or za in CONTINENTS or zb in CONTINENTS:
            continue
        (ax, ay), (bx, by) = nodes[a], nodes[b]
        straight = math.hypot(ax - bx, ay - by)
        key = (min(za, zb), max(za, zb))
        road = min(roads.dist(ax, ay), roads.dist(bx, by))
        c = {"a": (ax, ay), "b": (bx, by), "za": za, "zb": zb,
             "walk": walk, "cost": cost, "straight": straight,
             "road": road, "mid": ((ax + bx) / 2, (ay + by) / 2)}
        cand[key].append(c)
        crossings.append(c)
    # two-way when some crossing the other way lies within REVERSE_NEAR yards
    for key, lst in cand.items():
        for c in lst:
            c["oneway"] = not any(o["za"] == c["zb"] and math.hypot(o["mid"][0] - c["mid"][0], o["mid"][1] - c["mid"][1]) <= REVERSE_NEAR for o in lst)

    out = []
    for key, lst in cand.items():
        dry = [c for c in lst if c["cost"] == c["walk"]]
        pool = dry or lst
        onroad = [c for c in pool if c["road"] <= ROAD_NEAR]
        if onroad:
            pool = onroad
            # nearest the road, then two-way, then most direct
            pool.sort(key=lambda c: (c["road"], c["oneway"], c["walk"] - c["straight"]))
        else:
            # no road crosses here: keep the single most direct two-way crossing, marked offroad
            pool.sort(key=lambda c: (c["oneway"], c["walk"] - c["straight"], c["walk"]))
            pool = pool[:1]
        chosen = []
        for c in pool:
            if all(math.hypot(c["mid"][0] - o["mid"][0], c["mid"][1] - o["mid"][1]) > GROUP for o in chosen):
                c["offroad"] = not onroad
                chosen.append(c)
        out.extend(chosen)
    return out
