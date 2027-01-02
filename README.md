# Poser

An iPhone camera that helps you recreate a photo you like. Pick a reference (or scan where you are to find one that fits), then follow live arrows until your friend, the pose, and the framing line up.

Photos and coaching stay on the phone, except poses someone chooses to share. Saved photos, shots and the profile use iOS file protection, so they can't be read while the phone is locked. Only optional accounts and shared poses go online, through Firebase.

**Accounts:** optional, and connected to the Firebase project `poser-d7d98` by `Poser/FirebaseAccounts.swift`. Email, password and usernames work. The Apple and Google buttons are greyed out until those methods are turned on in Firebase and added to `FirebaseAccounts`. Each account has its own shots, saved poses, stickers and profile on the phone, in `Documents/Accounts`, and logging out hides them (`Poser/Belongings.swift`). They are not uploaded. Usernames are kept in Firestore; after changing `firestore.rules`, run `firebase deploy --only firestore --project poser-d7d98`.

**Shared poses:** people can add one of their shots to Poses. It is off until `config/sharing` in Firestore has `on` set to `true` and a `contact` email, and turning it off hides everything about it right away. Nothing is public until a reviewer adds it on `web/review.html`, and `web/report.html` lets people without the app report a photo. The app side is `Poser/Sharing.swift`, `Poser/FirebaseSharing.swift` and `Poser/SharingView.swift`, and `firestore.rules` decides who can do what.

- **Friends:** someone can send a shot to one friend (`Poser/Friends.swift`, `Poser/FirebaseFriends.swift`, `Poser/FriendsView.swift`). The same switch, 18+ rules, bans and phone check apply. Only the two of them can open the photo. If whoever got it reports it, both lose it and a copy goes to the review page.
- **Picking this up?** [Where it stands, what was decided and what goes wrong](docs/sharing-handoff.md).
- **Set it up:** the rules, index and pages are live at https://poser-d7d98.web.app/review and https://poser-d7d98.web.app/report. After changing them, run `firebase deploy --only firestore,hosting --project poser-d7d98`. To let someone review, add a document to `reviewers` named after their account ID, which the review page shows after they log in.
- **Check on the phone:** nudity, hate and violence are blocked before a photo is sent. [How it works and how well](docs/content-filter.md).
- **Automatic check and email ping:** GitHub runs `Tools/Review/check.py` every 15 minutes. Free models look for nudity, weapons, hate symbols, faces that may be under 18 and more than one face. It turns a photo away only when two models are sure it shows nudity. Everything else waits for a person, with what it found at the top of the review page. It then emails us through Gmail.
  1. Make a normal email account in the Firebase console for the robot, and add a document to `robots` named after its account ID.
  2. Add secrets to the GitHub repository: `ROBOT_EMAIL`, `ROBOT_PASSWORD`, `MAIL_USER` (the Gmail address), `MAIL_PASSWORD` (its 16-character Google App Password), and optionally `MAIL_TO` (comma-separated emails to notify; defaults to `MAIL_USER`).
  3. GitHub stops scheduled jobs after 60 days without a commit. Turn it back on in the Actions tab.
- **Age check:** people are asked to share their age range with Apple's Declared Age Range before their first pose. Only Release builds ask, because the permission in `Poser/Poser.entitlements` has to be turned on for the app's ID in the Apple Developer account.
- **Deploy the rules before a build that has sharing in it,** or deleting an account will fail.
- **Try it without the real server:** `firebase emulators:start --project poser-d7d98` and the debug launch argument `-PoserLocalServer`, or `-PoserDemoAccounts` for a stand-in that adds a pose by itself after a few seconds.
- **Test it:** `firebase emulators:exec --only firestore --project demo-poser "python3 -m unittest Tests/test_firestore_rules.py"` and `python3 -m unittest Tests/test_review_check.py`

## How it works

1. **Pick a photo.** Browse or search the Home feed, import your own from Photos, or scan the place you're in and choose from the closest matches.
2. **Follow the live coach.** The camera shows the reference pose as a 3D figure and one instruction at a time: move back, turn the phone, ask them to turn, fix an arm or leg, find better light.
3. **Review the shot.** You get a pose match score. Tips on what to change are built, but no screen shows them right now.
4. **Keep it.** Every shot is saved in Shots by itself. Settings has a switch to also save them to Photos.

## Run it

The photo library is private. A fresh clone has an empty catalog. For the full feed and photo-dependent tests, restore the authorized `PinterestLibrary` folder into `Poser/` and the optional simulator sample `InspirationPortrait.imageset` into `Poser/Assets.xcassets/` from private storage. Both are ignored by Git. Xcode still includes local assets in builds, so keep unapproved candidates outside the app folder.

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
| `Poser/PinterestLibrary/` | Local reference photos, cutouts, pose data and catalog. Only the folder name is left from Pinterest |
| `web/`, `firestore.rules` | Review and report pages for shared poses, and who can do what |
| `Poser/ContentFilter.swift`, `Tools/ContentFilter/` | Blocks nudity, hate and violence before a photo is shared, and makes the model for it |
| `Tools/Review/` | Automatic check of shared poses and the email ping, run by GitHub |
| `Tools/`, `ReferenceCollection/` | Collection and evaluation tools, and where the references came from |

## More docs

- [Team test](docs/team-test.md): how the four of us try sharing and friends before anyone else
- [Picking up shared poses](docs/sharing-handoff.md): what is unfinished and what to do next
- [Live coaching](docs/live-coaching.md): how tips are chosen, measured results, and what to do next
- [How the photo advice works](docs/photo-advice.md): the model, measured results, limits, and what was tried and dropped
- [Product](PRODUCT.md) and [design system](DESIGN.md)
- [Live coach evaluation](Tools/ShotCoachEvaluation/README.md) and [pose accuracy evaluation](Tools/PoseEvaluation/README.md)
- [Building the photo library](docs/photo-guide.md): what a complete one needs, from scratch
- [Reference library tools](Tools/ReferenceLibrary/README.md) and [Pinterest collection](ReferenceCollection/pinterest/README.md)

## Status

Working: live coach, scene matching and accounts. Shared poses are built but turned off. Tips after the shot and the finishing tip are built, but no screen shows them since the redesign.

Next:

1. Test live coaching ([what to check](docs/live-coaching.md#pick-up-here)), scene matching, the finishing tip, light tips, speed, and heat on a real iPhone, then fix what shows up.
2. [Finish turning on shared poses](docs/sharing-handoff.md#left-to-do-before-sharing-goes-on).
3. Prepare for release: set up the App Store listing, with privacy answers that match `Poser/PrivacyInfo.xcprivacy`, and raise `CURRENT_PROJECT_VERSION` for every upload. The app is iPhone only for now.

**The bundled photos are ours or from Dupe Photos,** used with written permission ([details](ReferenceCollection/dupe/README.md)). The Pinterest photos came out on December 30, 2026, but are still in this repository's history.
