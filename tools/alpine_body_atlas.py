"""Pack Alpine paint and glass data for the shared Godot livery shader."""
import json
from pathlib import Path
import sys

import numpy as np
from PIL import Image, ImageColor

work = Path(sys.argv[1])
catalog = json.loads((Path(__file__).resolve().parents[1] / "game/data/vehicles/liveries.json").read_bytes())
ids = np.asarray(Image.open(work / "ids.png").convert("RGB"))
paint = ids[..., 0] > 191
glass = (ids[..., 0] > 63) & ~paint
assert paint.mean() > .1 and glass.mean() > .01
data = np.full((*paint.shape, 4), 255, np.uint8)
data[..., 0] = paint * 255
data[..., 1:3] = ids[..., 1:3]
Image.fromarray(data).save(work / "rt-alpine-a110_livery_data.png")
Image.fromarray((glass * 255).astype(np.uint8)).convert("RGB").save(work / "rt-alpine-a110_glass_reflection.png")

# Retain small trim islands at full resolution. Quantize the atlas in sRGB.
neutral = np.asarray(Image.open(work / "neutral.png").convert("RGB"), dtype=np.float32)
bayer = np.array([[0,8,2,10], [12,4,14,6], [3,11,1,9], [15,7,13,5]])
noise = np.tile((bayer - 7.5) / 16, (256, 256))[..., None] * .7
for swatch in catalog["liveries"]:
    rgb = neutral.copy()
    rgb[paint] *= np.array(ImageColor.getrgb(swatch["hex"])) / 255
    steps = np.clip(np.rint(rgb * (31 / 255) + noise), 0, 31)
    Image.fromarray(np.rint(steps * (255 / 31)).astype(np.uint8)).save(work / f"alpine_{swatch['id']}.png")
print("Paint", paint.mean(), "glass", glass.mean(), "variants", len(catalog["liveries"]))
