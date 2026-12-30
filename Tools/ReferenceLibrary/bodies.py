"""Works out the 3D body in every library photo with Meta's SAM 3D Body and writes PinterestLibrary/bodies.json.

Run it again whenever the photos or stickers change. About 0.4 s a photo on an M5 Pro. Set up once, outside this repo:

    git clone https://github.com/facebookresearch/sam-3d-body
    git clone https://github.com/facebookresearch/dinov3
    uv venv -p 3.12 && uv pip install torch==2.8.0 torchvision==0.23.0 safetensors opencv-python-headless pillow-heif \\
        einops roma yacs omegaconf timm pytorch-lightning braceexpand scikit-image termcolor torchmetrics pandas \\
        pyobjc-framework-Vision

The weights are the Hugging Face repo mlx-community/sam-3d-body-dinov3-bf16, Meta's released weights under other
names. mhr_model.pt comes in assets.zip at github.com/facebookresearch/MHR/releases.

    python bodies.py Poser/PinterestLibrary --code sam-3d-body --dinov3 dinov3 --weights <folder> --mhr mhr_model.pt
"""
import argparse
import builtins
import json
import os
import sys
from pathlib import Path

import cv2
import numpy as np
import torch
from PIL import Image
from pillow_heif import register_heif_opener

# Shoulders, elbows, wrists, hips, knees and ankles, left then right, in the order Body3D reads them.
JOINTS = [5, 6, 7, 8, 62, 41, 9, 10, 11, 12, 13, 14]
HIPS, EARS = [9, 10], [3, 4]


def original_weights(folder):
    """Undoes the renaming in conversion.json so the weights fit Meta's own code."""
    from safetensors import safe_open
    notes = json.loads((folder / "conversion.json").read_text())
    weights, rows = {}, {}
    with safe_open(folder / "model.safetensors", "pt") as file:
        for name, note in notes["tensors"].items():
            if name.startswith("head_pose.body_model."):
                continue
            tensor, source, changes = file.get_tensor(name), note["source"], note["transform"]
            if "conv_oihw_to_ohwi" in changes:
                tensor = tensor.permute(0, 3, 1, 2).contiguous()
            if "int64_to_int32" in changes:
                tensor = tensor.long()
            if isinstance(source, list):
                source = source[0]
            if "rows" in note:
                rows.setdefault(source, {})[note["rows"][0]] = tensor
            else:
                weights[source] = tensor
    for source, parts in rows.items():
        first, second, third = 0, 1280, 2560
        if source.endswith(".bias"):
            parts.setdefault(second, torch.zeros_like(parts[first]))
        weights[source] = torch.cat([parts[first], parts[second], parts[third]])
        if source.endswith(".bias"):
            weights[source + "_mask"] = torch.ones_like(weights[source])
    for name, reason in notes["skipped"].items():
        if reason.startswith("duplicate: bit-identical to "):
            source = reason.split("identical to ")[1].split()[0].strip(",;")
            if source in weights:
                weights.setdefault(name, weights[source].clone())
    return weights


def load(options):
    os.environ["MOMENTUM_ENABLED"] = "0"
    sys.path.insert(0, str(options.code))
    # Meta's code assumes an NVIDIA card.
    torch.Tensor.cuda = lambda tensor, *_, **__: tensor.to("mps")
    hub = torch.hub.load
    torch.hub.load = lambda repo, name, source=None, **rest: hub(str(options.dinov3), name, source="local", **rest)
    import sam_3d_body.sam_3d_body_estimator as estimator
    from sam_3d_body.models.meta_arch import SAM3DBody
    from sam_3d_body.utils.config import get_config

    config = get_config(str(options.weights / "model_config.yaml"))
    config.defrost()
    config.MODEL.MHR_HEAD.MHR_MODEL_PATH = str(options.mhr)
    config.freeze()
    model = SAM3DBody(config).eval()
    result = torch.nn.Module.load_state_dict(model, original_weights(options.weights), strict=False)
    unknown = [name for name in result.missing_keys if ".mhr." not in name and "_ori" not in name and "mask_token" not in name]
    if unknown or result.unexpected_keys:
        sys.exit(f"The weights don't fit the code: missing {unknown[:5]}, unexpected {result.unexpected_keys[:5]}")

    rig = model.head_pose.mhr

    class RigOnCPU(torch.nn.Module):
        def forward(self, *values):
            return tuple(out.to("mps") for out in rig(*[None if v is None else v.float().cpu() for v in values]))

    model.head_pose.mhr = RigOnCPU()
    model.head_pose_hand.mhr = None
    move = estimator.recursive_to
    estimator.recursive_to = lambda value, device: move(value, "mps" if device == "cuda" else device)
    return estimator.SAM3DBodyEstimator(model.to("mps"), config)


def read(estimator, photo, box, mask):
    say, builtins.print = builtins.print, lambda *_, **__: None
    try:
        return estimator.process_one_image(photo, bboxes=np.array([box], np.float32), inference_type="body",
                                           masks=None if mask is None else mask[None])[0]
    finally:
        builtins.print = say


def largest_person(path, width, height):
    """Where Apple finds the biggest person, or the whole photo."""
    import Vision
    from Foundation import NSURL
    request = Vision.VNDetectHumanRectanglesRequest.alloc().init()
    request.setUpperBodyOnly_(False)
    handler = Vision.VNImageRequestHandler.alloc().initWithURL_options_(NSURL.fileURLWithPath_(str(path)), None)
    handler.performRequests_error_([request], None)
    boxes = [person.boundingBox() for person in request.results() or []]
    if not boxes:
        return [0, 0, width, height]
    box = max(boxes, key=lambda box: box.size.width * box.size.height)
    left, bottom = box.origin.x, box.origin.y
    return [left * width, (1 - bottom - box.size.height) * height, (left + box.size.width) * width, (1 - bottom) * height]


def body(estimator, library, name, frame):
    photo = cv2.cvtColor(cv2.imread(str(library / "images" / f"{name}.jpg")), cv2.COLOR_BGR2RGB)
    height, width = photo.shape[:2]
    mask = None
    if frame:
        x, y, w, h = round(frame[0] * width), round(frame[1] * height), round(frame[2] * width), round(frame[3] * height)
        sticker = Image.open(library / "stickers" / f"{name}.heic").convert("RGBA").resize((w, h))
        shape = Image.new("L", (width, height))
        shape.paste(sticker.getchannel("A"), (x, y))  # cutouts can start outside the photo
        mask = (np.asarray(shape) > 127).astype(np.uint8)
        rows, columns = np.where(mask.any(1))[0], np.where(mask.any(0))[0]
        box = [columns[0], rows[0], columns[-1] + 1, rows[-1] + 1]
    else:
        box = largest_person(library / "images" / f"{name}.jpg", width, height)
    result = read(estimator, photo, box, mask)
    for _ in range(3):  # without a sticker the person can be tiny, so look closer until the box fits
        points = result["pred_keypoints_2d"][:21]
        low, high = points.min(0), points.max(0)
        size = (high - low).max()
        if size > 0.45 * max(box[2] - box[0], box[3] - box[1]):
            break
        x, y = (low + high) / 2
        box = [max(x - size, 0), max(y - size, 0), min(x + size, width), min(y + size, height)]
        result = read(estimator, photo, box, mask)

    flat, solid = result["pred_keypoints_2d"], result["pred_keypoints_3d"]
    hips = solid[HIPS, 2].mean()
    values = []
    for spots in [[joint] for joint in JOINTS] + [EARS]:
        x, y = flat[spots].mean(0)
        values += [round(float(x / width), 4), round(float(y / height), 4), round(float(hips - solid[spots, 2].mean()), 3)]
    values.append(round(float(result["focal_length"] / (result["pred_cam_t"][2] + hips) / height), 4))
    ears = (solid[EARS[0]] - solid[EARS[1]]) * [1, -1, -1]
    return values + [round(float(component), 4) for component in ears]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("library", type=Path)
    for name in ("code", "dinov3", "weights", "mhr"):
        parser.add_argument(f"--{name}", type=Path, required=True)
    parser.add_argument("--output", type=Path, help="defaults to bodies.json in the library")
    parser.add_argument("--only", nargs="*", help="photo names, to try a few")
    options = parser.parse_args()
    register_heif_opener()
    frames = json.loads((options.library / "stickers.json").read_text())
    estimator = load(options)
    names = options.only or sorted(path.stem for path in (options.library / "images").glob("*.jpg"))
    bodies = {}
    for index, name in enumerate(names):
        bodies[name] = body(estimator, options.library, name, frames.get(name))
        if index % 50 == 0:
            print(f"{index} of {len(names)}", flush=True)
    output = options.output or options.library / "bodies.json"
    output.write_text(json.dumps(bodies, separators=(",", ":")))


if __name__ == "__main__":
    main()
