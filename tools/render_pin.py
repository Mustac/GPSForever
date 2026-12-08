"""GPS Forever's own map pin -> Pin.tga (64x64, 32-bit, top-left origin). The tip of the pin is the bottom centre.
A blue teardrop with a bronze rim, a white middle with a small blue GPS arrow, a soft shadow at the tip."""
import math
from PIL import Image, ImageDraw, ImageFilter

S = 8                    # supersampling
W = H = 64 * S
BLUE = (45, 140, 255)
BLUE_DARK = (20, 80, 190)
BRONZE = (209, 173, 115)
BRONZE_DARK = (120, 90, 50)

def pin_shape(cx, cy, r, tip_y):
    """Teardrop: a circle (cx, cy, r) whose sides run down to a point at (cx, tip_y)."""
    pts = []
    d = tip_y - cy
    a = math.asin(r / d)              # tangent angle
    for i in range(0, 361):
        t = math.radians(i)
        # the arc of the circle that is not covered by the tangent lines
        ang = -math.pi / 2 + t
        pts.append((cx + r * math.cos(ang), cy + r * math.sin(ang)))
    circle = pts
    # tangent points
    left = (cx - r * math.cos(a), cy + r * math.sin(a))
    right = (cx + r * math.cos(a), cy + r * math.sin(a))
    return circle, [left, (cx, tip_y), right]

img = Image.new("RGBA", (W, H), (0, 0, 0, 0))

# shadow at the tip
sh = Image.new("RGBA", (W, H), (0, 0, 0, 0))
ImageDraw.Draw(sh).ellipse([W / 2 - 11 * S, H - 7 * S, W / 2 + 11 * S, H - 1 * S], fill=(0, 0, 0, 150))
sh = sh.filter(ImageFilter.GaussianBlur(2 * S))
img = Image.alpha_composite(img, sh)

cx, cy, tip = W / 2, 22 * S, 60 * S
def draw_pin(r, colour, tip_y):
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    circle, tri = pin_shape(cx, cy, r, tip_y)
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=colour)
    d.polygon(tri, fill=colour)
    return layer

img = Image.alpha_composite(img, draw_pin(19 * S, BRONZE_DARK + (255,), tip))           # outer rim shadow
img = Image.alpha_composite(img, draw_pin(18 * S, BRONZE + (255,), tip - 1.5 * S))      # bronze rim
img = Image.alpha_composite(img, draw_pin(15 * S, BLUE_DARK + (255,), tip - 6 * S))     # blue body (dark edge)

# blue body with a light from the top left
body = draw_pin(14 * S, BLUE + (255,), tip - 7.5 * S)
hl = Image.new("RGBA", (W, H), (0, 0, 0, 0))
ImageDraw.Draw(hl).ellipse([cx - 13 * S, cy - 14 * S, cx + 3 * S, cy + 1 * S], fill=(140, 200, 255, 170))
hl = hl.filter(ImageFilter.GaussianBlur(4 * S))
mask = body.split()[3]
hl.putalpha(Image.composite(hl.split()[3], Image.new("L", (W, H), 0), mask))
img = Image.alpha_composite(img, body)
img = Image.alpha_composite(img, hl)

# white middle with a small GPS arrow
mid = Image.new("RGBA", (W, H), (0, 0, 0, 0))
d = ImageDraw.Draw(mid)
r = 7.5 * S
d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(255, 255, 255, 255))
a = [(cx + 4.5 * S, cy - 4.5 * S), (cx - 4.8 * S, cy - 0.5 * S), (cx - 0.6 * S, cy + 0.6 * S), (cx + 0.5 * S, cy + 4.8 * S)]
d.polygon(a, fill=BLUE_DARK + (255,))
img = Image.alpha_composite(img, mid)

img = img.resize((64, 64), Image.LANCZOS)
img.save("Pin.tga")
img.resize((256, 256), Image.NEAREST).save("/tmp/pin_preview.png")
print("Pin.tga written")
