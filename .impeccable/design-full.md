# Poser design system, full

Target for the redesign, approved direction from the mockups in `docs/redesign-mockup.png`. Sizes are points on a 390 x 844 screen.

## Principles
1. **Photos bring the color.** The interface stays white, ink and blue, in light and dark.
2. **One playful thing.** Stickers with a white edge: people cut out of photos, and our own graphics. Never text, buttons, icons or labels. At most one or two graphics per screen.
3. **The figure lives on photos.** It appears only when lining up a shot. Never as a mascot, coach or decoration, and never in the scanner.
4. **No big empty areas.** Photos fill the space. Controls sit in one slim row.
5. **One instruction at a time.** Short, plain, and clear about who moves.

## Colors
| Name | Hex | Use |
| --- | --- | --- |
| Blue | `#2F4DFF` | Pose figure, main buttons, selected tab and place, shutter when matched |
| Sky | `#1FB6FF` | The one body part that still has to move. Never text on white (too little contrast) |
| Ice | `#D6E4FF` | Ring around the matched shutter, soft highlights |
| Ink | `#10142B` | Text, shutter ring |
| Slate | `#5F6578` | Secondary text, unselected tabs |
| Mist | `#F1F2F5` | Round buttons on white |
| White | `#FFFFFF` | Background, cutout edge |

Buttons over photos are Ink at 55% with white icons. No large blocks of color, gradients or background patterns.

Color never carries a state alone. A part to fix is also named in the instruction, and a match also changes the text and draws the outline.

## Typography
Instrument Sans (SIL Open Font License, include the license file when bundling). Every style scales with Dynamic Type.

| Role | Size | Weight |
| --- | --- | --- |
| Screen title | 34 | Bold |
| Pose title | 28 | Bold |
| Camera instruction | 22 | Semibold |
| Section title | 20 | Semibold |
| Body, buttons, places | 17 | Regular, Semibold, Medium |
| Captions, pose names | 15 | Regular or Medium |
| Small button labels | 13 | Medium |
| Tab labels | 11 | Medium |

Titles use about -2% letter spacing. Sentence case everywhere.

## Shape and spacing
- 20 side margin, 14 between cards.
- Photo cards: 20 corner radius. Camera frame: 30 at the bottom corners.
- Main button: 54 tall, full width, fully rounded.
- Round buttons: 46. Every target is at least 44.
- Shadows only under cutouts and controls that sit on photos.

## Components
**Cutout sticker.** Person cut out of a photo with an even white edge and a small soft shadow. If the cutout is poor, show the plain photo card instead.

**Pop-out card.** A rounded photo with the person's cutout rising out of the top. Used in Poses and for the best take in Shots.

**Camera frame.** Tall photo, 640 of 844, with controls below it so feet are never covered. Shots save at the same shape as the frame.

**Pose figure.** Smooth, faceless body: ball head, tube arms and legs, no hands or feet. Translucent Blue while lining up. Once most of the pose matches, the body fades to faint white and only the part to fix is Sky. Some photos give no usable body, so fall back to the photo reference alone.

**Shutter.** White circle with a white ring, on Ink. It only ever takes photos. When matched it fills Blue with a soft Blue glow. It is never disabled.

**Matched moment.** The background dims and a white outline snaps around the person. This is the one big moment. If the live cutout is too slow, show it right after the shot.

**Tab bar.** Poses, Camera, Shots. Hidden during scanning and shooting.

## Graphics
See `docs/graphics-mockup.png`. Files and the renderer (`render.swift`) are in `docs/graphics/`.
- **Look:** soft 3D in our blues. Round, chunky shapes, few details, bright shadows that never go near black, one dot eye.
- **Pigeon:** a bystander. It never talks, gives instructions, or appears while lining up a shot. Tourist (with camera) on the welcome screen, looking around while a scan runs, pecking when nothing matches, posing on empty Shots, napping at the bottom of Settings and when camera access is off.
- **Place objects:** cup for Café, taxi for Street, steps for Steps, flower for Grass, boat for Water. Beside the "Poses" title for the selected place, and beside each day in Shots. Umbrella and camera have no place yet.
- **Empty Shots:** a sticker sheet with person-shaped blanks.
- **Peel:** hold a cutout and its corner curls up, then send it as a sticker or save it. See `docs/peel-mockup.png`.
- **App icon:** the tourist pigeon on Sky, in `docs/app-icon/`. Dark uses the same art on Ink. Tinted uses a flat gray version without the white edge.

## Screens
- **Scan:** the camera, one line, "Scan this place". Nothing drawn on the scene until the scan starts, then the pigeon looks around.
- **Results:** the place on top, matching poses as large cutouts across the edge of the photo. Swipe for more.
- **Poses:** place names, then a two-column wall of pop-out cards. Tapping a pose opens the camera directly, with no detail page.
- **Camera:** close and save top left, pose cutout top right (tap to see it large), instruction below the photo, then takes, shutter and "Swap pose".
- **Shots:** grouped by day, best take large, older shoots as a row of cutouts. No scores.

## First time opening
See `docs/onboarding-mockup.png`. No account and no tutorial.
1. **Welcome:** a crowd of cutouts, "Copy a pose you like", one button.
2. **Pick one to try:** six poses. Tapping one moves on. "Use my own photo" below, "Skip" goes to Poses.
3. **Camera access:** the chosen pose, one reason, "Continue", then the iOS prompt.
4. **Hand over:** "Hand your phone to whoever is shooting", then "Ready". Shown once.
5. **Camera:** the normal camera with the pose loaded.
6. **First shot:** the person as a cutout, "Take another", "Save to Photos". Shown once. Photos access is asked only on that tap.

If camera access is refused: "Camera access is off", "Open Settings", "Browse poses". The chosen pose is kept, and Poses and Shots still work.

## Looking through takes
See `docs/takes-mockup.png`. Shots save to Shots automatically, so nothing here is about saving.
- **Take:** tall photo, close and grid top left, pose cutout top right, strip of takes, then delete, "Pick as best" and share. Swipe the photo or the strip.
- **Suggestion:** "Closest to the pose" under the closest take only. No score. The person still chooses.
- **Best take:** the white edge snaps around the person. That cutout is used in Shots. Until one is picked, Shots uses the closest take.
- **Clear the rest:** the grid selects by tap or drag, then "Delete 5 takes". No confirmation, an "Undo" bar instead. With four or fewer takes, two columns.

## Using your own photo
See `docs/own-photo-mockup.png`. The plus on Poses takes up to 10 photos.
- **Found:** the white edge snaps around the person, "Got the pose", "Use this pose".
- **Top half only:** says so, and still lets you copy the head and arms. Live coaching on half a body is untested.
- **No one there:** "Choose another photo", or "Find poses for this place", which scans the photo.
- **More than one person:** outline everyone, "Tap the person to copy". Not drawn yet.
- **Several at once:** no review page. They land in "Yours" with a count and "Undo". "Yours" also holds poses bookmarked in the camera.

## Profile, settings and search
See `docs/profile-settings-mockup.png`. No account, bio, streak, counts, scores or milestones.
- **Getting there:** the person's picture at the top right of Shots. No fourth tab.
- **Profile:** picture, name, "Edit", then two views. "Stickers" is the best take from each shoot on one sheet. "Saved poses" is the same list as "Yours" on Poses. Share sends the sticker sheet as a picture.
- **Edit:** name and picture only. The picture can be one of their stickers or a photo.
- **Settings:** one page. Also save shots to Photos (off at first), Appearance (System, Light, Dark), shots on this phone, delete everything, how Poser works, send feedback, privacy policy, version.
- **Delete everything:** asks first because there is no undo, and says how many shots and saved poses go. Photos already in the library stay.
- **Search:** recent searches, then poses by what the body is doing. Places stay on Poses. Needs every pose labeled.
- **Wording:** say "sticker" in the app, not "cutout".

## Dark look
See `docs/dark-mockup.png` and `docs/dark-camera-mockup.png`. Same layouts, photos and stickers in both looks.

| Use | Light | Dark |
| --- | --- | --- |
| Page | White | Ink `#10142B` |
| Tiles, quiet buttons, sheets | Mist | `#20263F` |
| Text | Ink | White |
| Secondary text | Slate | `#A9B0C8` |
| Links, selected tab | Blue | `#8FB0FF` |
| Dividers | `#E6E8EE` | `#2A3150` |
| Delete | `#D92D3A` | `#FF7F86` |
| Main button | Blue | Blue |

- White sticker edges stay white. Blanks on empty Shots use `#262D4A`.
- **The camera is always dark,** whatever Appearance says. That covers scanning, results, lining up, "Swap pose", takes opened from the camera, and the camera access message. Takes opened from Shots follow Appearance.
- **Going in:** the tapped card grows into the camera while its sticker moves to the top right corner, so the dark arrives with it. Closing reverses it. Under Reduce Motion, fade instead.
- The older camera, scan and takes mockups show a white strip. This replaces them.

## Access and motion
Support VoiceOver, Dynamic Type and Reduce Motion. The outline fades in instead of snapping under Reduce Motion.

## Not decided yet
- Whether the tab bar uses native Liquid Glass.
- Error screens.
