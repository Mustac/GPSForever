# Extract both continents' ground into fine grids (4.1667 yd cells, 128 per ADT tile).
# Per cell: steep = number of the 4 ground triangles steeper than 50 degrees (0..4),
# flags: 1 tile exists, 2 hole in ground, 4 water, 8 deep water (fatigue), 16 magma/slime
# h = ground height (yd, int16), liq = liquid surface height (int16, -32768 none), area per chunk.
import sys, struct, time, numpy as np, casc

COS50 = np.cos(np.radians(50))
CELL = 533.33333 / 128

def tile_grids(d):
    steep = np.zeros((128, 128), np.uint8)
    flags = np.ones((128, 128), np.uint8)
    h = np.zeros((128, 128), np.int16)
    liq = np.full((128, 128), -32768, np.int16)
    ltype = np.zeros((128, 128), np.uint16)
    area = np.zeros((16, 16), np.uint32)
    mh2o = None
    for t, p, s in casc.chunks(d):
        if t == 'MH2O':
            mh2o = (p, s)
        if t != 'MCNK':
            continue
        fl, ix, iy = struct.unpack_from('<III', d, p)
        area[iy, ix] = struct.unpack_from('<I', d, p + 52)[0]
        base = struct.unpack_from('<f', d, p + 112)[0]
        hv = None
        for tt, pp, ss in casc.chunks(d[p + 128:p + s]):
            if tt == 'MCVT':
                hv = np.frombuffer(d, '<f4', 145, p + 128 + pp) + base
                break
        if hv is None:
            continue
        rows = hv.reshape(-1)
        V = np.empty((9, 9)); I = np.empty((8, 8))
        for r in range(9):
            V[r] = rows[r * 17:r * 17 + 9]
            if r < 8:
                I[r] = rows[r * 17 + 9:r * 17 + 17]
        a, b, dd, e = V[:-1, :-1], V[:-1, 1:], V[1:, :-1], V[1:, 1:]
        half = CELL / 2
        # triangle normals with the inner vertex m at (half, half); corners at (0,0),(0,CELL),(CELL,0),(CELL,CELL)
        def steepcount():
            n = np.zeros((8, 8), np.uint8)
            m = I
            corners = [((0, 0), a), ((0, CELL), b), ((CELL, CELL), e), ((CELL, 0), dd)]
            for k in range(4):
                (r1, c1), z1 = corners[k]
                (r2, c2), z2 = corners[(k + 1) % 4]
                u = np.stack([np.full_like(m, r1 - half), np.full_like(m, c1 - half), z1 - m])
                v = np.stack([np.full_like(m, r2 - half), np.full_like(m, c2 - half), z2 - m])
                cr = np.cross(u, v, axis=0)
                nz = np.abs(cr[2]) / np.sqrt((cr ** 2).sum(0))
                n += (nz < COS50).astype(np.uint8)
            return n
        steep[iy * 8:iy * 8 + 8, ix * 8:ix * 8 + 8] = steepcount()
        h[iy * 8:iy * 8 + 8, ix * 8:ix * 8 + 8] = np.round(I).astype(np.int16)
        # holes
        hole = np.zeros((8, 8), bool)
        if fl & 0x10000:
            hr = struct.unpack_from('<Q', d, p + 20)[0]
            for r in range(8):
                for c in range(8):
                    if hr >> (r * 8 + c) & 1:
                        hole[r, c] = True
        else:
            lr = struct.unpack_from('<H', d, p + 60)[0]
            for r in range(4):
                for c in range(4):
                    if lr >> (r * 4 + c) & 1:
                        hole[r * 2:r * 2 + 2, c * 2:c * 2 + 2] = True
        flags[iy * 8:iy * 8 + 8, ix * 8:ix * 8 + 8][hole] |= 2
    if mh2o:
        p0, s = mh2o
        for ci in range(256):
            oi, nl, oa = struct.unpack_from('<III', d, p0 + ci * 12)
            if not nl:
                continue
            iy, ix = ci // 16, ci % 16
            deep = 0
            if oa:
                fish, deep = struct.unpack_from('<QQ', d, p0 + oa)
            for L in range(nl):
                o = p0 + oi + L * 24
                lt, lvf, mn, mx, xo, yo, w, hh, oe, ov = struct.unpack_from('<HHffBBBBII', d, o)
                bits = None
                if oe:
                    nb = (w * hh + 7) // 8
                    bits = int.from_bytes(d[p0 + oe:p0 + oe + nb], 'little')
                for r in range(hh):
                    for c in range(w):
                        if bits is not None and not (bits >> (r * w + c) & 1):
                            continue
                        R, C = iy * 8 + yo + r, ix * 8 + xo + c
                        flags[R, C] |= 4
                        lvl = int(round(mx))
                        if lvl > liq[R, C]:
                            liq[R, C] = lvl; ltype[R, C] = lt
                        if deep >> ((yo + r) * 8 + xo + c) & 1:
                            flags[R, C] |= 8
    return steep, flags, h, liq, ltype, area

def run(name, wdt, outdir):
    c = casc.Casc(sys.argv[1], sys.argv[2])
    d = c.read_fdid(wdt)
    for t, p, s in casc.chunks(d):
        if t == 'MAID':
            ids = struct.unpack_from('<%dI' % (s // 4), d, p)
    N = 64 * 128
    steep = np.zeros((N, N), np.uint8); flags = np.zeros((N, N), np.uint8)
    h = np.zeros((N, N), np.int16); liq = np.full((N, N), -32768, np.int16)
    ltype = np.zeros((N, N), np.uint16); area = np.zeros((64 * 16, 64 * 16), np.uint32)
    t0 = time.time(); n = 0; bad = 0
    for i in range(4096):
        fid = ids[i * 8]
        if not fid:
            continue
        ty, tx = i // 64, i % 64
        try:
            g = tile_grids(c.read_fdid(fid))
        except Exception as ex:
            bad += 1; print('tile', tx, ty, ex); continue
        sl = (slice(ty * 128, ty * 128 + 128), slice(tx * 128, tx * 128 + 128))
        steep[sl], flags[sl], h[sl], liq[sl], ltype[sl] = g[:5]
        area[ty * 16:ty * 16 + 16, tx * 16:tx * 16 + 16] = g[5]
        n += 1
    print(name, 'tiles', n, 'bad', bad, 'secs', round(time.time() - t0))
    np.savez_compressed('%s/%s.npz' % (outdir, name), steep=steep, flags=flags, h=h, liq=liq, ltype=ltype, area=area)

if __name__ == '__main__':
    run(sys.argv[3], int(sys.argv[4]), sys.argv[5])
