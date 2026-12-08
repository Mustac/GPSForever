# Minimal read-only reader for a local CASC (Battle.net) storage: GPS Forever terrain extraction.
import os, struct, zlib, glob

class Casc:
    def __init__(self, data_dir, build_cfg):
        self.dir = data_dir
        self.idx = {}
        self._load_indices()
        self.cfg = self._read_cfg(build_cfg)
        enc_ekey = bytes.fromhex(self.cfg['encoding'].split()[1])
        self.enc = self._parse_encoding(self.read_ekey(enc_ekey))
        self.root = self._parse_root(self.read_ckey(bytes.fromhex(self.cfg['root'])))

    def _read_cfg(self, h):
        p = os.path.join(self.dir, 'config', h[0:2], h[2:4], h)
        out = {}
        for line in open(p, encoding='utf8'):
            if ' = ' in line:
                k, v = line.strip().split(' = ', 1)
                out[k] = v
        return out

    def _load_indices(self):
        best = {}
        for p in glob.glob(os.path.join(self.dir, 'data', '*.idx')):
            n = os.path.basename(p)
            b, v = int(n[0:2], 16), int(n[2:10], 16)
            if b not in best or v > best[b][0]:
                best[b] = (v, p)
        for b, (v, p) in best.items():
            d = open(p, 'rb').read()
            hlen = struct.unpack_from('<I', d, 0)[0]
            ver, bucket, extra, ssize, soffs, ekb, obits = struct.unpack_from('<HBBBBBB', d, 8)
            pos = (8 + hlen + 0x0F) & ~0x0F
            elen = struct.unpack_from('<I', d, pos)[0]
            pos += 8
            esz = ekb + soffs + ssize
            for i in range(elen // esz):
                o = pos + i * esz
                ek = d[o:o + ekb]
                off = int.from_bytes(d[o + ekb:o + ekb + soffs], 'big')
                size = struct.unpack_from('<I', d, o + ekb + soffs)[0]
                if ek not in self.idx:
                    self.idx[ek] = (off >> obits, off & ((1 << obits) - 1), size)

    def read_ekey(self, ekey):
        e = self.idx.get(ekey[:9])
        if not e:
            raise KeyError('ekey not local: ' + ekey.hex())
        arch, off, size = e
        with open(os.path.join(self.dir, 'data', 'data.%03d' % arch), 'rb') as f:
            f.seek(off)
            raw = f.read(size)
        return blte(raw[0x1E:])

    def read_ckey(self, ckey):
        return self.read_ekey(self.enc[ckey])

    def read_fdid(self, fdid):
        ck = self.root.get(fdid)
        if ck is None:
            raise KeyError('fdid not in root: %d' % fdid)
        return self.read_ckey(ck)

    def has_fdid(self, fdid):
        ck = self.root.get(fdid)
        return ck is not None and ck in self.enc and self.enc[ck][:9] in self.idx

    def _parse_encoding(self, d):
        assert d[0:2] == b'EN'
        ver, ckl, ekl, cpsz, epsz, cpc, epc, unk, espec = struct.unpack_from('>BBBHHIIBI', d, 2)
        pos = 22 + espec + cpc * 32
        out = {}
        for p in range(cpc):
            page = d[pos:pos + cpsz * 1024]
            pos += cpsz * 1024
            o = 0
            while o + 6 + ckl <= len(page):
                n = page[o]
                if n == 0:
                    break
                ck = page[o + 6:o + 6 + ckl]
                ek = page[o + 6 + ckl:o + 6 + ckl + ekl]
                out[ck] = ek
                o += 6 + ckl + ekl * n
        return out

    def _parse_root(self, d):
        out = {}
        pos = 0
        if d[0:4] == b'TSFM':
            hsize, ver = struct.unpack_from('<II', d, 4)
            if hsize == 0x18 or hsize == 24:
                pos = hsize
                v2 = ver >= 2
            else:
                pos, v2 = 12, False
        else:
            v2 = False
        while pos < len(d):
            if v2:
                n, locale, f1, f2, f3 = struct.unpack_from('<IIIIB', d, pos); pos += 17
                flags = f1 | f2 | (f3 << 17)
            else:
                n, flags, locale = struct.unpack_from('<III', d, pos); pos += 12
            ids = struct.unpack_from('<%di' % n, d, pos); pos += 4 * n
            cks = [d[pos + 16 * i:pos + 16 * i + 16] for i in range(n)]; pos += 16 * n
            if not (flags & 0x10000000):
                pos += 8 * n
            fid = -1
            for i in range(n):
                fid += ids[i] + 1
                # keep the first (enUS / all-locale) entry for each file id
                if fid not in out and (locale & 0x2 or locale == 0xFFFFFFFF or locale & 0x1F7F6):
                    out[fid] = cks[i]
        return out

def blte(d):
    assert d[0:4] == b'BLTE', d[0:4]
    hs = struct.unpack_from('>I', d, 4)[0]
    if hs == 0:
        return chunk(d[8:])
    cnt = int.from_bytes(d[9:12], 'big')
    out, pos, data = [], 12, hs
    for i in range(cnt):
        cs, us = struct.unpack_from('>II', d, pos); pos += 24
        out.append(chunk(d[data:data + cs]))
        data += cs
    return b''.join(out)

def chunk(c):
    m = c[0:1]
    if m == b'N': return c[1:]
    if m == b'Z': return zlib.decompress(c[1:])
    if m == b'F': return blte(c[1:])
    if m == b'E': raise ValueError('encrypted chunk')
    raise ValueError('mode %r' % m)

def chunks(d):
    # iterate IFF-style chunks (reversed 4CC, little-endian size)
    pos = 0
    while pos + 8 <= len(d):
        tag = d[pos:pos + 4][::-1].decode('latin1')
        size = struct.unpack_from('<I', d, pos + 4)[0]
        yield tag, pos + 8, size
        pos += 8 + size
