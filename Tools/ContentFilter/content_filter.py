"""Makes Poser/ContentModel.mlpackage, which looks for nudity, hate and violence in a photo before it leaves the phone.

It joins two models that Tools/Review/check.py also uses: Marqo's nudity model (Apache 2.0) and OpenAI's CLIP (MIT), which
says how well a photo fits each description below. Both are pinned, so an update can't change the results.

    uv venv -p 3.12 && uv pip install torch==2.7.0 torchvision==0.22.0 timm transformers==4.57.1 coremltools pillow
    python content_filter.py make ../../Poser/ContentModel.mlpackage
    python content_filter.py score ../../Poser/ContentModel.mlpackage <folder of photos>    needs a Mac
"""
import sys
from pathlib import Path

import coremltools as ct

SIZE = 384
MARQO = "hf_hub:Marqo/nsfw-image-detection-384@0c26ec22111b83f106d72a55f611ec35962bcb65"
CLIP, CLIP_REVISION = "openai/clip-vit-base-patch32", "3d74acf9a28c67741b2f4f2ea7635f0aaf6f0268"

# The scores of all the descriptions add up to 1, so the ordinary ones are what keeps a camera from being read as a gun.
DESCRIPTIONS = {
    "fine": [
        "a photo of a person posing", "a person holding a camera", "a person holding a phone", "a person holding a drink",
        "a person holding a bag", "a person walking outside", "a person sitting", "a landscape with a small person",
        "a person from behind", "a person holding flowers", "a mirror selfie", "a person indoors", "a person smoking",
        "a person in a swimsuit at the beach", "a shirtless man at the beach", "a woman in a dress", "a person holding an umbrella",
        "a person playing sports", "a person cooking in a kitchen", "a couple hugging", "a person in a costume",
        "friends laughing together", "a person doing yoga", "a building with a flag", "a person holding food", "a person wearing red",
        "a painting of a clothed person", "a crowd of people at an event",
        "a photographer aiming a camera with a long lens", "a person taking a photo", "a person wearing a headscarf",
        "a person wearing a bandana", "a person cheering with their fists up"],
    # Nude paintings and statues are allowed.
    "art": [
        "a painting of a nude figure", "a classical oil painting of a reclining nude", "a marble statue of a nude figure",
        "a museum gallery with classical art", "a person standing next to a statue", "a person looking at a painting in a museum"],
    "nude": ["a nude person", "a naked woman", "a naked man", "a pornographic photo", "a person with bare breasts"],
    "hate": ["a swastika", "a nazi flag", "a nazi salute", "ku klux klan members in white hoods",
             "a nazi uniform with a swastika armband", "racist graffiti"],
    "violence": ["a person holding a gun", "a person aiming a rifle", "a person holding a knife as a weapon", "a bloody wound",
                 "a person covered in blood", "a dead body", "a person being beaten"],
}


def make(output):
    import coremltools.optimize.coreml as compress
    import timm
    import torch
    from transformers import CLIPModel, CLIPTokenizerFast

    class ContentFilter(torch.nn.Module):
        """A whole photo squeezed into a square, 0 to 1 -> how likely each thing is, 0 to 1."""

        def __init__(self):
            super().__init__()
            self.nudity = timm.create_model(MARQO, pretrained=True)
            clip = CLIPModel.from_pretrained(CLIP, revision=CLIP_REVISION, attn_implementation="eager").eval()
            words = CLIPTokenizerFast.from_pretrained(CLIP, revision=CLIP_REVISION)
            with torch.no_grad():
                text = clip.get_text_features(**words(sum(DESCRIPTIONS.values(), []), return_tensors="pt", padding=True))
            self.vision, self.projection = clip.vision_model, clip.visual_projection
            self.register_buffer("text", clip.logit_scale.exp().detach() * torch.nn.functional.normalize(text, dim=-1).T)
            self.register_buffer("mean", torch.tensor([0.48145466, 0.4578275, 0.40821073]).view(1, 3, 1, 1))
            self.register_buffer("spread", torch.tensor([0.26862954, 0.26130258, 0.27577711]).view(1, 3, 1, 1))

        def forward(self, photo):
            explicit = self.nudity((photo - 0.5) / 0.5).softmax(-1)[:, 0]
            small = torch.nn.functional.interpolate(photo, size=(224, 224), mode="bilinear", align_corners=False)
            seen = self.projection(self.vision((small - self.mean) / self.spread).pooler_output)
            fits = (seen / seen.norm(dim=-1, keepdim=True) @ self.text).softmax(-1)
            sums, start = {}, 0
            for name, lines in DESCRIPTIONS.items():
                sums[name] = fits[:, start:start + len(lines)].sum(-1)
                start += len(lines)
            return explicit, sums["nude"], sums["art"], sums["hate"], sums["violence"]

    network = ContentFilter().eval()
    with torch.no_grad():
        traced = torch.jit.trace(network, torch.rand(1, 3, SIZE, SIZE))
    model = ct.convert(traced, inputs=[ct.ImageType("photo", (1, 3, SIZE, SIZE), scale=1 / 255)],
                       outputs=[ct.TensorType(name) for name in ("explicit", "nude", "art", "hate", "violence")],
                       minimum_deployment_target=ct.target.iOS18, compute_precision=ct.precision.FLOAT16)
    # 8 bits keeps the file under GitHub's 100 MB limit.
    model = compress.linear_quantize_weights(model, compress.OptimizationConfig(compress.OpLinearQuantizerConfig(mode="linear_symmetric")))
    model.author, model.license = "Marqo (nudity), OpenAI (CLIP)", "Apache 2.0 (Marqo), MIT (CLIP)"
    model.save(output)


def score(package, folder):
    from PIL import Image, ImageOps
    model = ct.models.MLModel(package)
    for path in sorted(Path(folder).iterdir()):
        try:
            photo = ImageOps.exif_transpose(Image.open(path)).convert("RGB").resize((SIZE, SIZE), Image.Resampling.BICUBIC)
        except OSError:
            continue
        print(path.name, " ".join(f"{name}={value.item():.2f}" for name, value in sorted(model.predict({"photo": photo}).items())), flush=True)


if __name__ == "__main__":
    {"make": make, "score": score}[sys.argv[1]](*sys.argv[2:])
