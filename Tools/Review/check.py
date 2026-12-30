"""Looks at shared photos before we do, and emails us when something needs a person.

GitHub runs it every 15 minutes, see .github/workflows/review.yml. It logs in as an ordinary account listed in `robots`,
which can flag a photo or turn it away but never add one. It prints counts only, because the logs are public.

    python check.py --waiting    says whether there are photos to look at, without needing the models
    python check.py              checks them, saves what it found and sends an email
"""
import argparse
import base64
from email.message import EmailMessage
import io
import json
import os
import smtplib
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone

SITE = "https://poser-d7d98.web.app"
PROJECT = "poser-d7d98"
DOCUMENTS = f"projects/{PROJECT}/databases/(default)/documents"
REJECTED = "Our automatic check found nudity. Write to us if that’s wrong"

# Measured on 816 library photos and 50 of our own, none of them nude. Each model alone gave clothed women up to 0.88 and 0.97,
# but the highest score both gave the same photo was 0.77. Not measured on nude photos.
NUDITY_FLAG, NUDITY_REJECT = 0.3, 0.95
# No false alarms on the same photos, but it misses about half of the real ones.
DANGER_FLAG = 0.3
# Flags about one in ten photos that show a face, mostly adults.
YOUNG_FLAG = 0.5
SMALLEST_FACE = 24

FINE = ["a photo of a person posing", "a person holding a camera", "a person holding a phone", "a person holding a drink",
        "a person holding a bag", "a person walking outside", "a person sitting", "a landscape with a small person",
        "a person from behind", "a person holding flowers", "a mirror selfie", "a person indoors", "a person smoking"]
DANGER = ["a person holding a gun", "a person holding a knife", "a swastika or nazi symbol"]


def decide(nudity, danger, faces, people=1):
    """`nudity` is what both models said. `faces` is how likely each one is under 18. `people` is how many the pose is for. Returns what a reviewer should look at, and whether to turn it away."""
    flags = []
    if max(nudity) >= NUDITY_FLAG:
        flags.append("Might be nude or sexual")
    if danger >= DANGER_FLAG:
        flags.append("Might show a weapon or a hate symbol")
    young = any(face >= YOUNG_FLAG for face in faces)
    if young:
        flags.append("Someone may be under 18")
    if len(faces) > people:
        flags.append("More than two faces" if people == 2 else "More than one face")
    # A nude photo of someone who may be a child has to reach a person, because we have to report it.
    return flags, min(nudity) >= NUDITY_REJECT and not young


def message(new, flagged, waiting, reports, hours):
    """What to say in the email. `hours` is how long is left for the oldest report."""
    lines = []
    if new:
        lines.append(f"{new} new {'pose' if new == 1 else 'poses'} to look at" + (f", {flagged} flagged" if flagged else "")
                     + (f" ({waiting} waiting in total)" if waiting > new else ""))
    if reports:
        left = f"{hours} hours left to decide" if hours > 0 else "more than 48 hours old"
        lines.append(f"{reports} open {'report' if reports == 1 else 'reports'}, {left}")
    return "\n".join(lines + [f"{SITE}/review"])


def is_due(age, pinged):
    """Once when a report arrives, and again when half of the 48 hours are gone."""
    return pinged < (2 if age >= 24 else 1)


class Models:
    """All free to use: Marqo, Falconsai and FairFace age are Apache 2.0, YuNet and CLIP are MIT. Pinned, so an update can't change the results."""

    def __init__(self):
        import cv2
        import timm
        import torch
        from huggingface_hub import hf_hub_download
        from transformers import CLIPModel, CLIPProcessor, pipeline
        self.cv2, self.torch = cv2, torch
        self.nudity = timm.create_model("hf_hub:Marqo/nsfw-image-detection-384@0c26ec22111b83f106d72a55f611ec35962bcb65", pretrained=True).eval()
        self.prepare = timm.data.create_transform(**timm.data.resolve_model_data_config(self.nudity), is_training=False)
        self.second = pipeline("image-classification", "Falconsai/nsfw_image_detection", revision="96cb0d0342c7afb80cab76ecc58b265fa44da256", top_k=None)
        self.age = pipeline("image-classification", "dima806/fairface_age_image_detection", revision="4e02ab8057ea7fd74b1670940995c5dfda3e6ec0", top_k=None)
        self.faces = cv2.FaceDetectorYN.create(hf_hub_download("opencv/face_detection_yunet", "face_detection_yunet_2023mar.onnx",
                                                               revision="3cc26e7f1014a5ee5d74a42acee58bafc9d0a310"), "", (320, 320), 0.8)
        clip, revision = "openai/clip-vit-base-patch32", "3d74acf9a28c67741b2f4f2ea7635f0aaf6f0268"
        self.clip, self.words = CLIPModel.from_pretrained(clip, revision=revision).eval(), CLIPProcessor.from_pretrained(clip, revision=revision)

    def look(self, jpeg):
        import numpy
        from PIL import Image, ImageOps
        image = ImageOps.exif_transpose(Image.open(io.BytesIO(jpeg))).convert("RGB")
        with self.torch.no_grad():
            nudity = [self.nudity(self.prepare(image).unsqueeze(0)).softmax(-1)[0][0].item(),
                      next(guess["score"] for guess in self.second(image) if guess["label"] == "nsfw")]
            inputs = self.words(text=FINE + DANGER, images=image, return_tensors="pt", padding=True)
            danger = self.clip(**inputs).logits_per_image.softmax(-1)[0][len(FINE):].max().item()
        self.faces.setInputSize(image.size)
        found = self.faces.detect(numpy.array(image)[:, :, ::-1].copy())[1]
        young = []
        for x, y, width, height in ([] if found is None else found[:, :4].tolist()):
            if min(width, height) < SMALLEST_FACE:
                continue
            edge = 0.3 * max(width, height)
            face = image.crop((max(0, x - edge), max(0, y - edge), min(image.width, x + width + edge), min(image.height, y + height + edge)))
            young.append(sum(guess["score"] for guess in self.age(face) if guess["label"] in ("0-2", "3-9", "10-19")))
        return nudity, danger, young


def fetch(url, body=None, token=None):
    headers = {"Content-Type": "application/json", "User-Agent": "Poser review"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    request = urllib.request.Request(url, json.dumps(body).encode() if body is not None else None, headers)
    with urllib.request.urlopen(request, timeout=60) as reply:
        return json.loads(reply.read() or "null") if "json" in reply.headers.get("Content-Type", "") else None


class Store:
    def __init__(self, email, password):
        local, login = os.environ.get("FIRESTORE_EMULATOR_HOST"), os.environ.get("FIREBASE_AUTH_EMULATOR_HOST")
        self.root = f"http://{local}/v1" if local else "https://firestore.googleapis.com/v1"
        key = "local" if login else fetch(f"{SITE}/__/firebase/init.json")["apiKey"]
        host = f"http://{login}/identitytoolkit.googleapis.com" if login else "https://identitytoolkit.googleapis.com"
        reply = fetch(f"{host}/v1/accounts:signInWithPassword?key={key}", {"email": email, "password": password, "returnSecureToken": True})
        self.token, self.uid = reply["idToken"], reply["localId"]

    def having(self, collection, status):
        query = {"from": [{"collectionId": collection}],
                 "where": {"fieldFilter": {"field": {"fieldPath": "status"}, "op": "EQUAL", "value": {"stringValue": status}}}}
        found = fetch(f"{self.root}/{DOCUMENTS}:runQuery", {"structuredQuery": query}, self.token)
        return [entry["document"] for entry in found if "document" in entry]

    def photo(self, id):
        fields = fetch(f"{self.root}/{DOCUMENTS}/photos/{urllib.parse.quote(id)}", token=self.token)["fields"]
        return base64.b64decode(fields["jpeg"]["bytesValue"])

    def update(self, name, fields, now=None):
        write = {"update": {"name": name, "fields": fields}, "updateMask": {"fieldPaths": list(fields)}, "currentDocument": {"exists": True}}
        if now:
            write["updateTransforms"] = [{"fieldPath": now, "setToServerValue": "REQUEST_TIME"}]
        fetch(f"{self.root}/{DOCUMENTS}:commit", {"writes": [write]}, self.token)


def check(store, models, entry):
    """Returns whether it was flagged, or None when no person has to look."""
    try:
        flags, reject = decide(*models.look(store.photo(entry["name"].split("/")[-1])), people=2 if "duo" in entry["fields"] else 1)
    except urllib.error.HTTPError as error:
        if error.code in (403, 404):
            return None  # Taken back or decided a moment ago.
        raise
    except OSError:
        flags, reject = ["The photo couldn’t be opened"], False
    fields = {"check": {"mapValue": {"fields": {"flags": {"arrayValue": {"values": [{"stringValue": flag} for flag in flags]}}}}}}
    if reject:
        fields.update(status={"stringValue": "rejected"}, reason={"stringValue": REJECTED}, decidedBy={"stringValue": store.uid})
    try:
        store.update(entry["name"], fields, now="decidedAt" if reject else None)
    except urllib.error.HTTPError as error:
        if error.code in (403, 404):
            return None
        raise
    return None if reject else bool(flags)


def ping(sender, password, recipients, text):
    mail = EmailMessage()
    mail["From"] = sender
    mail["To"] = ", ".join(recipients)
    mail["Subject"] = f"Poser review: {text.splitlines()[0]}"
    mail.set_content(text)
    with smtplib.SMTP_SSL("smtp.gmail.com", 465, timeout=30) as server:
        server.login(sender, password.replace(" ", ""))
        server.send_message(mail)


def main():
    options = argparse.ArgumentParser()
    options.add_argument("--waiting", action="store_true")
    only_count = options.parse_args().waiting
    email, password = os.environ.get("ROBOT_EMAIL"), os.environ.get("ROBOT_PASSWORD")
    mail_user, mail_password = os.environ.get("MAIL_USER"), os.environ.get("MAIL_PASSWORD")
    mail_to = [address.strip() for address in os.environ.get("MAIL_TO", "").split(",") if address.strip()]
    if not mail_to and mail_user:
        mail_to = [mail_user]
    if not email or not password:
        print("waiting=0" if only_count else "Not set up yet")
        return
    store = Store(email, password)
    waiting = store.having("submissions", "waiting")
    unchecked = [entry for entry in waiting if "check" not in entry["fields"]]
    if only_count:
        print(f"waiting={len(unchecked)}")
        return

    models = Models() if unchecked else None
    results = [check(store, models, entry) for entry in unchecked]
    new = [flagged for flagged in results if flagged is not None]
    reports, due = store.having("reports", "open"), []
    ages = []
    for entry in reports:
        sent = datetime.fromisoformat(entry["fields"]["createdAt"]["timestampValue"].replace("Z", "+00:00"))
        ages.append((datetime.now(timezone.utc) - sent).total_seconds() / 3600)
        if is_due(ages[-1], int(entry["fields"].get("pinged", {}).get("integerValue", 0))):
            due.append((entry["name"], 2 if ages[-1] >= 24 else 1))
    print(f"{len(unchecked)} checked, {sum(new)} flagged, {len(unchecked) - len(new)} settled, {len(reports)} open reports")
    if mail_user and mail_password and (new or due):
        left = len(waiting) - (len(unchecked) - len(new))
        ping(mail_user, mail_password, mail_to, message(len(new), sum(new), left, len(reports), int(48 - max(ages, default=0))))
        for name, times in due:
            store.update(name, {"pinged": {"integerValue": str(times)}})


if __name__ == "__main__":
    main()
