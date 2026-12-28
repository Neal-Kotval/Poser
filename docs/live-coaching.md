# Live coaching

How the camera decides what to say, what was measured, and what to do next. Last updated December 28, 2026, when coaching moved from Apple's joints to 3D bodies.

## Picking this up in another worktree

`nathanbai50/live-guidance` is an older point on the same line of history as `nathanbai50/ui-redesign`, so it can move straight up to it:

```sh
git merge --ff-only nathanbai50/ui-redesign
```

Two things to know first:

- On December 28 that worktree had an uncommitted change to `Poser.xcodeproj/project.pbxproj`, which will block the merge. It holds the signing team and bundle ID for running on Nathan's phone, and the rest is file entries in a different order. Note those two settings, restore the file, merge, then set them again under Signing & Capabilities. Don't take the old file over the new one, since it is missing the files added since.
- The big body model isn't in git. Copy `BodyFeatures.mlmodelc` and `BodyJoints.mlmodelc` from `Poser/BodyModels` in the `ui-redesign` worktree, or make them again ([steps](../Poser/BodyModels/README.md)). Without them the app still builds, but imported photos get a rougher pose.

## How a frame becomes a tip

1. **The photo is read once.** `AnalysisService.analyze` fills `ShotSpec.body` with the exact pose from SAM 3D Body. Library poses are made ahead of time in `bodies.json`, and imports are read on the phone. It also fills `ShotSpec.quickBody`: the same photo read by InstantHMR, the small model the live camera uses.
2. **The camera is read about three times a second.** `LiveFrameAnalyzer` finds the person with Apple Vision (joints and outline), then `BodyReader.quickly` reads their 3D body with InstantHMR.
3. **The two are compared.** `PoseMatcher.compare(references:live:seen:)` compares limb directions in 3D and returns a score, the worst limb, how far they should turn, and whether the phone should be higher or lower. 85 or more counts as matched.
4. **One tip is chosen.** `LiveCoach.evaluate` returns the first problem in this order:

| Order | Problem | Based on |
| --- | --- | --- |
| 1 | Nobody in view, or the phone is tilted over 12° | Vision, motion sensors |
| 2 | Cut off, off center, too close or too far | Outline, or the 3D body when they are cut off or in another pose |
| 3 | Phone slightly tilted | Motion sensors |
| 4 | Facing the wrong way by over 25° | 3D body |
| 5 | Phone too high or low by over 15° | 3D body |
| 6 | Arm, leg, lean or shoulders | 3D body |
| 7 | Light | Brightness of the face and background |

A tip has to win two readings in a row before it replaces the one showing. Limits are in `CoachTolerances`.

`CoachInstruction.shootText` is the line people see. The screen draws arrows only for left, right, and the limb to fix.

## Rules worth keeping

- **Compare twice.** InstantHMR makes the same kind of mistake on the same kind of photo. Comparing it only with the exact pose gave a false tip on 40% of retakes of the same photo. A difference now has to show against both `body` and `quickBody`, which brought that to 6%.
- **Give guesses more room.** Joints Vision didn't find get 25° of extra room.
- **Turn and phone height come before limbs.** From the wrong side or height, every limb looks wrong.
- **Leaning isn't camera height.** The phone height tip only appears if tipping the whole body back makes the pose fit better.
- **Left and right are the body model's.** Vision sometimes swaps them from behind, so its names aren't used for tips or the highlighted limb.
- **Keep InstantHMR on the GPU.** On an iPhone 18 Pro the Neural Engine took 28 s to load after an install and 6 s on later launches. The GPU took 7 s and about 1 s. Each frame takes about 14 ms either way.

If no 3D body can be read, the older flat comparison of Vision's joints (`compare(reference:live:)`) still runs.

## Measured

On a Mac, using still library photos. SAM 3D Body's pose counts as the right answer, so its own mistakes don't show up here.

`Tools/ShotCoachEvaluation/run.sh pairs` (392 photos, 1,564 pairs, about 30 s):

| | Vision joints | 3D body |
| --- | --- | --- |
| People it can read | 77% | 98% |
| False pose tip on a retake of the same photo | 7% | 6% |
| False pose tip on another photo of the same pose | 24% | 21% |
| Clearly different pose called fine | 11% | 7% |
| Wording right when it picks the right joint | 52% | 82% |

`Tools/ShotCoachEvaluation/run.sh 80` (known problems added to photos, about 1 minute) compares the whole coach with the version before this change. Correct first tips were equal or better on 9 of 10 checks. The unchanged photo went from 75 to 74 of 80, though "take the shot" appeared on 73 of them instead of 61.

On an iPhone 18 Pro, one full reading took 30 ms (34 ms before).

## Not tested yet

- A real shoot. Everything above is still photos, so movement, jitter and heat over a long session are unknown.
- Older iPhones.
- Two tests need a phone and are skipped in the simulator: `testAnImportGetsTheLibrarysPose` and `testBundledFullBodyReferenceProducesOutlineOnDevice`.
- The phone height tip is the weakest. It never pointed the wrong way in 84 tips, but in about half of them the exact poses suggested the person was leaning instead.

## Next

1. Try a real shoot with someone standing, sitting, side on and from behind. Write down tips that are wrong or flicker.
2. If tips flicker, start with `switchAfter` in `CameraModel.configure` and the 0.55 blending in `LiveCoach.absorb`. If they lag, a reading leaves room for more than three a second.
3. Decide whether to keep the phone height tip.

## Tried and dropped

- **Apple's 3D body pose, live.** Its limb directions were typically 27° to 50° off, against about 9° for InstantHMR. Its phone height and tilt readings also changed between near-identical shots by more than the limits they were checked against.
- **Mixing Vision's joints into InstantHMR's.** No gain.
