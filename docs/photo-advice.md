# How the photo advice works

Poser measures the reference photo and the live camera the same way, compares them, and tells you the most useful thing to change. It uses Apple Vision, the phone's motion sensors, two existing body models (SAM 3D Body and InstantHMR), and rules in this repo. The finishing tip also uses Apple's on-device model. There is no custom trained model.

## Live coach

`LiveFrameAnalyzer` turns a camera frame into a `LiveReading`. `LiveCoach` compares readings with the reference's `ShotSpec` and returns one `CoachInstruction`, shown as an arrow or a short line.

It covers distance, framing, level, body turn, phone height, pose, face shadow, and scene light. See [Live coaching](live-coaching.md) for the order, limits, and measurements.

## Scene matching

`SceneMatcher` compares a scanned place with each reference: 60% on what Apple's image classifier sees in it, 40% on color and light. Labels for bundled photos are made ahead of time in `Poser/PinterestLibrary/scene-labels.json`. [Regenerate them](../Tools/ReferenceLibrary/README.md#scene-labels) when the photos change; a test fails if any are missing.

## After the shot

No screen has shown these since the redesign. The code and its tests are still there.

- `LocalShotCoach` gives up to three tips on pose, framing, light, and distance.
- **Finishing tip:** when the pose scores 85 or more, `PhotoDetails` compares small details in both photos (looking at the camera, smiling, hands, props) and shows at most one pre-written line. It needs iOS 27 and Apple Intelligence. Without them, or if the model declines a photo, no tip appears.

Never compare the brightness of one person's face with another's. That would treat skin tone as a lighting problem.

## Measured results

These come from tests on a Mac or in the simulator, not from real shoots. December 2026.

| Part | Test | Result |
| --- | --- | --- |
| Live coach, before it used 3D bodies | 45 simulated shoots | 41 ended in a good shot, in about 9 to 10 seconds |
| Scene matching | 160 photos of empty places, top 8 picks | 71% of picks fit the place (55% before labels); 4% of scans had no fitting pick (26% before) |
| Finishing tip | 90 references not used for tuning | 96% of tips were right; 5% of near-identical shots got a tip they didn't need |

## Known limits

- Scene matching and the finishing tip have never run on a real iPhone. Light tips, speed, and heat there are also unchecked.
- Scene matching is weak for plain walls (26% of picks fit) and gardens (43%).
- The finishing tip often stays quiet about gaze: it was right 11 of 11 times, but answered on only 11 of 90 photos.
- The tips from `LocalShotCoach` have not been scored on their own.
- Photos with several people, and fairness across skin tones, have not been tested.

## Tried and dropped

- **A fine-tuned Qwen vision model and cloud Gemini advice.** Qwen gave poor results, and Gemini meant sending photos to a cloud service.
- **Judging a shot without a reference.** Apple's aesthetics score, FocalNet, and a model trained on Unsplash Lite did not beat simple rules.
- **CLIP for scene matching.** It tied Apple's built-in labels, so it wasn't worth bundling.
- **Finishing tips about leaning, crossed arms, bags, books, and flowers from one look at the whole person.** The model didn't read them reliably enough. Close-ups of each hand, checked against the 3D body, work: see [live coaching](live-coaching.md).
- **Mood, such as "look more relaxed".** Apple's model refused both looks on 24 of 53 faces, and all 24 were people who weren't smiling.
