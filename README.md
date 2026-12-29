# Poser

An iPhone camera that helps you recreate a photo you like. Pick a reference (or scan where you are to find one that fits), then follow live arrows until your friend, the pose, and the framing line up.

Photos and coaching stay on the phone, except poses someone chooses to share. Saved photos, shots and the profile use iOS file protection, so they can't be read while the phone is locked. Only optional accounts and shared poses go online, through Firebase.

**Accounts:** optional, and connected to the Firebase project `poser-d7d98` by `Poser/FirebaseAccounts.swift`. Email, password and usernames work. The Apple and Google buttons are greyed out until those methods are turned on in Firebase and added to `FirebaseAccounts`. Each account has its own shots, saved poses, stickers and profile on the phone, in `Documents/Accounts`, and logging out hides them (`Poser/Belongings.swift`). They are not uploaded. Usernames are kept in Firestore; after changing `firestore.rules`, run `firebase deploy --only firestore --project poser-d7d98`.

**Shared poses:** people can add one of their shots to Poses. It is off until `config/sharing` in Firestore has `on` set to `true` and a `contact` email, and turning it off hides everything about it right away. Nothing is public until a reviewer adds it on `web/review.html`. The app side is `Poser/Sharing.swift`, `Poser/FirebaseSharing.swift` and `Poser/SharingView.swift`, and `firestore.rules` decides who can do what.

- **Set it up:** the rules, index and review page are live at https://poser-d7d98.web.app/review.html. After changing them, run `firebase deploy --only firestore,hosting --project poser-d7d98`. To let someone review, add a document to `reviewers` named after their account ID, which the review page shows after they log in.
- **Deploy the rules before a build that has sharing in it,** or deleting an account will fail.
- **Try it without the real server:** `firebase emulators:start --project poser-d7d98` and the debug launch argument `-PoserLocalServer`, or `-PoserDemoAccounts` for a stand-in that adds a pose by itself after a few seconds.
- **Test the rules:** `firebase emulators:exec --only firestore --project demo-poser "python3 -m unittest Tests/test_firestore_rules.py"`

## How it works

1. **Pick a photo.** Browse or search the Home feed, import your own from Photos, or scan the place you're in and choose from the closest matches.
2. **Follow the live coach.** The camera shows the reference pose as a 3D figure and one instruction at a time: move back, turn the phone, ask them to turn, fix an arm or leg, find better light.
3. **Review the shot.** You get a pose match score, up to three tips on what to change, and sometimes one finishing detail.
4. **Keep it.** Add the shot to your Poser profile or save it to Photos. Neither happens automatically for a single shot. A multi-shot plan adds each shot you use to the profile.

## Run it

- Build with an Xcode that includes the iOS 27 SDK. The app runs on iOS 26 and later; only the finishing tip needs iOS 27 with Apple Intelligence on.
- Open `Poser.xcodeproj`, choose your own team under Signing & Capabilities, and run on an iPhone. Live coaching needs a real camera; the simulator shows a sample photo.

Launch arguments: `-PoserDemoProfile` fills an empty profile with sample shots. In debug builds, `-PoserDemoAccounts` uses pretend accounts that never leave the phone.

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
| `Poser/PoseMatcher.swift` | Scores how close two poses are and names what to fix |
| `Poser/BodyReader.swift`, `Poser/PoseBody.swift` | Read a 3D body from a photo or camera frame, and draw it |
| `Poser/ShotCoach.swift` | Tips after the shot, including the finishing tip (no screen shows them since the redesign) |
| `Poser/SceneMatcher.swift`, `Poser/ReferenceSearch.swift` | Match a scanned place to references |
| `Poser/ShotAnalysis.swift`, `Poser/ShotSpec*.swift`, `Poser/ShotGeometry.swift` | Measure pose, light, distance, height, and tilt in a photo |
| `Poser/PinterestLibrary/` | 816 bundled references and their labels |
| `Tools/`, `ReferenceCollection/` | Collection and evaluation tools, and where the references came from |

## More docs

- [Live coaching](docs/live-coaching.md): how tips are chosen, measured results, and what to do next
- [How the photo advice works](docs/photo-advice.md): the model, measured results, limits, and what was tried and dropped
- [Product](PRODUCT.md) and [design system](DESIGN.md)
- [Live coach evaluation](Tools/ShotCoachEvaluation/README.md) and [pose accuracy evaluation](Tools/PoseEvaluation/README.md)
- [Reference library tools](Tools/ReferenceLibrary/README.md) and [Pinterest collection](ReferenceCollection/pinterest/README.md)

## Status

Working: live coach and scene matching. Tips after the shot and the finishing tip are built, but no screen shows them since the redesign.

Next:

1. Test live coaching ([what to check](docs/live-coaching.md#next)), scene matching, the finishing tip, light tips, speed, and heat on a real iPhone, then fix what shows up.
2. Redesign the UI, and save every shot automatically.
3. Prepare for release: replace the bundled photos, add privacy details, set version and iPad settings, set up the App Store listing, and hide the pose percentage.

**The bundled Pinterest photos are for development only.** Their creators and reuse rights are unverified, so they must be replaced before the app is distributed.
