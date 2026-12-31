# Live coaching

How the camera decides what to say, what was measured, and what to do next. Last updated December 29, 2026. See [the latest checks](#checking-a-match) for changes since turn tracking.

## Pick up here

Branch `nathanbai50/live-guidance`, worktree folder `rainbowfish`. `Poser.xcodeproj/project.pbxproj` has a local signing change there that should stay out of commits.

Nathan did the first shoot where someone followed the tips on the evening of December 29, 2026, with `42db7ef`. It reached "take the shot" in 21 s and [showed two bugs](#the-first-shoot-that-followed-the-tips), fixed since. After it, a friend suggested grouping tips, so [one tip can now ask for two things](#two-things-in-one-tip). No shoot with any of that yet.

Next, in order:

1. Use it on a phone for 5 to 10 minutes with someone in frame. Test builds show the big model's speed and the heat level in the bottom left corner. Heat should stay under 2, and "take the shot" shouldn't feel late: the second look adds about a second.
2. Copy the recording ([how](#record-a-real-shoot)), then check looks per second, heat, and tips that were wrong. If it feels too picky, look at which tips were wrong before raising `closeLimbDegrees`: at 30° correct poses gain almost nothing ([why](#is-it-too-picky)).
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
| What one person has to change | `PersonCoach` in `LiveCoach.swift` |
| Where they are in the picture, what the phone or camera does about it, and the space between two people | `FramingCoach` in `LiveCoach.swift` |
| Choosing the tip, and every limit | `TipPicker`, `CoachTolerances`. `LiveCoach` runs all three |
| What someone holds, smile and gaze | `PhotoDetails` in `ShotCoach.swift` |
| Recording and replaying a shoot | `ShootRecorder` in `LiveCoach.swift`, `LoadMeter` in `Camera.swift` |

Checks, each about a minute or less on a Mac: the unit tests, `Tools/ShotCoachEvaluation/run.sh 80`, `run.sh pairs 200` and `run.sh replay <recording>`. Results move by a photo or two between runs. Real recordings, the shoot simulator and the scripts behind the tables below are on Nathan's Mac in `~/Datasets/poser-shoots`, outside git because they show real people's bodies.

The big body model isn't in git. In a new worktree, copy `BodyFeatures.mlmodelc` and `BodyJoints.mlmodelc` into `Poser/BodyModels` from another one, or make them again ([steps](../Poser/BodyModels/README.md)). Without them the app still builds, but imported photos get a rougher pose and the live camera judges poses with the small model alone.

## How a frame becomes a tip

1. **The photo is read once.** `AnalysisService.analyze` fills `ShotSpec.body` with the exact pose from SAM 3D Body. Library poses are made ahead of time in `bodies.json`, and imports are read on the phone. It also fills `ShotSpec.quickBody`: the same photo read by InstantHMR, the small model the live camera uses.
2. **The camera is read up to ten times a second.** About once a second `LiveFrameAnalyzer` takes a full look: Apple Vision finds the person, their outline and the light, then InstantHMR reads their 3D body. In between, `LiveFrameAnalyzer.follow` runs only InstantHMR, on a crop around their last body. If the result jumps, it takes a full look right away. A hot phone drops to about three readings a second.
3. **The big model checks the pose when needed.** The small one misreads a visible limb by over 30° in a third of photos. So `CloseLooker` also runs SAM 3D Body on the live camera, and `HeldBody` keeps its reading until InstantHMR says they moved: a limb, the head or the whole body turned over 30° for 3 frames in a row, or 5 seconds went by. Until then the held reading follows along when they, their head or the camera's height clearly turned, by over 15°. It runs at most a third of the time, so a slow or hot phone looks less often. This reading (`LiveReading.closeBody`) judges the pose. InstantHMR still follows the person and frames the shot.
4. **The two are compared.** `PoseMatcher.compare(references:live:doubt:)` works out how far they should turn and how much higher or lower the phone should be. It takes both out, then lists each limb that still differs (`PoseFix`).
5. **One tip is chosen.** `LiveCoach.problems` lists everything that is off, each divided by its own limit in `CoachTolerances`, so 1 is the most that still counts as matching. It shows the most urgent one:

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

`CoachInstruction.shootText` is the line people see. The screen draws arrows only for left, right, and the limbs to fix.

### Two things in one tip

"Ask them to bring their left hand to their hip and look down a little." In real shoots, 46% of the time a pose tip was up, something else about the body was off too. So the most urgent tip can bring one more along (`LiveCoach.paired`, `CoachInstruction.also`):

- Only things the person in the photo does, never one for them and one for whoever holds the phone.
- One of the two has to be easy to picture: a turn, or a goal such as a hand on the hip. "Bring their left leg in and bend their right arm" is too much at once. The same move on both sides becomes "lower both arms".
- At most 80 letters, which fits on two lines. A third line would shrink the picture.
- A line on screen can lose its finished half, but never grows. Letting it grow made tips change more often and saved no time.
- The second half gets its own 8 seconds before the coach gives up on it, once the first is done.

375 simulated shoots with the big model, where the person can see the figure:

| | One thing | Two, done together | Two, the second 1.5 s later |
| --- | --- | --- | --- |
| Reaches "take the shot" | 94% | 95% | 94% |
| Time to get there, median and slowest tenth | 13 s, 26 s | 12 s, 21 s | 13 s, 24 s |
| Tips that come back within 4 s, each shoot | 1.21 | 0.75 | 0.99 |

The photos were equally accurate. Whether people find two things at once easier can only be seen in a real shoot.

## The camera frames itself

The best tip is one nobody has to follow. Framing used to be about half of all tip time, and most of it is something the camera can do. The lens already sees 10% more on each side than the finder shows, and the saved photo is cropped anyway.

So `FramingCoach` first works out how to slide and enlarge the picture so the person lands on the figure (`AutoFrame`, `framing(for:)`). The finder glides there, the saved photo uses the same crop, and tips are only about what is still off.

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

Until December 30, 2026 it remembered the outline, which merges with whoever stands close behind, and then picked the wrong person out of it. Now it remembers the body, and where everyone else was: whoever stands where a stranger stood is that stranger. Remembering the body alone didn't help (69% in the first row), it needs both. Following one person of a dancing couple in public clips:

| | Before | Now |
| --- | --- | --- |
| Still phone, stays on the same person | 73% of frames | 94% |
| Still phone, on a stranger in the background | 10% | 0% |
| Phone swinging left and right, stays on the same person | 54% | 61% |

What is left is mostly the couple itself: when one dancer hides the other it can continue with the wrong one. On 197 photos of two people close together, 10 of 148 changed readings fit the person clearly better and none worse. The check is `~/Datasets/poser-shoots/scripts/one-person/run.sh`.

### Two people

Built on December 30, 2026 for duo poses. The camera still asks for one person, so nothing uses it or [the coaching](#coaching-two-people) yet. `LiveFrameAnalyzer.analyze` takes the place of each person in the photo and gives back one reading for each, in that order. One person is the same code with one place.

- **Who is who:** two people are compared with the photo by how they stand next to each other, wherever the phone points. Someone less than about half as big as they should be next to the other one is in the background.
- **A missing person's place stays empty** instead of going to a stranger. When Vision misses someone, nobody further than about 13% of the frame away can take their place for a second. Touching someone brings them back into the pair.
- **The body says where someone is, not their outline.** Outlines of people who stand close merge. Reading the body from the outline gave the same person twice in 6 of 40 photos, reading it from their own joints in none. An outline that holds most of someone else's joints isn't used at all.
- **One person read twice** counts once: same head within 8 cm, or bodies that differ by less than 15%. Real people in a hug are at least 15 cm and 23% apart.
- **The big model** reads everyone who is due from the same frame, still at most a third of the time.

Checked on a Mac with two public dance videos (couples who hold each other, trade places and have other couples or mirrors behind them) and 52 photos of two people. In the clip with other couples behind, both were right in all 385 frames, with three gaps of 0.25 s. Running the one-person tracker of that day twice put both on the same person in 28% of frames. In the photos it read both people in 49 of 52. Five people were placed badly, all tiny, dark, in water or cut off.

Two people can still trade places in the tracker when one hides the other and frames are dropped. The held reading is then the other person's for up to 5 seconds. A match always needs a fresh look, so it can't end in a wrong "take the shot".

Not checked: a phone, speed and heat with two people, and a blurry or dark stage, where it often loses them. The check is `~/Datasets/poser-shoots/scripts/two-people/run.sh`.

### Coaching two people

Also built on December 30, 2026. One person and two go through the same code: `LiveCoach(people:)` has a `PersonCoach` for each and one `FramingCoach` for everyone. What both are off by together is up to the phone, and what is left is up to them.

Tips come in this order, and urgency only decides within a step:

| Step | Tips | Limit |
| --- | --- | --- |
| Phone | The same framing, height and level tips as for one person, from the average of both | The same |
| Space | "Ask them to stand closer together", "Ask them to leave more space between them" | 25 cm, or 20% of the space in the photo |
| Depth | "Ask the one on the left to step back". If that doesn't help, the other one steps closer | One looks 20% bigger than they should next to the other |
| Both | Whatever both have to do alike, such as "Ask them to look at each other" | The same |
| One of them | One person until they are done, then the other | The same |

- **Left and right go by place on the screen**, never by who someone is. If they trade places they trade poses too, so there is no tip to swap.
- **Only one left or right in a tip.** "Ask the one on the left to raise this arm" points at the arm on the screen. Turns say "toward the other person" or "toward you".
- **Each side matches by itself** (`LiveCoach.sides`), for the two halves of the shutter ring. "Take the shot" needs both at the same moment. Someone who already matched gets 20% more room, so a wobble doesn't empty their half.
- **Without the big model** only the phone and space steps are used, and it never says "take the shot": the small model mixes up the limbs of people who touch.
- `CoachInstruction.who` says whom a tip is for. Someone missing for 1.5 s gives "Get them both in the frame".

The limits come from reading 55 pairs twice: the space was off by about 3 cm, and by up to 20 cm for 9 out of 10. How much bigger one looks was off by 3 to 4%, and by up to 17%.

Made-up shoots on a Mac, from the poses of 58 real photos of two people:

| | Together | The same people one at a time |
| --- | --- | --- |
| Reaches "take the shot" | 96% | 98% |
| Time, median and 9 out of 10 | 24 s, 38 s | 14 s, 24 s |
| Taken although something was clearly off | 8.5% | 4.5% |
| Shows it while they stand exactly right | 96% of the time | 99% |

Two people who each make it 98% of the time would both make it 96% of the time, so doing it together costs nothing extra. The people in it slow down after turning too far. When they never do, it is 76% and 84%. It goes back to the first person 0.7 times a shoot on average. The check is `~/Datasets/poser-shoots/scripts/duo-simulator/run.sh`.

Not checked: real people and a phone. Smile, gaze and held objects (`PhotoDetails`) are only looked at for one person, and in a mirror "the one on the left" is what the screen shows.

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
- **What the figure leaves out.** The model always makes up a whole body, so the figure ends each limb where the photo stops showing it (`Body3D.limbShown`): legs at the person's outline, arms at the photo's edge. An arm goes entirely when Vision misses its elbow, wrist and hand but not the other arm's, and it is behind their body or over the background (`withoutHiddenArm`). Vision alone also misses arms in plain view. `limbShown` changes only the drawing, not the coaching, and a limb to fix is always drawn whole.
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
- **Stick with a tip.** It stays until the problem is at 60% of its limit, or 80% with the big model, which is steadier. Only something 1.6 times as urgent can interrupt, and not in the first 1.5 seconds, because someone has to read the tip and say it. It goes away half a second early, because people keep moving.
- **Give up when it isn't helping.** After 8 seconds without progress a tip steps aside until things get worse or it is fixed once. "Step back" becomes "zoom out" if there is room, after 4 seconds instead of 8 when the size is over about 36% off.
- **Light tips take turns.** "Ask them to face the light" shows for 6 seconds. If the face is still dark, "Tap their face, then drag up to brighten" shows for 6 more, unless someone already changed the brightness.
- **Size comes from the torso, up to the photo's height.** An outline changes with the pose and gets cut off at the edges. But when the photo shows feet, nobody has to get bigger once their head and feet are as far apart as in the photo (`LiveCoach.spot(of:)`). Otherwise someone with longer legs loses their feet.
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

The body model measures tipping against the camera, not the line to the person: turning a camera 12° in place moved its reading by 8° to 11°, depending on the lens. `FramingCoach.uprightTip` corrects for that.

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

`Tools/ShotCoachEvaluation/run.sh 80` adds known problems to photos (about 35 s). First tips that fit, before and now: unchanged 74 and 76 of 80, tiny crop 70 and 75, slightly darker 73 and 75, passerby 48 and 51 of 56, too close 70 and 75, bottom cut off 68 and 72, much darker 69 and 72, much brighter 60 and 60. The two sideways checks now also accept "step back", because that crop brings the person a third closer, so they can't be compared with older runs (69 and 68 of 74).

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
| Pose tip on a retake of the same photo | 8% | 2% |
| Clearly different pose called fine | 6% | 0% |
| Pose tip on another photo of the same pose | 18% | 10% |

When to look again, played back on two recorded shoots (219 s with someone in frame). The error is against the big model's next look:

| Rule | Looks a second | A limb over 25° off |
| --- | --- | --- |
| Every second | 0.89 | 19% |
| When they moved, or after 5 s (used) | 0.39 | 20% |
| Every 2 s | 0.46 | 25% |
| Every 3 s | 0.32 | 24% |

Adding all of the small model's movement to the held reading was worse than just holding it (29 to 34% instead of 20%). Following only clear turns is much better, see below.

### Following turns

A held reading is fine for someone sitting still, which is all the recordings had. Someone who follows a tip is another matter: in simulated shoots people told to turn a little went on turning, up to 130° past it, because the next look came over a second later. Looking more often didn't fix that. The small model sees a turn at once, so `HeldBody` turns the held body along.

How far off the reading is after someone moved, as median and worst tenth, against the big model's next look:

| | Held | Follows |
| --- | --- | --- |
| Turned over 20°, 525 pairs of video frames | 46°, 175° | 10°, 28° |
| Didn't turn, 981 pairs | 2°, 7° | 2°, 9° |
| Camera height changed over 15°, 195 pairs | 26°, 53° | 11°, 24° |
| Head turned over 20°, 39 pairs from real shoots | 31°, 148° | 10°, 25° |

The head follows its own turn, because people turn their body and keep looking at the camera. Limbs don't follow: that put a limb over 25° off in 22 to 33% of pairs where nobody moved, against 1% with only the turn.

375 simulated shoots with the big model, before and after. The person can see the figure:

| | Before | Now |
| --- | --- | --- |
| Reaches "take the shot" | 83% | 94% |
| Time to get there, median and slowest tenth | 18 s, 36 s | 13 s, 25 s |
| Worst limb in the photo, median | 21° | 20° |
| Tips on screen under a second | 8% | 6% |

Someone who only hears the tips gets there in 41% of shoots (28% before). The small model alone says 91%, but its photos have a limb 45° off (median), so it mostly passes poses that are wrong. In older simulated shoots the person lined limbs up with the camera and not with their own body, which made strict limits look worse than they are. Don't compare those numbers with these.

On the real recordings, tips under a second went from 23 to 18 of 125, and none of the wrong poses matched on more frames than before.

### The first shoot that followed the tips

December 29, 2026, iPhone 18 Pro, 22 s, heat 0, looks about 0.3 s after a first one of 0.9 s. Turning stopped in time. Two things were wrong:

- **A bad first look stayed for almost 3 seconds.** It was read while the phone was still coming up, and had the person twice as big and facing sideways. `CloseLooker` throws out looks that don't fit the small model's body, but measured the gap against the bigger body, where it looks small. `HeldBody.agree` now measures both ways. Of 212 recorded looks, 3 more are thrown out, all about twice too big. Those are at 0.38 or more, and every other look that was kept is at 0.18 or less.
- **"Move the phone closer" cut off the feet.** The person already filled the frame like the photo from head to foot, but had a shorter torso. Among 3,000 pairs of people standing in library photos, 11% got that tip when they were as tall as in the photo, and none do now. At 65% of the height, 96% get it before and after.

"Look down a little" was up for 5 s, but the coach noticed within about a second of the person doing it.

### Is it too picky

It looked like it: 40% of photos of "the same pose" got a tip. But that counted every pair with a score of 85 or more, and a fifth of those really have a limb over 25° off. Counting only pairs where the exact bodies need no tip gives the 10% above. Raising the limit to 30° took limb tips on retakes from 1.0% to 0.8%, and let through half of the poses that are really 25 to 35° off, up from 12%. By eye, about half of those clearly look different.

In the same recordings someone was sitting with their legs out of the picture. The small model alone said "sit down" for 49 seconds, with the big one it was about 1 second.

## Camera height from the photo itself

Added December 31, 2026. The bodies alone can't tell a higher camera from someone leaning. GeoCalib reads from a photo's lines and horizon how the camera was tilted, and the live side comes from the motion sensor, so the two heights are compared directly (`FramingCoach.cameraRise`). `Tools/ReferenceLibrary/tilts.py` runs it on a Mac and saves `tilts.json`, so nothing is added to the app but 29 KB. 19 of 337 library photos were too uncertain and use the old way, and so do all imports.

Checked on 29 iPhone photos that recorded the phone's real tilt: 1.0° off (median), 3.5° in the worst tenth. Every pair of them, one as the photo and one as the live view:

| | Bodies only | With the photo's tilt |
| --- | --- | --- |
| Error in height, median and worst tenth | 6°, 19° | 2°, 7° |
| Wrong height (over 18°, 194 pairs) gets the right tip | 39% | 97% |
| Right height (within 10°, 494 pairs) gets a tip | 2% | 0% |

These were all taken within 15° of level, and the pairs reuse the same 29 photos. In 375 simulated shoots, photos taken from over 15° too high or low went from 10% to 2%.

Imports need GeoCalib on the phone: about 29 million weights, and its solver has to be rewritten in Swift. It could come with the big model's download.

## Limbs they were asked to move, and showing the photo

Added December 31, 2026. In simulated shoots where someone only hears the tips, most failures were the coach giving up on an arm or leg.

- **The held pose follows the limb the tip is about** (`HeldBody.asked`), once it clearly moves and until the next look. Between looks of the big model on real shoots, a limb that moved was 13° off instead of 41° (68 cases). One that stayed was 6° off instead of 2° (1,316 cases), so no other limb is followed. Only for someone alone.
- **Each direction gets its own 8 seconds.** "Raise" used to use up the time for "forward" too. In 144 of 186 failed shoots another direction would still have helped.
- **"Show them the photo"** (gone since the same day, [rounds](#rounds) do this with compare) replaces "Use the photo as your guide" when the coach gave up on something about the pose. Tapping it opens the photo full screen, to turn the phone around. Closing the photo gives every tip another go. In a mirror it says "Look at the photo". When only the phone is stuck, such as against a wall, the old line stays, because the photo can't help there.

375 simulated shoots where people only hear the tips:

| | Before | Now, nobody looks at the photo | They look and copy it well | They copy it roughly |
| --- | --- | --- | --- | --- |
| Reaches "take the shot" | 43% | 53% | 75% | 59% |

How well people copy a photo they see for a few seconds is a guess, so the last two columns only show the range. The tip comes up in 43% of these shoots, after 29 s in the middle case, and in 3% of shoots where people see the figure. Those reach "take the shot" 98% of the time, 95% before.

## Checking a match

The baseline here includes the uncommitted turn tracking and the stricter definition of the same pose in the pair test.

1. The first large-model reading used to blend with the quick estimate. A second reading 50° off could then look close enough. A fresh numbered look now replaces the old pose. Movement can end a tip early, but only an observed match can start confirmation. The coach says “Stay still for a moment” while it checks. Changing subjects discards the reading and pending results from the previous subject. A tap only counts as a change when the next full look finds someone else, so tapping their face to brighten it keeps the reading. If the first reading takes over 5 seconds, the quick model can judge alone. Readings expire completely after 10 seconds of failed refreshes.
2. The library kept the middle of the ears but lost the direction between them. A close look then had no head angle to compare. The 835 library entries and four individual subjects in group photos now include the vector from the right ear to the left, measured with the Core ML version of SAM 3D Body. The original 40 numbers are unchanged. Older entries still load. When ear direction is missing, the coach can use face yaw or the quick model.
3. A live 3D body could silence a correction from a flat reference. The coach now uses the kind of comparison that actually succeeded. For a bent limb it tries bending in the existing plane. A cropped wrist or ankle no longer decides the direction of the entire limb. When a foot belongs directly under a hip or knee, the coach can name that destination.
4. For an object, hand height is measured from the shoulder, allowing a quarter torso length or 0.3 when only the wrists are confirmed. An inconclusive object check leaves the answer unknown. The camera can retry and the whole-frame check can still ask about it later.

**Recorded shoots.** In one deliberately wrong small-model recording (16.18), “take the shot” fell from 70 to 46 of 279 frames. In the other (15.36) it stayed at 201 of 305, so that wrong pose isn't solved for the small model alone. That recording is from before the app looked for hidden hands, so it can't show whether that check would catch it now. An earlier version of this section said 0, from a rule that only applied when that field was missing. The rule is gone. These are correlated frames from two shoots of the same reference and say little about other photos. On the two wrong-pose recordings with both models, replaying the large readings through `HeldBody` gave zero approvals before and after across 1,760 frames.

**Photo pairs.** With `run.sh pairs 200`, 197 usable photos gave 788 pairs. Head yaw exceeded 25° on 0 of 195 readable retakes. All 162 pairs with similar body direction and head turns over 50° exceeded the threshold. This checks the angle signal against the same model family. It does not measure understanding of spoken directions or independently labeled accuracy.

**375 simulated shoots per mode.** Run the local simulator with `tracked rate 10 auto big settle=3` and `SWIFT_DETERMINISTIC_HASHING=1`. Errors describe completed shoots only. The simulator assumes someone following a named destination knows how to get there.

| Measure | With turn tracking | With confirmation changes |
| --- | --- | --- |
| Finished with the figure visible | 94% | 94% |
| Median time with the figure | 13 s | 13 s |
| Worst limb error with the figure, 90th percentile | 33° | 32° |
| Finished with spoken tips alone | 41% | 40% |
| Worst limb error with spoken tips, median and 90th percentile | 26°, 52° | 24°, 36° |
| Tips shorter than a second with the figure | 6% | 8% |
| Time showing “take the shot” during a 12 s perfect hold | 95% | 82% |

The wait costs time at the start and adds an extra message. Check that tradeoff on a phone, especially in a short shoot. The fraction of perfect poses that never matched stayed at 3%.

## Not tested yet

- "Show them the photo": how well people copy it, and whether 29 seconds is too long to wait for it.
- The photo's tilt on a phone, and for photos taken at more than 15° up or down.
- Tips that ask for two things: whether people do both, and whether two lines are quick enough to read.
- The big model only when needed, on a phone for longer than a minute: how warm it gets. One short shoot stayed cool, and turning stopped in time.
- Hand placement and hidden hands on a phone, only on frames from a screen recording.
- The closer look at a hand and the looking away check on a phone, only on a Mac with frames and recordings from the phone.
- How long the photo itself takes on a phone since the print stopped waiting for it. The recorder saves it.
- Portraits, touching someone to follow them and cut-off feet on a phone. All were checked on a Mac with edited photos and in the simulator.
- Self-framing on a phone: whether the glide feels steady in the hand, and whether tapping to focus still lands on the right spot while the picture is moved.
- A long shoot with several poses. Only two short ones ended in the right pose so far. Battery use is unknown.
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

- **Saying tips out loud**, with "A little more" and "Stop there" during a move. Simulated shoots went from 53% to 54%. The button was also for the person posing, on a screen only the photographer sees.
- **Apple's 3D body pose, live.** Its limb directions were typically 27° to 50° off, against about 9° for InstantHMR. Its phone height and tilt readings also changed between near-identical shots by more than the limits they were checked against.
- **Mixing Vision's joints into InstantHMR's.** No gain.
- **Flipping the photo and averaging, or extra crops, for InstantHMR.** No gain.
- **Hiding limbs the small model is unsure of.** The strictest rules caught about 27% of bad legs. Adding Vision's joints caught 74% but hid 10% of good ones. Nothing worked for arms.
- **Heavier smoothing.** InstantHMR's error is mostly a fixed bias of about 9°, so it only adds delay.
- **Looking again after smaller moves.** At 12° and 20° instead of 30°, simulated shoots gained at most two points and needed up to 30% more looks.
- **Waiting longer before a new tip shows.** Five readings instead of three took tips under a second from 21 to 8 on the recordings, but shoots took 2 s longer because old tips stayed up too.
- **Skipping tips that seem to be fixing themselves.** Looking a full second ahead let a wrong pose match for 10 frames.
- **The big model every second, or on a timer.** See [the big model on the live camera](#the-big-model-on-the-live-camera).
- **Apple's image classifier for a held cup.** It scored a hand holding a green bottle like an empty one.

## Rounds

Added December 31, 2026. People shoot in rounds: look at the photo, take a few, compare, go again. The coach judges the same way as before. `ShootRound` sits on top of it and decides how much of that the person holding the phone gets to hear.

1. **Line up**, with phone tips as before.
2. **Two pose tips at most.** A tip counts once it was up for 2 seconds. After 10 seconds of pose tips, or 20 seconds of any tips with someone in view, it moves on.
3. **"Take a few"**, also when the coach gave up on something. It never says the pose is right. The figure fades and tips stop, but the coach keeps looking, so the ring still turns blue with "Looks good. Take the shot".
4. **"Give them the phone"** after 5 photos. It opens compare, and so does the pile. In a mirror it says "Compare with the photo".
5. **"This time: right hand to their hip"** after "Go again": the one fix from compare, already on screen while the phone changes hands. It stays until that part is right (at least 2 seconds) or for 10 seconds with someone in view. Then phone tips if any are needed, and "Take a few".

Closing compare with the X only starts the count of 5 again. This replaces "Show them the photo".

375 simulated shoots with the big model, before the 20 second limit, stopping at "take the shot" or "Take a few":

| | They see the figure | They only hear the tips |
| --- | --- | --- |
| Pose matches | 71% (98% without rounds) | 27% (53%) |
| "Take a few" | 29%, after 11 s | 73%, after 11 s |
| Worst arm or leg at "Take a few", middle case | 24° off | 54° off |

So people who only hear the tips often start shooting with an arm clearly wrong, and compare has to catch it. In the recorded shoots "Take a few" came after 10 to 28 seconds, and after 60 in one where the phone tips never ended, which is why there is a limit for all tips. Nobody was following a round in those.

## Compare

Tapping the photos in the camera puts the pose photo next to the takes (`CompareView`). `TakeVerdict` gives a finished photo to the same `PersonCoach` the camera uses, with the same limits, so the two never disagree. It names the most urgent thing that is off, talks to the person posing, and draws only that arm or leg on their own body with their own proportions.

- It sits on top of the camera instead of in a cover, so the photo can grow out of the pile and go back into it. The arm starts where theirs is and swings to where it should be, once per take. With Reduce Motion, everything only fades.
- Framing is left out: it is up to whoever holds the phone, and a leg below the edge of a take says nothing about the pose.
- "This one matches" needs every arm and leg the photo shows to be readable in the take. Otherwise it only asks which one they like. The small model also needs Vision to agree, because it gets a lot of room.
- Takes are read once (`PoseReadings.take`) and scoring uses the same reading, so opening compare rarely waits.
- On the library: 100% "matches" for a pose against itself, 97 to 99% when read again up to 2 cm and 5 degrees off, 0% against other poses. Made-up noise, not real retakes. `take-verdict` in the private shoot scripts repeats it.
