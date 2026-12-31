"""Works out how the camera was held for every library photo with GeoCalib and writes PinterestLibrary/tilts.json.

Setup, with Python 3.11 (GeoCalib doesn't run on the newest torch):
    pip install torch==2.6.0 torchvision==0.21.0 "numpy<2.3" pillow git+https://github.com/cvg/GeoCalib
Run it whenever photos in Poser/PinterestLibrary change:
    python Tools/ReferenceLibrary/tilts.py Poser/PinterestLibrary

The code is Apache 2.0 and the weights are CC BY 4.0, by Veicht, Sarlin, Lindenberger and Pollefeys.
"""
import json
import math
import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import torch
from geocalib import GeoCalib
from PIL import Image, ImageOps
from torchvision.transforms.functional import to_tensor

# Checked against the tilt 29 iPhone photos recorded: at most 5 degrees off when it was sure to within 7.
MOST_UNSURE = 8


def read(paths):
    torch.set_num_threads(2)
    model = GeoCalib().eval()
    tilts = {}
    for path in paths:
        image = ImageOps.exif_transpose(Image.open(path)).convert("RGB")
        image.thumbnail((1024, 1024))
        with torch.no_grad():
            result = model.calibrate(to_tensor(image))
        if math.degrees(float(result["pitch_uncertainty"])) > MOST_UNSURE:
            continue
        tilts[path.stem] = {
            "pitchDegrees": round(math.degrees(float(result["gravity"].rp.flatten()[1])), 1),
            "focalHeights": round(0.5 / math.tan(float(result["camera"].vfov) / 2), 3),
        }
    return tilts


if __name__ == "__main__":
    library = Path(sys.argv[1])
    photos = sorted((library / "images").glob("*.jpg"))
    tilts = {}
    with ProcessPoolExecutor(4) as pool:
        for part in pool.map(read, [photos[start::4] for start in range(4)]):
            tilts.update(part)
    (library / "tilts.json").write_text(json.dumps(tilts, indent=0, sort_keys=True) + "\n")
    print(f"{len(tilts)} of {len(photos)} photos")
