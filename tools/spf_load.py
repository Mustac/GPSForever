"""Load Shortest Path Forever's data files (GPL-3.0-or-later, github.com/cjber/shortest-path-forever)
and decode the parts GPS Forever uses. Coordinates here are the game's server frame: x north, y west."""
import base64
import math
import re
import zlib
from pathlib import Path

import lupa.lua51 as lupa

B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
B64V = {c: i for i, c in enumerate(B64)}
TILE = 1600 / 3


class SPF:
    def __init__(self, root):
        self.root = Path(root)
        self.lua = lupa.LuaRuntime(unpack_returned_tuples=True)
        self.ns = self.lua.eval("{ Docks = {} }")
        for f in ["Taxi", "Routes", "Transports", "Portals", "Teleports", "ZoneCells", "RoadCells", "Zones"]:
            self._run(self.root / "Data" / (f + ".lua"))
        self.nav = {m: self._nav_header(m) for m in (0, 1)}

    def _run(self, path):
        src = path.read_text(encoding="utf-8")
        chunk = self.lua.execute("return function(src, ns) return loadstring(src)('SPF', ns) end")
        chunk(src, self.ns)

    def _nav_header(self, m):
        text = (self.root / "Nav" / ("Nav%d.lua" % m)).read_text(encoding="utf-8")[:20000]
        h = {}
        for key in ("cx0", "cy0", "nx", "ny", "cells"):
            h[key] = int(re.search(r"\b%s = (-?\d+)" % key, text).group(1))
        h["cs"] = TILE / h["cells"]
        return h

    def table(self, name):
        return self.ns[name]

    # zone uiMapID at a server point, from the 64-yard ZoneCells grid (None off grid, 0 none)
    def zone_at(self, m, x, y):
        grid = self.ns.ZoneCells[m]
        i, j = math.floor(x / 64), math.floor(y / 64)
        text = grid.columns[i - grid.i0 + 1]
        if text is None or j < grid.j0:
            return None
        at = grid.j0
        parts = text.split()
        for k in range(0, len(parts), 2):
            zone, count = int(parts[k]), int(parts[k + 1])
            at += count
            if j < at:
                return zone
        return None

    # road cells of a continent: list of (x, y, coverage) cell centres
    def road_cells(self, m):
        h = self.nav[m]
        C, ny, cs = h["cells"], h["ny"], h["cs"]
        x0, y0 = h["cx0"] * TILE, h["cy0"] * TILE
        lst = self.ns.RoadCells[m]
        out = []
        for k1 in lst:
            s = lst[k1]
            if not s:
                continue
            k = k1 - 1
            lc, pos = 0, 0
            while pos < len(s):
                run = B64V[s[pos]] * 64 + B64V[s[pos + 1]]
                cov = B64V[s[pos + 2]] / 63
                pos += 3
                if cov > 0:
                    for cell in range(lc, lc + run):
                        lx, ly = divmod(cell, C)
                        gx, gy = (k // ny) * C + lx, (k % ny) * C + ly
                        out.append((gx, gy, cov))
                lc += run
        return out, (x0, y0, cs)

    def zone_bounds(self, zone):
        z = self.ns.Zones[zone]
        return z and (z.minX, z.minY, z.maxX, z.maxY)

    def to_pct(self, zone, x, y):
        b = self.zone_bounds(zone)
        if not b:
            return None
        minX, minY, maxX, maxY = b
        return round((maxY - y) / (maxY - minY) * 100, 1), round((maxX - x) / (maxX - minX) * 100, 1)
