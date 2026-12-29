# Live coaching

How the camera decides what to say, what was measured, and what to do next. Last updated December 29, 2026, when the big body model started judging live poses.

## Pick up here

Branch `nathanbai50/live-guidance`, worktree folder `rainbowfish`. `Poser.xcodeproj/project.pbxproj` has a local signing change there that should stay out of commits.

State: 263 unit tests pass (2 need a phone and are skipped), the phone build works and is installed, but nobody has used it on a phone yet.

Next, in order:

1. Use it on a phone for 5 to 10 minutes with someone in frame. Test builds show the big model's speed and the heat level in the bottom left corner. Heat should stay under 2, and "take the shot" shouldn't feel late: the second look adds about a second.
2. Copy the recording ([how](#record-a-real-shoot)), then check looks per second, heat, and tips that were wrong. If it feels too picky, raise `closeLimbDegrees`.
3. If it still gets hot, run 10 minutes with `-PoserCameraOnly` to see how much of that is the camera. Then train a small model on the big one's output. That is also the plan if older iPhones can't run the big one. Check the licences of the training photos first.
4. Remove rules that only made up for the small model, one at a time, and replay the recordings after each. Candidates: `PoseMatcher.unreadable` with its "compare" tip, `doubt`, and the second reference reading. They still matter on phones without room for the big model, so decide first whether those get live pose tips.
5. Before release the two big models (510 MB) have to become a download, and the SAM License text has to ship with the app. The "Big model" label only shows in debug builds.

Where things are:

| What | Where |
| --- | --- |
| Both body models | `BodyReader`: `closely` is SAM 3D Body, `quickly` is InstantHMR |
| When the big one looks, and holding its reading | `CloseLooker` and `HeldBody` in `LiveCoach.swift` |
| Finding and following the person | `LiveFrameAnalyzer` |
| Comparing two bodies | `PoseMatcher`, `BodyShape` in `PoseBody.swift` |
| Choosing the tip, and every limit | `LiveCoach.evaluate`, `CoachTolerances` |
| What someone holds, smile and gaze | `PhotoDetails` in `ShotCoach.swift` |
| Recording and replaying a shoot | `ShootRecorder` in `LiveCoach.swift`, `LoadMeter` in `Camera.swift` |

Checks, each about a minute or less on a Mac: the unit tests, `Tools/ShotCoachEvaluation/run.sh 80`, `run.sh pairs 200` and `run.sh replay <recording>`. Results move by a photo or two between runs. Real recordings and the scripts behind the tables below are on Nathan's Mac in `~/Datasets/poser-shoots`, outside git because they show real people's bodies.

The big body model isn't in git. In a new worktree, copy `BodyFeatures.mlmodelc` and `BodyJoints.mlmodelc` into `Poser/BodyModels` from another one, or make them again ([steps](../Poser/BodyModels/README.md)). Without them the app still builds, but imported photos get a rougher pose and the live camera judges poses with the small model alone.

## How a frame becomes a tip

1. **The photo is read once.** `AnalysisService.analyze` fills `ShotSpec.body` with the exact pose from SAM 3D Body. Library poses are made ahead of time in `bodies.json`, and imports are read on the phone. It also fills `ShotSpec.quickBody`: the same photo read by InstantHMR, the small model the live camera uses.
2. **The camera is read up to ten times a second.** About once a second `LiveFrameAnalyzer` takes a full look: Apple Vision finds the person, their outline and the light, then InstantHMR reads their 3D body. In between, `LiveFrameAnalyzer.follow` runs only InstantHMR, on a crop around their last body. If the result jumps, it takes a full look right away. A hot phone drops to about three readings a second.
3. **The big model checks the pose when needed.** The small one misreads a visible limb by over 30° in a third of photos. So `CloseLooker` also runs SAM 3D Body on the live camera, and `HeldBody` keeps its reading until InstantHMR says they moved: a limb or the head turned over 30° for 3 frames in a row, or 5 seconds went by. It runs at most a third of the time, so a slow or hot phone looks less often. This reading (`LiveReading.closeBody`) judges the pose. InstantHMR still follows the person and frames the shot.
4. **The two are compared.** `PoseMatcher.compare(references:live:doubt:)` works out how far they should turn and how much higher or lower the phone should be. It takes both out, then lists each limb that still differs (`PoseFix`).
5. **One tip is chosen.** `LiveCoach.evaluate` lists everything that is off, each divided by its own limit in `CoachTolerances`, so 1 is the most that still counts as matching. It shows the most urgent one:

| Problem | Limit | Urgency | Based on |
| --- | --- | --- | --- |
| Off center | 8% of the frame | 2x | Middle of the 3D torso, or of the head and shoulders in a portrait |
| Too close or far | 12% | 1.5x | Length of the 3D torso, or of the neck and shoulders in a portrait |
| Head or feet cut off, once the two above are fine | 2 cm | 1.5x | 3D body |
| Legs hidden by something | 1.5 s | 2 in total | Vision's joints and the outline |
| Hand in the wrong place | 0.25 torso lengths | 1x | Vision's hands |
| Hand hidden | 1.5 s | 2 in total | Vision's hands and joints |
| Facing the wrong way | 25° | 1x | 3D body |
| Phone too high or low | 15° | 1x | 3D body |
| Sitting instead of standing, or the reverse | | 8 in total | 3D body |
| Arm or leg | 25°, or 30° with only the small model | 1x | 3D body |
| Leaning | 20° | 1x | 3D body |
| Head turned or tipped | 25°, or 35° with only the small model | 0.7x | The ears of the 3D body, and Vision's face angle for up and down |
| Phone slightly tilted | 4° | 0.5x | Motion sensors |

Nobody in view and a phone tilted over 12° always come first. Light always comes last. If no 3D body can be read, framing uses the outline and the pose uses Vision's joints (`compare(reference:live:)`).

`CoachInstruction.shootText` is the line people see. The screen draws arrows only for left, right, and the limb to fix.

## The camera frames itself

The best tip is one nobody has to follow. Framing used to be about half of all tip time, and most of it is something the camera can do. The lens already sees 10% more on each side than the finder shows, and the saved photo is cropped anyway.

So `LiveCoach` first works out how to slide and enlarge the picture so the person lands on the figure (`AutoFrame`, `framing(for:)`). The finder glides there, the saved photo uses the same crop, and tips are only about what is still off.

- It enlarges up to 1.35x, about 6.6 of 12 megapixels. Past that, walking closer looks better. It can't show more than the lens sees, so someone too close still gets "Move the phone back".
- Tips are judged from where the picture is heading, not where it is mid-glide. Otherwise "Turn the phone left" flashes before the picture fixes it.
- Differences under 3% are left alone, so the picture doesn't sway.
- Once someone zooms by hand, it only slides until the next pose. The zoom button shows the real zoom, such as 1.2×.
- The camera itself still reads the whole frame. Only `LiveCoach` and the finder use the framed picture.

377 simulated shoots, before and after:

| | They see the figure | They only hear the tips |
| --- | --- | --- |
| Time to "take the shot", median | 7 s, 5 s | 9 s, 5 s |
| Slowest tenth | 13 s, 10 s | 20 s, 11 s |
| Tips shown | 5.1, 4.1 | 8.0, 4.6 |
| Off target in the photo, worst tenth | 9%, 8% | 14%, 9% |

The pose in the photo is as accurate as before. What is left is mostly arms, legs and turning, which only the person can do.

## Who it follows

When several people are in view, `LiveSubjectSelector` starts with whoever is closest to the photo's place **and size**. Place alone made it follow a small passerby in the middle instead of the person standing off to the side (10 of 10 made-up scenes, now 0). After that it stays with the same person. Touching someone in the finder, which also focuses, follows them instead. It never switches by itself, because a half-hidden person can look like a different one.

## Portraits

In a head and shoulders photo the hips and legs are guesses, and there is hardly an arm to compare. `BodyShape.isPortrait` says so, and then the turn, the shoulder line and the head are enough to coach on. Where someone is and how big they are comes from the head and shoulders when the photo cuts off the hips. On retakes that was off by 0.7% of the frame up and down, against 2.7% for the guessed torso.

On crops of library photos:

| | Before | Now |
| --- | --- | --- |
| Head and shoulders gets a coach | 0 of 16 | 16 of 16 |
| Chest up gets a coach | 14 of 26 | 26 of 26 |
| Waist up gets a coach | 39 of 43 | 43 of 43 |

Of 290 views that were turned over 45° too far, 282 got the right turn tip and 4 the wrong one. Within 10°, 4 of 76 got a false tip. Vision finds nobody when the face is covered, in deep shadow or against the sun (4 of 28), so those still get "Bring them back into view".

## What has to be in the picture

A pose can match while part of it is missing, so "take the shot" also checks what the photo shows. A match can't start while any of it is out of sight:

- **Head and feet.** If the photo shows them with room to spare, `framing(for:)` doesn't crop them off, and the coach asks for "Move the phone back" or a small turn when the lens itself misses them. People have longer or shorter legs than the photo, so this happens even when the torso lines up. With someone 10% bigger, 4 of 139 full-body photos still lose part of a foot (18 before), and with legs 10% longer 2 (6 before).
- **Legs.** The body model draws legs behind a counter as if it saw them. An ankle counts as hidden when Vision doesn't find it and the lower shin isn't on the person's outline (`Body3D.hiddenAnkles`). Either sign alone was wrong on 3% to 8% of 184 legs in plain view, both together on none. After 1.5 seconds, so two full looks agree, the coach says "Ask them to move to where their legs show". Of 63 photos with the legs covered from mid thigh, 2 still got "take the shot" (30 before), and from the knees 4 (46 before).
- **Hands.** The body models stop at the wrist, and a wrist is in nearly the same place for a hand in the hair and one under the chin. So each full look also finds the hands themselves (`HandReader`, about 6 ms on a Mac). A hand more than 0.25 torso lengths from its place gets a tip such as "bring their left hand beside their head". On a retake of the same photo hands moved less than 0.1 in 97 of 100 cases.
- **Hands without a named place.** A hand that isn't by the face, a hip or a knee has 0.4 torso lengths of room. In one shoot a bottle at face height, 0.6 too high, passed because only the arm's angle was checked.
- **Something in the hand.** When the photo has a cup in a hand, Apple's on-device model looks at a close crop of that hand as soon as it shows (`PhotoDetails.handIsEmpty`). A match waits up to 5 seconds for the first answer. While the hand is empty the tip is "hold a cup in their right hand", and it looks again every 2 seconds. On retakes it was right about 39 of 40 held objects, and it called 2 of 40 empty hands full. Anything in the hand counts. It replaced a look at the whole photo, which took about 3 seconds on the phone, had to agree with a second one, and missed a real bottle in half of the frames.
- **Looking away.** If the photo has a big head turned to a side and no face Vision can find, a face within 25° of the camera is not a match. On retakes of 40 such photos this was wrong twice.
- **Hidden hands.** A hand counts as hidden when there is no hand, no wrist, and nothing in a closer look. That was wrong for 2% of 303 hands in plain view and caught 77% of 258 covered ones. The tip is "show their right hand", or "hold a cup in their right hand" when the photo has one there.
- **A knee below the frame.** If the photo shows it, it can't be where the photo has it, so it is compared anyway.
- **Limbs the live model can't read.** In 31 of 400 photos it reads a visible arm or leg over 60° wrong, and would read the right pose just as wrong. The coach can't check those, so once the rest matches it asks "Ask them to match their right leg to the photo" for 6 seconds. The shutter doesn't wait for it.

These came from two shoots on December 29, 2026. One got "take the shot" with a hand under the chin instead of in the hair and the other behind a laptop, the other with both knees down instead of one raised. Played back, the first no longer passes on any frame without the blue figure drawn over the person.

## Goals instead of joint moves

A photographer says "put your hand in your pocket", not "lower your arm, now bend it". The reference never changes, so the coach works out what its pose is about once, and only measures live (`BodyShape.handSpot`, `BodyShape.posture`, `BodyShape.headYawDegrees`). **Geometry decides whether something is off, and the labels only choose the words.** On two looks at the same photo a label flips 37% to 96% of the time, because the hand sits near a cutoff. Its distance from its place (`handOffset`) hardly changes, so a hand counts as there within 0.3 torso lengths, and "sit down" also needs the legs to be off.


- **Hands:** above the head, at the face or hair, arms crossed, hands together, on a knee, on the lap, at the hip, in a pocket, or relaxed by the side. The tip names the place until the hand is there. After that the arm gets 30% less weight. If a hand has no clear place, the coach falls back to raise, bend and so on.
- **Posture:** "sit down", "stand up", or "get down low, sitting or crouching" when the legs are folded. Nothing tried could tell a crouch from sitting on a step, so those words fit both. Both leg tips wait until this is fixed.
- **Head:** both body models give each ear in 3D, and the line between them shows where a head points, on every frame and from any side. "Look at the camera", "look away from you", "turn their head to their left", "look down a little".
  Someone facing away whose head comes back round gets "look back over their left shoulder".
- **Legs:** "cross their legs", "lift their left foot", "step forward with their right foot" (`BodyShape.legSpot`). Crossing them barely turns either leg, so the limb check never noticed. The feet are measured from each other instead, and count as there within half a torso length.
- **Leaning:** "lean on a railing". Someone standing freely keeps their weight over their feet, so weight well to the side of them means something holds them up (`BodyShape.sideLean`). Only sideways leaning is seen, since depth is too rough for the rest.
- **Objects:** "rest their left hand on a railing", or at the end, "hold a book". See below.
- **Turning:** "face you" and "turn their back to you" when that is what the photo shows.

None of this runs a language model live. A wrist by the hip can be in a pocket, on the hip or just hanging, so the coach says "bring their left hand to their hip", which the geometry makes true either way. It says "pocket" only when Apple's model sees one in the photo, either in the whole person or in a close-up of that hand (`PhotoDetails.read`). **Library photos and imports go through the same code, and nothing is labeled by hand.** `PinterestLibrary/details.json` only saves its answers for the library ahead of time (`Tools/ReferenceLibrary/details.sh`, 762 of 818 people read). Imports are read on the phone when it has Apple Intelligence.

**Naming objects.** The model gets two close-ups of each hand, one wider than the other, and says what it holds or rests on. Both have to agree (`PhotoDetails.touches`). It likes to say a hand rests on whatever is behind it, so the body has to allow it: a hand on their own body or hanging down rests on nothing. Only things worth asking for are said, from a list of everyday words, so a cigarette or a "blue object" never becomes a tip. Resting on something is live geometry. Holding something needs one more look at the live hands, at the end.

Measured:

- Objects, checked by eye: about 37 of 40 "rests on" and 28 of 30 "holds" were right. On smaller, darker copies of 30 photos of people holding something, the live check wrongly said empty hands once. It noticed 23 of 30 empty hands.
- Legs and leaning, checked by eye: 6 of 6 leaning, about 14 of 15 lifted feet, nearly all of 40 crossed legs and steps. In simulated shoots the leg tips cost about 1 point of shoots that reach "take the shot" (99% to 98%), because the coach now notices legs it used to ignore.
- 593 of 818 library people have at least one hand goal, and 733 are clearly sitting or standing.
- In the gym and kettlebell clips the hand really was far from its place in 97% of 248 and 98% of 868 goal tips, and sitting or standing really differed in all 367 posture tips.
- In a clip of someone at a table, the small model folds an arm that is really resting on it. With disputed arms left out, arm goals went from 20 (9 right) to 9 (6 right).
- By eye: hands at the face were right in 9 of 9 samples, sitting in 15 of 16 before a fix for the miss, and nearly all of 12 pocket samples. Against an answer key made by eye and kept out of the app, the pocket check found 22 of 32 and was never wrong on 48 people without one. Apple's "on their hip" was wrong about half the time, so it isn't used.
- The ears gave a direction in all 816 photos and changed by 2° (median) and 7° (90th percentile) on a smaller, darker copy. Vision found a face in 383. Between photos of people facing the same way, Vision's face angle agreed with 90% of the head tips.
- Simulated shoots changed little: when the person can't see the figure, tips on the way went from 8.9 to 8.1 and reaching "take the shot" from 90% to 92%. The simulator can't tell whether people understand goals faster, which is the real reason for them.

## Tips that don't help

A tip goes away after about 8 seconds without progress. Any 10% improvement used to start that over, and so did one reading near the target, so "turn a little to their right" could stay up for over 20 seconds while someone swayed. Now getting closer earns back only as much time as it helped, being right has to last a second, and a dropped tip returns only when things get clearly worse than they ever were. Someone who never fixes a turn sees it for 9 to 15 seconds in all, and someone slowly getting there still gets the whole way. Being close enough after a tip was dropped is enough for "take the shot".

## Mirror selfies

The coach sees a reflection, whose right side is the real person's left. "Turn to their right" sends someone at a mirror the wrong way, and then never goes away. Nobody can copy a mirror selfie without a mirror, so when the photo is one, every tip speaks to whoever holds the phone and swaps the sides: "Turn a little to your left" (`CoachInstruction.mirrorText`). Tips about the phone itself keep their direction.

`PhotoDetails.isMirrorSelfie` decides it from the photo: the person faces the camera, holds a phone or camera up, and Apple's model says it is a mirror selfie. Checked by eye, it was right on 35 of 38 library photos and found 35 of 41. Someone who copies any other pose in a mirror still gets the usual words, and so do imports on phones without Apple Intelligence.

## Limbs the photo hides

A hidden arm is a guess, and the two models can guess differently. A tip needs both readings of the photo to disagree with the live pose, so any arm that fits one guess used to pass. In the first recorded shoot a hand on the phone got "take the shot" although the arm hangs down in the photo. Now, when Vision confirms a live limb that it doesn't see anywhere in the photo (`ShotSpec.seenJoints`), only the better model's reading counts. When both are hidden or both show, both readings still count. Using only the better reading for every visible limb made a perfect match hold 89% of the time instead of 95%.

## One detail at the end

Once everything matches, "take the shot" shows right away. Behind it, Apple's on-device model (iOS 27 with Apple Intelligence) looks at one live frame and compares smile, gaze and hands with the photo (`PhotoDetails`). It also compares a held phone or cup if the closer look at the hand hasn't answered that. If something differs, a second frame has to agree before the coach says so, such as "Ask them to put a hand in their pocket". The tip shows for 6 seconds, the shutter still counts as matched, and the same detail is only asked for once per person. `DetailTips` holds the timing.

The photo's own details are read shortly after the camera opens. If the phone can't run the model or refuses the picture, there is simply no tip.

On 76 library photos on a Mac, false tips on a retake of the same photo fell from 6 with one look to 2 with two, and 93% of the tips between different photos survived. The model couldn't read 15 others. One look took about 1 second. On an iPhone 18 Pro it took 1.1 to 3.2 seconds, and the closer look at a hand 0.8 to 1.9.

## Rules worth keeping

- **Compare twice.** InstantHMR makes the same kind of mistake on the same kind of photo. Comparing it only with the exact pose gave a false tip on 40% of retakes of the same photo. A difference has to show against both `body` and `quickBody`. The big model reads the photo and the camera alike, so its readings are only compared with `body`, without extra room for joints that may be misread.
- **Two looks before "take the shot".** On 88 live frames of a wrong pose, the big model scored one as a match. A second look has to agree.
- **Ask for a second opinion.** The small model sometimes gets an arm completely wrong and stays sure of it. Vision looks on its own about once a second. When it sees a joint more than 0.35 torso lengths elsewhere, that part of the limb isn't judged until the next look (`Body3D.disputed`). For wrists Vision could see, that caught 54 of 66 bad readings and flagged about 17 of 1,300 good ones. The cost: in the kettlebell clip, clearly different poses called fine went from 1% to 2%.
- **Smooth lightly.** Readings of someone standing still move only 1° to 2°, while the model's fixed error is about 9°. Heavy smoothing doesn't fix that and only adds delay.
- **A joint that wobbles is probably misread.** Joints that moved under 1° between readings were over 30° off 0.3% of the time. Above 8° it was about half. Each degree of wobble adds 1.5° of room, and joints Vision didn't find get 15°.
- **Try the words before saying them.** For each limb, the matcher makes a small move in every direction on the 3D body and asks for the one that helps most.
- **Stick with a tip.** It stays until the problem is at 60% of its limit, and only something 1.6 times as urgent can interrupt. It goes away half a second early, because people keep moving.
- **Give up when it isn't helping.** After 8 seconds without progress a tip steps aside until things get worse or it is fixed once. "Step back" becomes "zoom out" if there is room, after 4 seconds instead of 8 when the size is over about 36% off.
- **Light tips take turns.** "Ask them to face the light" shows for 6 seconds. If the face is still dark, "Tap their face, then drag up to brighten" shows for 6 more, unless someone already changed the brightness.
- **Size comes from the torso.** An outline changes with the pose and gets cut off at the edges.
- **The guide follows the viewfinder's real shape.** `CameraModel.finderSize` sets `LiveCoach.visibleRegion`.
- **Leaning isn't camera height.** Someone leaning toward the camera looks a lot like a higher camera. A higher camera tips their legs too, so the legs decide first. If they don't settle it, the phone's own tilt (motion sensor) has to show the same difference before the coach asks for a new height.
- **Moving the phone is one tip.** "Lower the phone and tilt it up a little" keeps them where they are in the frame. If moving the phone also fixes where they are, the tilt is left out and the "aim up" or "aim down" tip waits.
- **Left and right are the body model's.** Vision sometimes swaps them from behind. `Body3D.matched` translates its names once, in `LiveFrameAnalyzer.reading`, so everything after that agrees.
- **The background's brightness isn't the place's.** The camera exposes for the person, so the light tip also checks the brightness the camera reports for the scene.
- **Keep InstantHMR on the GPU.** On an iPhone 18 Pro the Neural Engine took 28 s to load after an install and 6 s on later launches. The GPU took 7 s and about 1 s. Each frame takes about 14 ms either way.

## Measured

All on a Mac. SAM 3D Body counts as the right answer, so its own mistakes don't show up here.

**Real video.** Four openly licensed clips (gym exercises, kettlebells, a hula hoop, a speaker behind a table), 1,790 frames. Following was as accurate as a full look (limbs 7° to 9° off, median) and took 6 ms instead of about 28 ms. Pairs of frames were then judged as photo and live view, with framing lined up:

| | Before | Now |
| --- | --- | --- |
| Same pose gets "take the shot" (241 pairs) | 68% | 83% |
| Clearly different pose gets "take the shot" (5,402 pairs) | under 1% | under 1% |
| Doing what a limb tip says helps, full body in view | 82% | 93% |
| The same, waist up behind a table (30 and 28 tips) | 33% | 61% |

**Height tips on the same video.** Bodies were tipped 25° by computer, either whole, as a moved camera would, or only above the hips, as leaning would. The cameras' real tilt isn't known, so 5° down was assumed (0° and 10° gave similar results before the legs check was added):

| | Gym | Kettlebells | Behind a table |
| --- | --- | --- | --- |
| Wrong height tip after leaning, before | 59% | 59% | 50% |
| Wrong height tip after leaning, now | 12% | 0% | 0% |
| Right height tip after the camera moved, before | 71% | 82% | 50% |
| Right height tip after the camera moved, now | 65% | 82% | 50% |

The body model measures tipping against the camera, not the line to the person: turning a camera 12° in place moved its reading by 8° to 11°, depending on the lens. `LiveCoach.uprightTip` corrects for that.

**Simulated shoots.** 377 made-up sessions where a person reacts to tips with delay and overshoot, and readings carry the measured errors. Useful for comparing versions, not for predicting real shoots:

| | Before | Now |
| --- | --- | --- |
| Reaches "take the shot" | 73% | 99% |
| Time to get there, median and slowest tenth | 13 s, 31 s | 7 s, 13 s |
| Tips shown on the way | 12.7 | 5.1 |
| Reaches it when the person can't see the figure | 41% | 92% |

**Library photos.** `Tools/ShotCoachEvaluation/run.sh pairs` (395 photos, about 30 s):

| | Vision joints | 3D body |
| --- | --- | --- |
| People it can read | 78% | 99% |
| False pose tip on a retake of the same photo | 6% | 7% |
| False pose tip on another photo of the same pose | 28% | 23% |
| Clearly different pose called fine | 11% | 6% |
| Doing what a limb tip says helps | | 84% |

`Tools/ShotCoachEvaluation/run.sh 80` adds known problems to photos (about 35 s). First tips that fit, before and now: unchanged 74 and 76 of 80, tiny crop 70 and 75, slightly darker 73 and 75, passerby 48 and 51 of 56, too close 70 and 78, bottom cut off 68 and 78, much darker 69 and 74, much brighter 60 and 58. The two sideways checks now also accept "step back", because that crop brings the person a third closer, so they can't be compared with older runs (69 and 68 of 74).

## Record a real shoot

Debug builds on a phone write down everything the coach was told and what it said (`ShootRecorder`): joints, outlines, tilt, zoom and tips, but no photos. The newest 20 recordings stay in the app's `Documents/Recordings`, about 3 MB per minute with someone in view. Copy them to a Mac and run them through the current code:

```sh
xcrun devicectl device copy from --device <name> --domain-type appDataContainer --domain-identifier <bundle id> \
    --source Documents/Recordings --destination recordings
Tools/ShotCoachEvaluation/run.sh replay recordings
```

It also holds what each look for a detail saw, how long it took, when the shutter was pressed, how long the photo took to be ready, and how far its moment was from the press. It prints each tip with its time, and where the new code would say something else. The recording holds readings, not video, so it can't show whether a change to the detection itself helps. It also can't show how the person would have reacted to a different tip.

## The big model on the live camera

Measured December 29, 2026 on an iPhone 18 Pro. Looking once a second worked but was too much: the phone reached heat level 2 of 3 after 7 minutes. With someone in frame, 1% of looks took over 0.4 s in the first 5 minutes and 35% after that. How much of the heat is the camera itself isn't known yet. Launch with `-PoserCameraOnly` to measure that.

`run.sh pairs 200`, with SAM 3D Body as the right answer, which flatters the big model:

| | Small model | Big model |
| --- | --- | --- |
| Pose tip on a retake of the same photo | 10% | 2% |
| Clearly different pose called fine | 4% | 0% |
| Pose tip on another photo of about the same pose | 28% | 40% |

When to look again, played back on two recorded shoots (219 s with someone in frame). The error is against the big model's next look:

| Rule | Looks a second | A limb over 25° off |
| --- | --- | --- |
| Every second | 0.89 | 19% |
| When they moved, or after 5 s (used) | 0.39 | 20% |
| Every 2 s | 0.46 | 25% |
| Every 3 s | 0.32 | 24% |

Adding the small model's movement to the held reading was worse than just holding it (29 to 34% instead of 20%).

In the same recordings someone was sitting with their legs out of the picture. The small model alone said "sit down" for 49 seconds, with the big one it was about 1 second.

## Not tested yet

- The big model only when needed, on a phone: how warm it gets, and whether tips feel slower.
- Hand placement and hidden hands on a phone, only on frames from a screen recording.
- The closer look at a hand and the looking away check on a phone, only on a Mac with frames and recordings from the phone.
- How long the photo itself takes on a phone since the print stopped waiting for it. The recorder saves it.
- Portraits, touching someone to follow them and cut-off feet on a phone. All were checked on a Mac with edited photos and in the simulator.
- Self-framing on a phone: whether the glide feels steady in the hand, and whether tapping to focus still lands on the right spot while the picture is moved.
- A full shoot where the pose ends up right. The recorded ones so far were short or in a wrong pose on purpose. Battery use is unknown.
- Whether brightening by hand really saves a dark face, and whether people understand that tip.
- The motion sensor against real leaning and real phone heights, and at 0.5x and 2x.
- The detail at the end: whether it slows the camera down, and whether the tip comes in time.
- The brightness limits for light tips (`dimPlace`, `sunnyPlace`) are estimates.
- Older iPhones.
- Two tests need a phone and are skipped in the simulator: `testAnImportGetsTheLibrarysPose` and `testBundledFullBodyReferenceProducesOutlineOnDevice`.

## Later

What comes first is under [Pick up here](#pick-up-here).

- Shoot someone standing, sitting, side on, from behind and as a portrait. Write down when tips are wrong, late or flicker, then replay the recording.
- If tips flicker, raise `interruptFactor` or `wobbleRoom`. If they are too picky, raise the limit for that problem.
- The big model can give 70 points, with fingers, nose and eyes. The Core ML version only keeps 14, so using more means converting it again with `Tools/ReferenceLibrary/large_body_model.py`.
- The coach only looks at the person. Comparing where the horizon sits could catch too much sky or ground, but many photos have no clear horizon, so test it on the library first.
- Hands behind a table or out of frame are still the weakest case.
- The match score tops out at 100 for any good take, so "Closest" can't tell two of them apart.

## Tried and dropped

- **Apple's 3D body pose, live.** Its limb directions were typically 27° to 50° off, against about 9° for InstantHMR. Its phone height and tilt readings also changed between near-identical shots by more than the limits they were checked against.
- **Mixing Vision's joints into InstantHMR's.** No gain.
- **Flipping the photo and averaging, or extra crops, for InstantHMR.** No gain.
- **Hiding limbs the small model is unsure of.** The strictest rules caught about 27% of bad legs. Adding Vision's joints caught 74% but hid 10% of good ones. Nothing worked for arms.
- **Heavier smoothing.** InstantHMR's error is mostly a fixed bias of about 9°, so it only adds delay.
- **The big model every second, or on a timer.** See [the big model on the live camera](#the-big-model-on-the-live-camera).
- **Apple's image classifier for a held cup.** It scored a hand holding a green bottle like an empty one.
