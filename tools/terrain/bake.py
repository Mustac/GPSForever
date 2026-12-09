# Bake the fine terrain grids into GPS Forever's Data/Terrain.lua: 16.67 yd cells, 32x32 per map tile.
# Cell classes: 0 open, 1 water (swim), 2 too steep (cliff / mountain), 3 deep water (fatigue) or no ground.
import numpy as np, sys
from scipy import ndimage
from view import load
K = 4
def roads(path):
    # Data/Roads.lua: per continent the road points and their links, as segments (x1, y1, x2, y2)
    import re
    src = open(path).read()
    out = {}
    for inst, body in re.findall(r'\[(\d)\] = \{(.*?)\n\t\},', src, re.S):
        nodes_s, links_s = body.split('links = {')
        nums = [float(v) for v in re.findall(r'-?\d+(?:\.\d+)?', nodes_s.split('nodes = {')[1])]
        pts = [(nums[i], nums[i + 1]) for i in range(0, len(nums), 3)]
        li = [int(v) for v in re.findall(r'\d+', links_s)]
        out[int(inst)] = [(pts[li[i] - 1][0], pts[li[i] - 1][1], pts[li[i + 1] - 1][0], pts[li[i + 1] - 1][1])
                          for i in range(0, len(li) - 1, 2)]
    return out
def carve(c, segs, radius=12.0):
    # the ground along a known road is walkable whatever the heights say: towns on platforms over cliffs
    # (Booty Bay, the capitals) and narrow passes the gap-closing would have shut
    cs = (1600 / 3) / 32
    for x1, y1, x2, y2 in segs:
        n = max(1, int(np.hypot(x2 - x1, y2 - y1) / (cs * 0.5)))
        for k in range(n + 1):
            x, y = x1 + (x2 - x1) * k / n, y1 + (y2 - y1) * k / n
            for ox in (-radius, 0, radius):
                for oy in (-radius, 0, radius):
                    r = int((32 - (y + oy) / (1600 / 3)) * 32); cc = int((32 - (x + ox) / (1600 / 3)) * 32)
                    if 0 <= r < c.shape[0] and 0 <= cc < c.shape[1] and c[r, cc] == 2:
                        c[r, cc] = 0
def classes(g):
    f, st = g['flags'], g['steep']
    N = f.shape[0] // K
    def m(a): return a.reshape(N, K, N, K).mean((1, 3))
    exists = m((f & 1).astype(float)) > 0
    # at least half the cell steep. No gap-closing: in Thousand Needles it filled the flat canyon floor between the
    # needles (9 Dec, "showing wrong": walking there cost more than a trip through Stormwind)
    steep = m((st >= 2).astype(float)) >= 0.5
    depth = g['liq'].astype(np.int32) - g['h'].astype(np.int32)
    swim = m(((g['liq'] > -32768) & (depth > 1)).astype(float)) > 0.5
    deep = m((f & 8 > 0).astype(float)) > 0.5
    c = np.zeros((N, N), np.uint8)
    c[swim] = 1
    c[steep & ~swim] = 2
    c[deep] = 3
    c[~exists] = 3
    return c, exists
def runs(a):
    out, cur, n = [], a[0], 0
    for v in a:
        if v == cur: n += 1
        else:
            out.append((cur, n)); cur, n = v, 1
    out.append((cur, n))
    return out
def enc(tile):
    flat = tile.flatten()
    if (flat == flat[0]).all():
        return str(int(flat[0]))
    return ''.join('%d%s' % (v, '' if n == 1 else n) + ',' for v, n in runs(flat))[:-1]
def bake(names, out):
    lines = ['-- GPS Forever: where you can walk, read from the game\'s own terrain (tools/terrain).',
             '-- Each map tile (533.3 yd) is 32x32 cells of 16.67 yd; a cell: 0 open, 1 water, 2 too steep, 3 deep water.',
             '-- A tile is one class for all of it, or runs "<class><count>" (count left out when 1), row by row from',
             '-- the north-west corner. Generated, do not edit.',
             'local _, ns = ...', 'ns.TerrainData = { cells = 32, tile = 1600 / 3,']
    stats = {}
    for inst, name in names:
        g = load(name); c, ex = classes(g)
        carve(c, ROADS.get(inst, []))
        lines.append('  [%d] = {' % inst)
        n = 0; allopen = 0
        for ty in range(64):
            for tx in range(64):
                if not ex[ty * 32:(ty + 1) * 32, tx * 32:(tx + 1) * 32].any():
                    continue
                s = enc(c[ty * 32:(ty + 1) * 32, tx * 32:(tx + 1) * 32])
                if s == '0': allopen += 1; continue
                lines.append('    [%d] = "%s",' % (ty * 64 + tx, s)); n += 1
        lines.append('  },')
        stats[name] = (n, allopen, np.bincount(c[ex].flatten(), minlength=4).tolist())
    lines.append('}')
    open(out, 'w').write('\n'.join(lines) + '\n')
    return stats
if __name__ == '__main__':
    import os
    ROADS = roads(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'Data', 'Roads.lua'))
    print({k: len(v) for k, v in ROADS.items()})
    print(bake([(0, 'Azeroth'), (1, 'Kalimdor')], sys.argv[1]))
