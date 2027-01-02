# Picking up shared poses

Written December 29, 2026 for whoever works on this next, person or agent. How it works and how to set it up is in the [README](../README.md) under "Shared poses". This page is the rest: where things stand, what was decided, and what goes wrong. Delete it once sharing is on.

## Where things stand

- **On `main`:** everything below. The app, web pages, rules and automatic check are all there.
- **Live on Firebase (`poser-d7d98`):** the index, review page, report page and rules are deployed, though `firestore.rules` and `web/review.html` need a redeploy. **Duo sharing and the taken down page don't work until that is done** (`firebase deploy --only firestore,hosting --project poser-d7d98`) after merging Steps into Street.
- **Sharing is off.** `config/sharing` doesn't exist yet, so the app shows nothing about it.

| What | Where |
| --- | --- |
| 36 of our own photos (69 until December 30, 2026). Nathan confirmed everyone in them is fine with them being public. | `Poser/PinterestLibrary` (`own-*`), `Tools/ReferenceLibrary/add_photos.swift` |
| Report page and review page | `web/`, `firebase.json` |
| Automatic check and email ping | `Tools/Review/`, `.github/workflows/review.yml`, `robots` in `firestore.rules` |
| Apple's age question | `AgeAnswer` in `Poser/Sharing.swift`, `ShareRules` in `Poser/SharingView.swift`, `Poser/Poser.entitlements` |
| "Grass" is now "Nature" | Only the name people see. The stored value is still `grass`, so don't change it in Firestore or the rules. |

## Waiting on Nathan

1. **Support Gmail:** create the shared Gmail, turn on 2-Step Verification and generate an App Password for `MAIL_USER` / `MAIL_PASSWORD`.
2. **His phone:** building to it is fine again. The coaching work is on `main` now, so build from there or later.

## Left to do before sharing goes on

In order:

1. Create the shared support Gmail and generate a Google App Password.
2. Make the robot account and add the GitHub secrets (`ROBOT_EMAIL`, `ROBOT_PASSWORD`, `MAIL_USER`, `MAIL_PASSWORD`, and optionally `MAIL_TO`). Steps are in the README. GitHub runs the job every 15 minutes, but it does nothing until then.
3. Add the four of us to `reviewers`.
4. Turn on Declared Age Range for the app's ID, with a paid Apple Developer account.
5. Set `config/sharing` to `on: true` with that email as `contact`, and try it with just us first.

Good to have later: a push notification when a pose is decided (today it's a notice in the app), our own Café photos, and protection against someone flooding us with fake reports.

## When sharing says no

Each has its own page in the app. A notice in Poses opens the right one.

| What happened | What the server keeps |
| --- | --- |
| Not added | The submission with status `rejected` and a reason |
| Hidden after a report | Status `hidden`, until a reviewer decides |
| Taken down | Status `removed` with a reason. The pose and photo are deleted |
| Can't share anymore | A document in `bans` |
| Under 18, or sharing switched off while sending | Nothing |
| Blocked on the phone before sending ([how](content-filter.md)) | Nothing |

Never tell whoever shared a photo that someone in it reported it. With two people in it, that names them. The reasons on the review page are worded for that.

Duo poses have `duo` (`tall` or `wide`) on the submission and pose, and `pair` with both bodies next to the photo.

## Decided, so don't reopen

- Adults only, both the person sharing and everyone in the photo.
- A person approves every photo. The automatic check only flags, or turns away clear nudity. Since December 30 the phone also blocks clear nudity, hate and violence before sending ([details](content-filter.md)).
- One "I'm in this photo" report from the app hides the photo right away. A web report can't, because it only describes the photo.
- The name shows when you hold a card, never under it. No likes, comments or followers.
- Friends have to say yes before anyone can send them a photo (January 1, 2027). People are found by their exact username, and nobody is told when they are blocked. Ending a friendship deletes the photos they sent each other. No reviewer sees a private photo unless whoever got it reports it, so only the phone checks those before they are sent.
- No lawyer. This is four college students, so only suggest things that are free or a few dollars and that four people can keep up with.
- The Pinterest photos came out of the app on December 30, 2026.

## What was tested, and what wasn't

Passing on December 29: 234 app unit tests (2 skipped), 11 rules tests, 5 tests of the automatic check, and a Release build for the simulator. On a local copy of Firebase, a web report, the robot, one chat ping per event, automatic rejection, "Add all" and taking a photo down all worked in a real browser.

Not tested:

- The job running on GitHub.
- Anything end to end against the real Firebase project.
- Apple's real age prompt with an Apple Account signed in. In the simulator it returns an error, and the app then relies on the 18 or older rule people agree to.
- The nudity models on nude photos.
- Shared cards with stickers on a real iPhone. Simulators can't cut stickers out.

## How the automatic check was tuned

Measured on 816 library photos and 50 of our own, none of them nude.

- **Nudity:** one model alone scored clothed women up to 0.88, the other up to 0.97. The highest score both gave the same photo was 0.77, so a photo is only turned away when both reach 0.95. Don't go back to one model.
- **Weapons and hate symbols:** no false alarms on the library, but it caught only about half of the test photos that had a weapon. The list of ordinary descriptions in `FINE` is what stops cameras from being read as guns.
- **Under 18:** flags about one in ten photos that show a face, mostly adults. A nude photo of someone who looks young always goes to a person, because it may have to be reported.
- About 9 in 10 normal photos had nothing flagged.

## Things that go wrong

- Apple's age question never returns in a build without its permission, so "Agree" would spin forever. That is why Debug builds skip it.
- Phone builds here use a free Apple team, which may not be able to sign that permission. It is set for Release only.
- A simulator build has to be signed (`CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual`) or Firebase login fails.
- Logins survive reinstalling the app in a simulator. Clear them with `xcrun simctl keychain <id> reset`.
- The Firebase emulators need Java, which isn't installed on Nathan's Mac. Unpacking a Temurin JRE anywhere and setting `JAVA_HOME` is enough.
- The project has no paid file storage, so photos live in Firestore documents under 900 KB. The free plan's daily limits are shared with accounts.
- `Poser.xcodeproj` is edited by hand to match `project.yml`. XcodeGen wasn't used.
- Check that nobody changed the live rules before deploying. Aarush runs the Firebase side.
