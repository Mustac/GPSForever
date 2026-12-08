"""Render Area.tga: a soft disc with a faint rim, drawn around each spawn point of the quest goal on the world map
(the hunting area). White: the addon tints it with the line colour."""
from pathlib import Path
import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
N = 64
yy, xx = np.mgrid[0:N, 0:N]
r = np.hypot(xx - (N - 1) / 2, yy - (N - 1) / 2) / (N / 2)
fill = np.clip(1 - r, 0, 1) ** 0.6 * 0.55
rim = np.exp(-((r - 0.9) / 0.05) ** 2) * 0.35
a = np.clip(np.maximum(fill, rim) * (r < 1), 0, 1)
img = np.zeros((N, N, 4), np.uint8)
img[..., :3] = 255
img[..., 3] = (a * 255).astype(np.uint8)
Image.fromarray(img, "RGBA").save(ROOT / "Area.tga")
# preview: a few discs tinted blue on a map-like background, plus an orange dashed patrol
bg = Image.new("RGBA", (300, 200), (176, 150, 110, 255))
disc = Image.fromarray(img, "RGBA").resize((70, 70))
r_, g_, b_, a_ = disc.split()
disc = Image.merge("RGBA", (r_.point(lambda v: 45), g_.point(lambda v: 140), b_.point(lambda v: 255), a_))
for x, y in [(60, 60), (110, 80), (90, 120), (170, 70)]:
    bg.alpha_composite(disc, (x - 35, y - 35))
bg.save("/tmp/area_preview.png")
print("ok")
