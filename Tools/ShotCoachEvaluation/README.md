# Shot tip evaluation

Checks the review-screen tips (`LocalShotCoach`) without hand labeling. It takes reference photos,
breaks copies of them in known ways (cropped, off-center, too dark), and counts how often the tips
name the problem. Unchanged and barely changed copies should get no tips.

Run `Tools/ShotCoachEvaluation/run.sh [photo count] [photo folder]` on a Mac with Xcode. It uses the
app's own source files and real Apple Vision, and defaults to 40 bundled references.

Edited copies are easier than real retakes, and light direction is not covered here, so a good
score does not show that tips help on real shoots.
