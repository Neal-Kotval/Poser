# Live coach evaluation

Checks the live camera guidance (`LiveCoach`) without hand labeling. It takes reference photos,
breaks copies of them in known ways (cropped, off-center, too dark, someone else in frame), runs each
copy through the same steps as a camera frame, and counts how often the coach's first instruction
fits the problem. Unchanged and barely changed copies should get "take the shot" or "compare with
the photo".

Run `Tools/ShotCoachEvaluation/run.sh [photo count] [photo folder]` on a Mac with Xcode. It uses the
app's own source files and real Apple Vision, and defaults to 40 bundled references.

Edited copies are easier than real shoots. Phone tilt and roll, movement between frames, and face
shadow are not covered, so a good score does not show that guidance helps on location.
