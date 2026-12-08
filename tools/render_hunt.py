"""Render Hunt.tga: the target sign shown instead of the arrow while you are in a monster's hunting area. A ring with
four crosshair ticks and a centre dot, lit from the top left (light grey, so the addon can tint it with the line
colour), a dark outline and a soft dark halo, like Mark.tga."""
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
SIZE, SS = 128, 4
W = SIZE * SS
C = W / 2


def shape():
    m = Image.new("L", (W, W), 0)
    d = ImageDraw.Draw(m)
    r_out, r_in = W * 0.34, W * 0.25
    d.ellipse([C - r_out, C - r_out, C + r_out, C + r_out], fill=255)
    d.ellipse([C - r_in, C - r_in, C + r_in, C + r_in], fill=0)
    t, a, b = W * 0.045, W * 0.08, W * 0.30  # tick half-width, tick from edge, tick length end
    for x0, y0, x1, y1 in [(C - t, a, C + t, b), (C - t, W - b, C + t, W - a), (a, C - t, b, C + t), (W - b, C - t, W - a, C + t)]:
        d.rounded_rectangle([x0, y0, x1, y1], radius=t, fill=255)
    rd = W * 0.06
    d.ellipse([C - rd, C - rd, C + rd, C + rd], fill=255)
    return m


m = shape()
img = Image.new("RGBA", (W, W), (0, 0, 0, 0))
halo = m.filter(ImageFilter.MaxFilter(4 * SS + 1)).filter(ImageFilter.GaussianBlur(3 * SS))
img.paste((0, 0, 0, 255), (0, 0), halo.point(lambda v: int(v * 0.55)))
edge = m.filter(ImageFilter.MaxFilter(2 * SS + 1))
img.paste((18, 18, 22, 255), (0, 0), edge)
# lit from the top left: brightness falls off toward the bottom right
yy, xx = np.mgrid[0:W, 0:W]
shade = 255 - ((xx + yy) / (2 * W)) * 110
shade = np.clip(shade, 120, 255).astype(np.uint8)
body = np.zeros((W, W, 4), np.uint8)
body[..., 0] = body[..., 1] = body[..., 2] = shade
body[..., 3] = 255
img.paste(Image.fromarray(body, "RGBA"), (0, 0), m)
# a thin highlight on the upper left of the ring
hl = Image.new("L", (W, W), 0)
ImageDraw.Draw(hl).arc([C - W * 0.31, C - W * 0.31, C + W * 0.31, C + W * 0.31], 160, 290, fill=200, width=SS * 2)
img.paste((255, 255, 255, 255), (0, 0), Image.fromarray(np.minimum(np.asarray(hl), np.asarray(m)), "L"))
out = img.resize((SIZE, SIZE), Image.LANCZOS)
out.save(ROOT / "Hunt.tga")
bg = Image.new("RGBA", (256, 256), (70, 95, 50, 255))
t = out.resize((256, 256), Image.LANCZOS)
r, g, b, a = t.split()
t = Image.merge("RGBA", (r.point(lambda v: v * 45 // 255), g.point(lambda v: v * 140 // 255), b, a))
bg.alpha_composite(t)
bg.save("/tmp/hunt_tinted.png")
print("ok")
