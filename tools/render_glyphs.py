"""Render Glyphs.tga: 16 white line icons on a 4x4 grid of 64 px cells for the GPS Forever window (tinted in game).
0 walk, 1 fly, 2 boat, 3 zeppelin, 4 tram, 5 lift, 6 portal, 7 hearth, 8 teleport, 9 settings, 10 close, 11 minimise,
12 chevron down, 13 check, 14 stop, 15 disc (badges, dots)."""
from pathlib import Path
import math
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
CELL, SS = 64, 8
S = CELL * SS
W = int(5.5 * SS)  # stroke


def canvas():
    im = Image.new("L", (S, S), 0)
    return im, ImageDraw.Draw(im)


def P(*pts):
    return [(x * S / 64, y * S / 64) for x, y in pts]


def line(d, pts, w=W):
    d.line(P(*pts), fill=255, width=w, joint="curve")
    for x, y in P(pts[0], pts[-1]):
        d.ellipse([x - w / 2, y - w / 2, x + w / 2, y + w / 2], fill=255)


def ring(d, cx, cy, r, w=W):
    k = S / 64
    d.ellipse([(cx - r) * k, (cy - r) * k, (cx + r) * k, (cy + r) * k], outline=255, width=w)


def disc(d, cx, cy, r):
    k = S / 64
    d.ellipse([(cx - r) * k, (cy - r) * k, (cx + r) * k, (cy + r) * k], fill=255)


def walk(d):
    disc(d, 36, 12, 6)
    line(d, [(33, 22), (28, 38), (36, 46), (36, 56)])
    line(d, [(28, 38), (22, 56)])
    line(d, [(31, 26), (20, 32), (16, 40)])
    line(d, [(32, 26), (42, 34), (48, 32)])


def fly(d):
    d.polygon(P((6, 40), (58, 12), (40, 54), (32, 38)), outline=255, width=W)
    line(d, [(58, 12), (32, 38)])


def boat(d):
    d.polygon(P((8, 40), (56, 40), (48, 52), (16, 52)), outline=255, width=W)
    line(d, [(32, 40), (32, 8)])
    d.polygon(P((32, 10), (50, 34), (32, 34)), fill=255)


def zeppelin(d):
    k = S / 64
    d.ellipse([6 * k, 12 * k, 52 * k, 34 * k], outline=255, width=W)
    line(d, [(52, 23), (60, 15)])
    line(d, [(52, 23), (60, 31)])
    d.rectangle([22 * k, 40 * k, 38 * k, 50 * k], outline=255, width=W)
    line(d, [(26, 34), (26, 40)])
    line(d, [(34, 34), (34, 40)])


def tram(d):
    k = S / 64
    d.rounded_rectangle([14 * k, 8 * k, 50 * k, 48 * k], radius=6 * k, outline=255, width=W)
    line(d, [(14, 30), (50, 30)])
    disc(d, 23, 40, 3.5)
    disc(d, 41, 40, 3.5)
    line(d, [(20, 48), (12, 58)])
    line(d, [(44, 48), (52, 58)])


def lift(d):
    line(d, [(22, 54), (22, 12)])
    line(d, [(12, 22), (22, 12), (32, 22)])
    line(d, [(42, 10), (42, 52)])
    line(d, [(32, 42), (42, 52), (52, 42)])


def portal(d):
    ring(d, 32, 32, 22)
    ring(d, 32, 32, 11)


def hearth(d):
    line(d, [(8, 32), (32, 10), (56, 32)])
    line(d, [(16, 26), (16, 54), (48, 54), (48, 26)])
    k = S / 64
    d.rectangle([27 * k, 38 * k, 37 * k, 54 * k], fill=255)


def teleport(d):
    pts = []
    for i in range(8):
        a = math.pi / 4 * i - math.pi / 2
        r = 26 if i % 2 == 0 else 9
        pts.append((32 + r * math.cos(a), 32 + r * math.sin(a)))
    d.polygon(P(*pts), fill=255)


def gear(d):
    ring(d, 32, 32, 9)
    for i in range(8):
        a = math.pi / 4 * i
        line(d, [(32 + 17 * math.cos(a), 32 + 17 * math.sin(a)), (32 + 25 * math.cos(a), 32 + 25 * math.sin(a))], int(8 * SS))
    ring(d, 32, 32, 18)


def close(d):
    line(d, [(16, 16), (48, 48)], int(6.5 * SS))
    line(d, [(48, 16), (16, 48)], int(6.5 * SS))


def minimise(d):
    line(d, [(14, 34), (50, 34)], int(6.5 * SS))


def chevron(d):
    line(d, [(14, 24), (32, 42), (50, 24)], int(6.5 * SS))


def check(d):
    line(d, [(12, 34), (26, 48), (52, 18)], int(7 * SS))


def stop(d):
    k = S / 64
    d.rounded_rectangle([14 * k, 14 * k, 50 * k, 50 * k], radius=6 * k, fill=255)


def disc_full(d):
    disc(d, 32, 32, 31)


ORDER = [walk, fly, boat, zeppelin, tram, lift, portal, hearth, teleport, gear, close, minimise, chevron, check, stop,
         disc_full]

sheet = Image.new("RGBA", (CELL * 4, CELL * 4), (255, 255, 255, 0))
for i, fn in enumerate(ORDER):
    im, d = canvas()
    fn(d)
    a = im.resize((CELL, CELL), Image.LANCZOS)
    cell = Image.new("RGBA", (CELL, CELL), (255, 255, 255, 0))
    cell.putalpha(a)
    sheet.paste(cell, ((i % 4) * CELL, (i // 4) * CELL))
sheet.save(ROOT / "Glyphs.tga")
bg = Image.new("RGBA", sheet.size, (20, 24, 30, 255))
bg.alpha_composite(sheet)
bg.resize((512, 512), Image.LANCZOS).save("/tmp/glyphs_preview.png")
print("ok")
