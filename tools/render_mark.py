"""Render Mark.tga: the bouncing arrow over quest monsters and objects. It points down, has a lit left facet and a
shaded right facet (a ridge down the middle, so it reads as 3D), a dark outline and a soft dark halo for contrast.
Drawn in light grey: the addon tints it with the line colour."""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
SIZE, SS = 64, 8
W = SIZE * SS


def P(x, y):
    return (x * W, y * W)


# arrow pointing down, in 0..1 units
SHAFT_L, SHAFT_R, TOP, NECK = 0.37, 0.63, 0.08, 0.50
HEAD_L, HEAD_R, TIP = 0.12, 0.88, 0.92
OUTLINE = [P(SHAFT_L, TOP), P(SHAFT_R, TOP), P(SHAFT_R, NECK), P(HEAD_R, NECK), P(0.5, TIP),
           P(HEAD_L, NECK), P(SHAFT_L, NECK)]
LEFT = [P(SHAFT_L, TOP), P(0.5, TOP), P(0.5, TIP), P(HEAD_L, NECK), P(SHAFT_L, NECK)]
RIGHT = [P(0.5, TOP), P(SHAFT_R, TOP), P(SHAFT_R, NECK), P(HEAD_R, NECK), P(0.5, TIP)]

img = Image.new("RGBA", (W, W), (0, 0, 0, 0))

# soft dark halo
halo = Image.new("L", (W, W), 0)
ImageDraw.Draw(halo).polygon(OUTLINE, fill=255)
halo = halo.filter(ImageFilter.MaxFilter(4 * SS + 1)).filter(ImageFilter.GaussianBlur(3 * SS))
img.paste((0, 0, 0, 255), (0, 0), halo.point(lambda v: int(v * 0.55)))

# dark outline
edge = Image.new("L", (W, W), 0)
ImageDraw.Draw(edge).polygon(OUTLINE, fill=255)
edge = edge.filter(ImageFilter.MaxFilter(2 * SS + 1))
img.paste((18, 18, 22, 255), (0, 0), edge)

# facets with a top-to-bottom gradient: lit left, shaded right
def facet(poly, top, bottom):
    mask = Image.new("L", (W, W), 0)
    ImageDraw.Draw(mask).polygon(poly, fill=255)
    grad = Image.new("RGBA", (W, W))
    d = ImageDraw.Draw(grad)
    for y in range(W):
        t = y / W
        v = int(top + (bottom - top) * t)
        d.line([(0, y), (W, y)], fill=(v, v, v, 255))
    img.paste(grad, (0, 0), mask)


facet(LEFT, 255, 215)
facet(RIGHT, 175, 128)

# a thin bright ridge line and a highlight along the left edge
d = ImageDraw.Draw(img)
d.line([P(0.5, TOP + 0.02), P(0.5, TIP - 0.04)], fill=(255, 255, 255, 255), width=SS)
d.line([P(SHAFT_L + 0.03, TOP + 0.03), P(SHAFT_L + 0.03, NECK - 0.01)], fill=(255, 255, 255, 200), width=SS)

out = img.resize((SIZE, SIZE), Image.LANCZOS)
out.save(ROOT / "Mark.tga")
out.resize((256, 256), Image.NEAREST).save("/tmp/mark_preview.png")
# preview tinted blue on a grassy background
bg = Image.new("RGBA", (256, 256), (70, 95, 50, 255))
tinted = out.resize((256, 256), Image.LANCZOS)
r, g, b, a = tinted.split()
tinted = Image.merge("RGBA", (r.point(lambda v: v * 45 // 255), g.point(lambda v: v * 140 // 255), b, a))
bg.alpha_composite(tinted)
bg.save("/tmp/mark_tinted.png")
print("ok")
