"""Bake a compact road graph for GPS Forever from Shortest Path Forever's painted road cells.

cells (8 yd) -> coarse cells (4x4 = ~32 yd) -> minimum spanning forest + real loops -> chains simplified.
Output is in HereBeDragons world coordinates: hx = server y (west), hy = server x (north)."""
import heapq
import math
from collections import defaultdict

COARSE = 4
MIN_COVER = 0.1
MIN_FINE = 2
LOOP_RATIO = 3.0     # put back a removed link when the tree path is this much longer
LOOP_MIN = 150       # ... and at least this many yards
RDP_TOL = 10
MAX_SEG = 150
MIN_COMPONENT = 120  # yards of road
BRIDGE = 60          # yards: a road end this close to another road piece is joined to it (paint gaps)


def dist(a, b):
    return math.hypot(a[0] - b[0], a[1] - b[1])


def coarse_nodes(cells, frame):
    x0, y0, cs = frame
    acc = defaultdict(lambda: [0, 0.0, 0.0])
    fine = set()
    for gx, gy, cov in cells:
        if cov < MIN_COVER:
            continue
        fine.add((gx, gy))
        a = acc[(gx // COARSE, gy // COARSE)]
        a[0] += 1
        a[1] += x0 + (gx + 0.5) * cs
        a[2] += y0 + (gy + 0.5) * cs
    nodes = {}
    for key, (n, sx, sy) in acc.items():
        if n >= MIN_FINE:
            nodes[key] = (sx / n, sy / n)
    # coarse cells are linked when a road fine cell of one touches one of the other
    edges = set()
    for (gx, gy) in fine:
        ka = (gx // COARSE, gy // COARSE)
        if ka not in nodes:
            continue
        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                nb = (gx + dx, gy + dy)
                if nb in fine:
                    kb = (nb[0] // COARSE, nb[1] // COARSE)
                    if kb != ka and kb in nodes:
                        edges.add((min(ka, kb), max(ka, kb)))
    return nodes, edges


def forest_with_loops(nodes, edges):
    adj = defaultdict(list)
    for a, b in edges:
        w = dist(nodes[a], nodes[b])
        adj[a].append((w, b))
        adj[b].append((w, a))
    # Kruskal
    parent = {}

    def find(a):
        while parent.setdefault(a, a) != a:
            parent[a] = parent[parent[a]]
            a = parent[a]
        return a

    tree = defaultdict(set)
    removed = []
    for w, a, b in sorted((dist(nodes[a], nodes[b]), a, b) for a, b in edges):
        ra, rb = find(a), find(b)
        if ra != rb:
            parent[ra] = rb
            tree[a].add(b)
            tree[b].add(a)
        else:
            removed.append((w, a, b))
    # put back links that close a real loop (tree path much longer than the link)
    for w, a, b in removed:
        d = tree_dist(tree, nodes, a, b, limit=max(LOOP_MIN, w * LOOP_RATIO))
        if d is None:
            tree[a].add(b)
            tree[b].add(a)
    return tree


def tree_dist(tree, nodes, a, b, limit):
    best = {a: 0.0}
    h = [(0.0, a)]
    while h:
        d, u = heapq.heappop(h)
        if u == b:
            return d
        if d > best.get(u, 1e18):
            continue
        for v in tree[u]:
            nd = d + dist(nodes[u], nodes[v])
            if nd <= limit and nd < best.get(v, 1e18):
                best[v] = nd
                heapq.heappush(h, (nd, v))
    return None


def rdp(points, tol):
    if len(points) < 3:
        return points
    a, b = points[0], points[-1]
    dmax, idx = 0, 0
    for i in range(1, len(points) - 1):
        d = seg_dist(points[i], a, b)
        if d > dmax:
            dmax, idx = d, i
    if dmax > tol:
        return rdp(points[: idx + 1], tol)[:-1] + rdp(points[idx:], tol)
    return [a, b]


def seg_dist(p, a, b):
    vx, vy = b[0] - a[0], b[1] - a[1]
    l2 = vx * vx + vy * vy
    t = 0 if l2 == 0 else max(0, min(1, ((p[0] - a[0]) * vx + (p[1] - a[1]) * vy) / l2))
    return math.hypot(p[0] - a[0] - vx * t, p[1] - a[1] - vy * t)


def simplify(tree, nodes):
    """Collapse chains of degree-2 nodes. Returns (points list, links list of index pairs)."""
    keep = {k for k in tree if len(tree[k]) != 2}
    # pure cycles have no node of degree != 2: keep one node per cycle
    seen_chain = set()
    out_nodes, index, links = [], {}, set()

    def idx(k):
        if k not in index:
            index[k] = len(out_nodes)
            out_nodes.append(nodes[k])
        return index[k]

    def walk(start, nxt):
        chain = [start, nxt]
        prev, cur = start, nxt
        while cur not in keep:
            nb = [v for v in tree[cur] if v != prev]
            if not nb:
                break
            prev, cur = cur, nb[0]
            chain.append(cur)
            if cur == start:
                break
        return chain

    for k in list(tree):
        if len(tree[k]) == 2 and k not in keep:
            continue
        for v in tree[k]:
            edge = (min(k, v), max(k, v))
            if edge in seen_chain:
                continue
            chain = walk(k, v)
            for i in range(len(chain) - 1):
                seen_chain.add((min(chain[i], chain[i + 1]), max(chain[i], chain[i + 1])))
            pts = rdp([nodes[c] for c in chain], RDP_TOL)
            # split long segments
            dense = [pts[0]]
            for p in pts[1:]:
                q = dense[-1]
                n = int(dist(p, q) // MAX_SEG)
                for s in range(1, n + 1):
                    t = s / (n + 1)
                    dense.append((q[0] + (p[0] - q[0]) * t, q[1] + (p[1] - q[1]) * t))
                dense.append(p)
            ids = [idx(chain[0])]
            for p in dense[1:-1]:
                out_nodes.append(p)
                ids.append(len(out_nodes) - 1)
            ids.append(idx(chain[-1]))
            for i in range(len(ids) - 1):
                if ids[i] != ids[i + 1]:
                    links.add((min(ids[i], ids[i + 1]), max(ids[i], ids[i + 1])))
    # cycles with no junctions
    for k in tree:
        if len(tree[k]) == 2 and not any((min(k, v), max(k, v)) in seen_chain for v in tree[k]):
            keep.add(k)
    return out_nodes, sorted(links)


def drop_small(points, links):
    adj = defaultdict(list)
    for a, b in links:
        adj[a].append(b)
        adj[b].append(a)
    comp, cid = {}, 0
    for s in adj:
        if s in comp:
            continue
        stack, comp[s] = [s], cid
        members = []
        while stack:
            u = stack.pop()
            members.append(u)
            for v in adj[u]:
                if v not in comp:
                    comp[v] = cid
                    stack.append(v)
        cid += 1
    length = defaultdict(float)
    for a, b in links:
        length[comp[a]] += dist(points[a], points[b])
    keep = [i for i in range(len(points)) if i in comp and length[comp[i]] >= MIN_COMPONENT]
    remap = {old: new for new, old in enumerate(keep)}
    pts = [points[i] for i in keep]
    lk = [(remap[a], remap[b]) for a, b in links if a in remap and b in remap]
    return pts, lk


def bridge_gaps(points, links):
    """join road ends (dead ends) to the nearest node of another road piece within BRIDGE yards"""
    adj = defaultdict(set)
    for a, b in links:
        adj[a].add(b)
        adj[b].add(a)
    comp = {}
    for s in range(len(points)):
        if s in comp:
            continue
        stack, comp[s] = [s], s
        while stack:
            u = stack.pop()
            for v in adj[u]:
                if v not in comp:
                    comp[v] = s
                    stack.append(v)
    grid = defaultdict(list)
    for i, (x, y) in enumerate(points):
        grid[(int(x // BRIDGE), int(y // BRIDGE))].append(i)
    new = set(links)
    for e in range(len(points)):
        if len(adj[e]) > 1:
            continue
        x, y = points[e]
        gx, gy = int(x // BRIDGE), int(y // BRIDGE)
        best, bd = None, BRIDGE
        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                for j in grid[(gx + dx, gy + dy)]:
                    if comp[j] != comp[e]:
                        d = dist(points[e], points[j])
                        if d < bd:
                            best, bd = j, d
        if best is not None:
            new.add((min(e, best), max(e, best)))
    return sorted(new)


def bake(spf, m):
    cells, frame = spf.road_cells(m)
    nodes, edges = coarse_nodes(cells, frame)
    tree = forest_with_loops(nodes, edges)
    points, links = simplify(tree, nodes)
    links = bridge_gaps(points, links)
    points, links = drop_small(points, links)
    zones = [spf.zone_at(m, x, y) or 0 for x, y in points]
    return points, links, zones
