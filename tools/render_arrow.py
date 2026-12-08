"""Render GPS Forever's 3D arrow sprite sheet (64 directions, 8x8 cells of 128 px, 1024x1024 TGA)
and the arrival pin. A tiny numpy rasteriser: triangles, z-buffer, Lambert + ambient, 4x supersampling.
Frame i is the arrow turned i * 360/64 degrees counter-clockwise (to the left); frame 0 points ahead."""
import math
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
FRAMES, COLS, CELL, SS = 64, 8, 128, 4
ELEV = math.radians(38)            # camera above the ground, looking ahead and down
BLUE = np.array([45, 140, 255]) / 255.0
LIGHT = np.array([-0.45, 0.35, 1.0])
LIGHT = LIGHT / np.linalg.norm(LIGHT)

# arrow outline on the ground, pointing +y (ahead); x right
OUTLINE = [(0.0, 1.0), (0.66, -0.72), (0.0, -0.34), (-0.66, -0.72)]
TOP, BEVEL, THICK = 0.30, 0.06, 0.24


def inset(poly, d):
    """move each vertex of a polygon inwards by about d along the angle bisector"""
    n = len(poly)
    out = []
    cx = sum(p[0] for p in poly) / n
    cy = sum(p[1] for p in poly) / n
    for x, y in poly:
        vx, vy = cx - x, cy - y
        l = math.hypot(vx, vy)
        out.append((x + vx / l * d * 1.6, y + vy / l * d * 1.6))
    return out


def mesh():
    """triangles as (v0, v1, v2, colour factor)"""
    tris = []
    bottom = [(x, y, 0.0) for x, y in OUTLINE]
    mid = [(x, y, THICK) for x, y in OUTLINE]
    top = [(x, y, THICK + BEVEL) for x, y in inset(OUTLINE, BEVEL)]
    n = len(OUTLINE)
    # top face (concave quad: split along tip-notch)
    tris += [(top[0], top[1], top[2], 1.25), (top[0], top[2], top[3], 1.25)]
    for i in range(n):
        j = (i + 1) % n
        tris += [(mid[i], mid[j], top[j], 1.05), (mid[i], top[j], top[i], 1.05)]       # bevel
        tris += [(bottom[i], bottom[j], mid[j], 0.8), (bottom[i], mid[j], mid[i], 0.8)]  # side
    return [(np.array(a), np.array(b), np.array(c), f) for a, b, c, f in tris]


def project(p):
    # camera looks along (0, cos e, -sin e); screen up = (0, sin e, cos e)
    sx = p[0]
    sy = p[1] * math.sin(ELEV) + p[2] * math.cos(ELEV)
    depth = p[1] * math.cos(ELEV) - p[2] * math.sin(ELEV)
    return sx, sy, depth


def render_frame(angle):
    size = CELL * SS
    scale = size * 0.40
    color = np.zeros((size, size, 3))
    alpha = np.zeros((size, size))
    zbuf = np.full((size, size), np.inf)
    rot = np.array([[math.cos(angle), -math.sin(angle), 0], [math.sin(angle), math.cos(angle), 0], [0, 0, 1]])
    cyoff = 0.05
    yy, xx = np.mgrid[0:size, 0:size]
    px = (xx + 0.5 - size / 2) / scale
    py = -((yy + 0.5 - size / 2) / scale) + cyoff
    for a, b, c, f in mesh():
        a, b, c = rot @ a, rot @ b, rot @ c
        nrm = np.cross(b - a, c - a)
        ln = np.linalg.norm(nrm)
        if ln == 0:
            continue
        nrm = nrm / ln
        (ax, ay, az), (bx, by, bz), (cx, cy, cz) = project(a), project(b), project(c)
        det = (by - cy) * (ax - cx) + (cx - bx) * (ay - cy)
        if abs(det) < 1e-9:
            continue
        x0, x1 = min(ax, bx, cx), max(ax, bx, cx)
        y0, y1 = min(ay, by, cy), max(ay, by, cy)
        c0 = max(int((x0 * scale) + size / 2) - 1, 0)
        c1 = min(int((x1 * scale) + size / 2) + 2, size)
        r0 = max(int(size / 2 - (y1 - cyoff) * scale) - 1, 0)
        r1 = min(int(size / 2 - (y0 - cyoff) * scale) + 2, size)
        if c0 >= c1 or r0 >= r1:
            continue
        sx, sy = px[r0:r1, c0:c1], py[r0:r1, c0:c1]
        w0 = ((by - cy) * (sx - cx) + (cx - bx) * (sy - cy)) / det
        w1 = ((cy - ay) * (sx - cx) + (ax - cx) * (sy - cy)) / det
        w2 = 1 - w0 - w1
        inside = (w0 >= 0) & (w1 >= 0) & (w2 >= 0)
        depth = w0 * az + w1 * bz + w2 * cz
        zb = zbuf[r0:r1, c0:c1]
        win = inside & (depth < zb)
        if not win.any():
            continue
        # light faces pointing at the camera side
        n = nrm if nrm @ np.array([0, -math.cos(ELEV), math.sin(ELEV)]) >= 0 else -nrm
        lam = max(0.0, float(n @ LIGHT))
        shade = np.clip(BLUE * f * (0.42 + 0.75 * lam) + 0.10 * max(0.0, float(n @ LIGHT)) ** 8, 0, 1)
        zb[win] = depth[win]
        color[r0:r1, c0:c1][win] = shade
        alpha[r0:r1, c0:c1][win] = 1.0
    img = Image.fromarray(np.dstack([color * 255, alpha * 255]).astype(np.uint8), "RGBA")
    # soft shadow: the arrow's footprint, darkened, blurred, a little down-right
    shadow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    foot = []
    for x, y in OUTLINE:
        p = rot @ np.array([x, y, 0.0])
        sx, sy, _ = project(p)
        foot.append((sx * scale + size / 2 + 0.03 * size, size / 2 - (sy - cyoff) * scale + 0.04 * size))
    sd.polygon(foot, fill=(0, 10, 30, 110))
    shadow = shadow.filter(ImageFilter.GaussianBlur(size * 0.025))
    out = Image.alpha_composite(shadow, img)
    # thin white rim so it reads on any ground
    rim = img.split()[3].filter(ImageFilter.MaxFilter(2 * SS + 1))
    rim_img = Image.new("RGBA", (size, size), (255, 255, 255, 0))
    rim_img.putalpha(rim.point(lambda v: int(v * 0.85)))
    out = Image.alpha_composite(Image.alpha_composite(shadow, rim_img), img)
    return out.resize((CELL, CELL), Image.LANCZOS)


def sheet():
    big = Image.new("RGBA", (CELL * COLS, CELL * (FRAMES // COLS)), (0, 0, 0, 0))
    for i in range(FRAMES):
        frame = render_frame(i * 2 * math.pi / FRAMES)
        big.paste(frame, ((i % COLS) * CELL, (i // COLS) * CELL))
    return big


def arrived():
    """map pin: a blue teardrop with a white rim and a white dot, point at the bottom centre"""
    size = CELL * SS
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    cx, cy, r = size / 2, size * 0.36, size * 0.26
    tip = (cx, size * 0.92)
    d.ellipse([cx - size * 0.12, size * 0.89, cx + size * 0.12, size * 0.95], fill=(0, 10, 30, 90))

    def drop(rad, dy=0.0):
        # round head from the left, over the top, to the right, then down to the point: no crossing edges
        pts = []
        for k in range(-125, 126, 5):
            a = math.radians(k)
            pts.append((cx + rad * math.sin(a), cy + dy - rad * math.cos(a)))
        pts.append((tip[0], tip[1] - (r - rad) * 1.6))
        return pts

    d.polygon(drop(r), fill=(255, 255, 255, 255))
    d.polygon(drop(r * 0.86, 0), fill=(45, 140, 255, 255))
    d.ellipse([cx - r * 0.36, cy - r * 0.36, cx + r * 0.36, cy + r * 0.36], fill=(255, 255, 255, 255))
    return img.resize((CELL, CELL), Image.LANCZOS)


def dot():
    """a soft white dot, tinted in the game"""
    size = 32 * SS
    img = Image.new("RGBA", (size, size), (255, 255, 255, 0))
    d = ImageDraw.Draw(img)
    d.ellipse([size * 0.12, size * 0.12, size * 0.88, size * 0.88], fill=(255, 255, 255, 255))
    img = img.filter(ImageFilter.GaussianBlur(size * 0.03))
    return img.resize((32, 32), Image.LANCZOS)


def icon(sheet_img):
    """temporary launcher icon: the arrow on a dark rounded square (128 px)"""
    size = 128 * SS
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle([0, 0, size - 1, size - 1], radius=size * 0.18, fill=(14, 30, 58, 255))
    d.ellipse([size * 0.1, size * 0.1, size * 0.9, size * 0.9], fill=(24, 52, 96, 255))
    img = img.resize((128, 128), Image.LANCZOS)
    arrow = sheet_img.crop((0, 0, CELL, CELL)).resize((120, 120), Image.LANCZOS)
    img.alpha_composite(arrow, (4, 2))
    return img


def save_tga(img, path):
    img.save(path, format="TGA", rle=False)


if __name__ == "__main__":
    s = sheet()
    save_tga(s, ROOT / "ArrowSheet.tga")
    s.save("/tmp/arrow_sheet.png")
    a = arrived()
    save_tga(a, ROOT / "Arrived.tga")
    a.save("/tmp/arrived.png")
    save_tga(dot(), ROOT / "Dot.tga")
    ic = icon(s)
    # Icon.tga is now the painted icon (art/icon-source.jpg); the rendered one is only a preview
    ic.save("/tmp/icon_rendered.png")
    ic.save("/tmp/icon.png")
    print("ok", s.size, a.size)
