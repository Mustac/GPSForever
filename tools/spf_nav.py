"""Decode Shortest Path Forever's walking entrance graph (Nav/NavM*.lua, format 1).
Each cluster is an ADT tile cut into C x C cells; an entrance sits on a perimeter cell of its cluster.
Edges carry the walking length in yards along the navmesh."""
import base64
import math
import re
import zlib
from pathlib import Path

GRAPH_ROW = 9
DIAG = math.sqrt(2)


def varint(s, pos):
    v = s[pos]
    if v < 128:
        return v, pos + 1
    total, scale = v - 128, 128
    while True:
        pos += 1
        v = s[pos]
        total += (v % 128) * scale
        scale *= 128
        if v < 128:
            break
    return total, pos + 1


def signed(v):
    half = v // 2
    return half if v % 2 == 0 else -half - 1


def svarint(s, pos):
    v, pos = varint(s, pos)
    return signed(v), pos


def perimeter_cell(place, C):
    if place < C:
        return place
    if place < 2 * C:
        return (C - 1) * C + place - C
    if place < 3 * C - 2:
        return (place - 2 * C + 1) * C
    if place < 4 * C - 4:
        return (place - 3 * C + 3) * C + C - 1
    return place - (4 * C - 4)


def load_packed(root, m):
    """{k(1-based): bytes} for the graph field."""
    out = {}
    pat = re.compile(r"data\.packed\.graph\[(\d+)\] = \{(.*?)\}\n", re.S)
    for f in sorted(Path(root, "Nav").glob("Nav%d_*.lua" % m)):
        text = f.read_text(encoding="utf-8")
        for mm in pat.finditer(text):
            k = int(mm.group(1))
            blocks = re.findall(r'"([^"]*)"', mm.group(2))
            out[k] = b"".join(zlib.decompress(base64.b64decode(b)) for b in blocks)
    return out


def index_graph(s, C):
    n, pos = varint(s, 0)
    p, size = [0] * 13, 0
    for i in range(1, 13):
        p[i] = size
        length, pos = varint(s, pos)
        size += length
    for i in range(1, 13):
        p[i] += pos
    mode, p[3] = varint(s, p[3])
    rows = []
    for i in range(n):
        place, p[1] = varint(s, p[1])
        cell = perimeter_cell(place, C)
        r2, p[2] = varint(s, p[2])
        comp, p[3] = varint(s, p[3])
        degree, p[4] = varint(s, p[4])
        suffix, p[5] = varint(s, p[5])
        row = {"cell": cell, "r2": r2, "comp": mode if comp == 0 else comp - 1,
               "degree": degree, "base": degree - suffix, "off": p[6]}
        p[6] += degree
        for j in (7, 8, 9):
            row[j] = p[j]
            extra, p[j + 3] = varint(s, p[j + 3])
            p[j] += degree + extra
        rows.append(row)
    return rows


def edges_of(s, rows, i, k, C, ny, cs):
    row = rows[i]
    count = row["base"]
    offsets, targets, walking, swimming = row["off"], row[7], row[8], row[9]
    x, y = row["cell"] // C, row["cell"] % C
    local_target, previous = i, {}
    out = []
    for e in range(count):
        offset = s[offsets + e]
        target, targets = svarint(s, targets)
        walk, walking = svarint(s, walking)
        swim, swimming = svarint(s, swimming)
        dest_cluster = k
        if offset == 4:
            target += local_target
            local_target = target
            dest = rows[target]["cell"]
            tx, ty = abs(dest // C - x), abs(dest % C - y)
            d = max(tx, ty) + (DIAG - 1) * min(tx, ty)
        else:
            target += previous.get(offset, 0)
            previous[offset] = target
            dx, dy = offset // 3 - 1, offset % 3 - 1
            dest_cluster = k + dx * ny + dy
            d = DIAG if dx and dy else 1
        w = math.floor(d * cs + 0.5) + walk
        out.append((dest_cluster, target, w, w + swim))
    return out


def decode(root, m, header):
    C, ny, cs = header["cells"], header["ny"], header["cs"]
    x0, y0 = header["cx0"] * 1600 / 3, header["cy0"] * 1600 / 3
    packed = load_packed(root, m)
    nodes, edges = {}, []
    for k1, s in packed.items():
        k = k1 - 1
        rows = index_graph(s, C)
        for i, r in enumerate(rows):
            lx, ly = r["cell"] // C, r["cell"] % C
            gx, gy = (k // ny) * C + lx, (k % ny) * C + ly
            nodes[(k, i)] = (x0 + (gx + 0.5) * cs, y0 + (gy + 0.5) * cs)
        for i in range(len(rows)):
            for dk, t, walk, swim in edges_of(s, rows, i, k, C, ny, cs):
                edges.append(((k, i), (dk, t), walk, swim))
    return nodes, edges
