# Live coach evaluation

Checks the live camera guidance (`LiveCoach`) without hand labeling. It takes reference photos,
breaks copies of them in known ways (cropped, off-center, too dark, someone else in frame), runs each
copy through the same steps as a camera frame, and counts how often the coach's first instruction
fits the problem. Unchanged and barely changed copies should get "take the shot" or "compare with
the photo".

Run `Tools/ShotCoachEvaluation/run.sh [photo count] [photo folder]` on a Mac with Xcode. It uses the
app's own source files, real Apple Vision and the bundled body model, and defaults to 40 bundled references.

The 816 Pinterest photos the coach was measured on left the app on December 30, 2026. They are on Nathan's Mac in
`~/Documents/poser-pinterest`, with their bodies and cutouts. Pass `~/Documents/poser-pinterest/images` as the photo
folder to test on them. Never put them back in this repository.

Run `Tools/ShotCoachEvaluation/run.sh pairs [photo count] [photo folder]` to check the pose comparison on its own. It compares
each library photo with a retake of itself and with the four closest poses, and scores the tips against the exact
bodies in `bodies.json`. The older matcher that only uses Vision's joints is shown next to it. Results are in
[Live coaching](../../docs/live-coaching.md#measured).

In pairs mode, "following a limb tip helps" means the exact body gets closer to the photo after the move the tip asks for.
Head yaw is measured separately on retakes and on pairs where body yaw is within tolerance but head yaw differs by more than twice the head limit. The counts use only readable angles. The library and live estimates come from the same model family.

Run `Tools/ShotCoachEvaluation/run.sh replay <recording or folder>` to play recorded shoots through the current
coach and see where its tips changed. [How to record one](../../docs/live-coaching.md#record-a-real-shoot).

Edited copies are easier than real shoots. Phone tilt and roll, movement between frames, and face
shadow are not covered, so a good score does not show that guidance helps on location.
