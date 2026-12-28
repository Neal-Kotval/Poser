# Poser

An iPhone camera that helps you recreate a photo you like. Pick a reference (or scan where you are to find one that fits), then follow live arrows until your friend, the pose, and the framing line up.

Everything runs on the phone. There is no server, account, or API key.

## How it works

1. **Pick a photo.** Browse or search the Home feed, import your own from Photos, or scan the place you're in and choose from the closest matches.
2. **Follow the live coach.** The camera shows an outline of the reference pose and one instruction at a time: step back, aim left, turn, fix the pose, move into better light. You can drag and pinch the outline to change where the person should stand.
3. **Review the shot.** You get a pose match score, up to three tips on what to change, and sometimes one finishing detail.
4. **Keep it.** Add the shot to your Poser profile or save it to Photos. Neither happens automatically for a single shot. A multi-shot plan adds each shot you use to the profile.

## Run it

- Build with an Xcode that includes the iOS 27 SDK. The app runs on iOS 26 and later; only the finishing tip needs iOS 27 with Apple Intelligence on.
- Open `Poser.xcodeproj`, choose your own team under Signing & Capabilities, and run on an iPhone. Live coaching needs a real camera; the simulator shows a sample photo.

Launch arguments: `-PoserDemoProfile` fills an empty profile with sample shots, and `-PoserCoachArrow stepBack` shows an arrow without a live camera (debug builds).

Unit tests:

```sh
xcodebuild test -project Poser.xcodeproj -scheme Poser \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -only-testing:PoserTests CODE_SIGNING_ALLOWED=NO
```

Python tool tests, after installing `Tools/ReferenceLibrary/requirements.txt`:

```sh
python3 -m unittest discover -s Tests -p 'test_*.py'
```

## Where things are

| Path | What it does |
| --- | --- |
| `Poser/HomeView.swift` | Tabs, Home feed, scan results, shot plan, review |
| `Poser/Camera.swift` | Camera session, viewfinder, arrows, pose outline |
| `Poser/ProfileView.swift` | Profile, shot history, progress |
| `Poser/Design.swift` | Colors, spacing, type, glass |
| `Poser/LiveCoach.swift` | Reads camera frames and picks the instruction |
| `Poser/PoseMatcher.swift` | Scores how close two poses are |
| `Poser/ShotCoach.swift` | Tips after the shot, including the finishing tip |
| `Poser/SceneMatcher.swift`, `Poser/ReferenceSearch.swift` | Match a scanned place to references |
| `Poser/ShotAnalysis.swift`, `Poser/ShotSpec*.swift`, `Poser/ShotGeometry.swift` | Measure pose, light, distance, height, and tilt in a photo |
| `Poser/PinterestLibrary/` | 816 bundled references and their labels |
| `Tools/`, `ReferenceCollection/` | Collection and evaluation tools, and where the references came from |

## More docs

- [How the photo advice works](docs/photo-advice.md): the model, measured results, limits, and what was tried and dropped
- [Product](PRODUCT.md) and [design system](DESIGN.md)
- [Live coach evaluation](Tools/ShotCoachEvaluation/README.md) and [pose accuracy evaluation](Tools/PoseEvaluation/README.md)
- [Reference library tools](Tools/ReferenceLibrary/README.md) and [Pinterest collection](ReferenceCollection/pinterest/README.md)

## Status

Working: live coach, scene matching, tips after the shot, finishing tip.

Next:

1. Test scene matching, the finishing tip, light tips, speed, and heat on a real iPhone, then fix what shows up.
2. Redesign the UI, and save every shot automatically.
3. Prepare for release: replace the bundled photos, add privacy details, set version and iPad settings, set up the App Store listing, and hide the pose percentage.

**The bundled Pinterest photos are for development only.** Their creators and reuse rights are unverified, so they must be replaced before the app is distributed.
