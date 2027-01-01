# Poser design system, full

Target for the redesign, approved direction. Newest mockups win where they disagree: `shoot`, `library`, `dark`, `dark-camera` and `profile-settings` in `docs/`. The older boards still show navy text, a white camera strip, a dimmed match and a "Camera" tab. Sizes are points on a 390 x 844 screen.

## Principles
1. **Photos bring the color.** The interface is white or soft black, with grey text and one blue. No blue tint in blacks or greys.
2. **One playful thing.** Stickers with a white edge: people cut out of photos, and our own graphics. Never text, buttons, icons or labels. At most one or two graphics per screen.
3. **The figure lives on photos.** It appears only when lining up a shot. Never as a mascot, coach or decoration, and never in the scanner.
4. **No big empty areas.** Photos fill the space. Controls sit in one slim row.
5. **One instruction at a time.** Short, plain, and clear about who moves.

## Colors
| Name | Hex | Use |
| --- | --- | --- |
| Blue | `#2F4DFF` | Pose figure, main buttons, selected tab and place in light mode, shutter ring when matched |
| Sky | `#1FB6FF` | The one body part that still has to move. Never text on white (too little contrast) |
| Ice | `#D6E4FF` | Behind the profile picture in light mode |
| Ink | `#121213` | Text, and the page in dark mode |
| Slate | `#66666B` | Secondary text, unselected tabs |
| Mist | `#F2F2F3` | Round buttons on white |
| White | `#FFFFFF` | Background, cutout edge |

Buttons over the camera or a full photo are black at 50% with white icons. Small marks on a wall of photos (bookmark, number of takes) are white with a soft shadow and no background. An empty bookmark is tinted dark inside so it shows on white. With Increase Contrast on, they get a dark background. No large blocks of color, gradients or background patterns, except the paper people pick for their own sticker page.

Color never carries a state alone. A part to fix is also named in the instruction, and a match also changes the text.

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
- Photo cards: 20 corner radius. Camera frame, and any photo that fills the top of a screen: 30 at the bottom corners. Text fields: 16.
- Main button: 54 tall, full width, fully rounded.
- Round buttons: 46. Every target is at least 44.
- Shadows only under cutouts and controls that sit on photos.
- Messages at the bottom are dark bars with white text. "View" bars leave after 10 seconds or when the page changes. "Undo" stays.

## Components
**Cutout sticker.** Person cut out of a photo with an even white edge and a small soft shadow. The edge is 2 pt on screen at every sticker size, so stickers side by side always match; only very small profile pictures use less. If the cutout is poor, show the plain photo card instead.

**Pop-out card.** A rounded photo with the person's cutout rising out of the top. Used in Poses and for the best take in Shots.

**Camera frame.** Tall photo, 640 of 844, with controls below it so feet are never covered. Shots save at the same shape as the frame.

**Pose figure.** Smooth, faceless body: ball head, tube arms and legs, no hands or feet. Blue at about half strength while lining up, so the person stays visible. Once most of the pose matches, the body fades to faint white and only the part to fix is Sky, with an arrow from the real wrist or ankle to where it goes. Some photos give no usable body, so fall back to the photo reference alone.

**Shutter.** White circle with a white ring, on Ink. It only ever takes photos. When matched only the ring turns Blue, with a thin white outer edge because Blue on Ink is dim outdoors. It is never disabled, even with no one detected.

**Matched.** The ring turns Blue, the figure clears and the text says "Looks good. Take the shot". The scene never dims, so it cannot look like a capture. The sticker effect is saved for after the shot.

**Tab bar.** Poses, Scan, Shots. Solid page color with a thin line on top, no blur or fade. Hidden during scanning and shooting.

## Graphics
Files and renderers are in `docs/graphics/`: `render.swift` for the place objects, `pigeon.swift` for the pigeon's clips, stills and app icon, and `poses.swift` for the Browse by pose tiles. `docs/graphics-mockup.png` shows the older pigeon.
- **Look:** soft 3D in our blues. Round, chunky shapes, few details, bright shadows that never go near black, one dot eye.
- **Pigeon:** round, two blues, one big eye, small beak, and a camera on a strap. It wears the camera everywhere, except when it sets it down to peck and in the drink and backpack tiles. It is a bystander. It never talks, gives instructions, or appears while lining up a shot. Tourist on the welcome screen, standing on the word "Poser", looking around while a scan runs, pecking when nothing matches or a photo gives no 3D model, looking around when a photo has no one in it, taking a photo while the phone is handed over, posing on empty Shots, napping at the bottom of Settings and when camera access is off.
- **Place objects:** cup for Café, taxi for Street, steps for Steps, flower for Nature, boat for Water. Beside the "Poses" title for the selected place, and on outings in Shots where every pose shares one category. It comes from the pose's category, so never describe it as where the photo was taken. Umbrella and camera have no place yet.
- **Empty Shots:** a sticker sheet with person-shaped blanks.
- **Peel:** hold a cutout and its corner curls up. Pull it off, the photo drops away and the sticker lands on your own page, already selected in arrange mode. "Done" sticks it down with a slap and closes. Sharing is a small button next to it.
- **App icon:** the tourist pigeon on Sky, in `docs/app-icon/`. Dark uses the same art on Ink. Tinted uses a flat gray version without the white edge.

## Screens
- **Scan:** the camera, one line, "Scan this place". Nothing drawn on the scene until the scan starts, then the pigeon looks around.
- **Results:** the place on top, matching poses below it as whole, uncropped photos with the white edge around the person, so the two places can be compared. No labels. Swipe for more. "Browse poses" is always offered too.
- **Poses:** place names, "Saved" first, then a two-column wall of pop-out cards. Tapping a pose opens the camera directly, with no detail page. The selected place is underlined and the next one is cut off at the edge, so it is clear the row scrolls. A small white bookmark at the top right of each card saves it, and works without camera access. Its 44 point area never opens the camera. A filled bookmark means saved, and tapping it removes the pose, with "Undo". Holding a card offers the same, and "Saved", where no card shows a bookmark, also has "Select" at the top to remove several: a picked card shrinks a little and gets a check, never an outline, with a red "Remove 3 poses" and one "Undo" for all of them.
- **Camera:** close and bookmark top left, pose cutout top right (tap to see the whole photo, on the same page takes use), instruction below the photo, then takes, shutter and "Swap pose". One round zoom button in the photo's bottom right corner, away from feet: tap to go from 1× to 2×, then 0.5× on phones with an ultra wide lens, then back to 1×, or pinch. The grid button beside the bookmark shows thirds over the photo, turns blue while on and stays how it was left. Focus and brightness follow the person. Tapping the photo picks a spot instead, and dragging up or down then changes the brightness. Volume buttons and Camera Control also take the shot. See `docs/camera-controls-mockup.png`.
- **Shots:** grouped by day. Empty while an account on the phone has shots put away, it says so and offers "Log in", without the username, since anyone could be holding the phone. Each day is one rounded block of covers, one per pose, with 2 point lines between them. Every photo is the same size, 3 across, so a quiet day never looks bigger than a busy one. Short days share a row, each under its own date, and a row that isn't full stays empty at the end. With larger text each day gets its own row. A stack icon and the number of takes sit in the photo's bottom left corner, only when there is more than one. Holding a photo lifts it in the same shape it has in the block and offers "Peel sticker" and "Delete 6 takes". "Select" at the top picks photos across days, each with all its takes, so the title counts photos and the red "Delete 8 takes" counts takes. One "Undo" brings them all back, until a shot, the profile or the camera opens. The title and "Select" stay put while the photos scroll. No scores.
- **Outing:** shots less than about an hour apart, whatever the pose and even if the camera was closed in between. The hour is a starting guess to test. Uses the time and pose already saved with each shot. The cover is the best take of the first pose.
- **Inside an outing:** one section per pose, each with the reference, its takes, its own best and "Shoot again". Going back to a pose adds to its section. An outing with one pose opens its takes directly. Deleting the last take of a pose removes its section, and "Undo" brings back the order and picks.

## First time opening
`docs/onboarding-mockup.png` shows the older flow with one pose pick. The account step is optional, and there is no tutorial.
1. **Welcome:** a crowd of cutouts, the word "Poser" with the live pigeon landing on it, so together they make the logo, then "Copy a pose you like", "Get started", and "I have an account", which logs in and goes straight to Poses. If an account was logged out on this phone, "Log in" is the main button and "Get started" sits under it.
2. **Where do you take photos?** The five place objects, pick any number. The pigeon starts alone, and someone from each picked place jumps out from behind its object to join it, while the others shuffle over. "Next" appears after the first pick.
3. **Tap poses you'd try:** the same people fly onto their own photo cards, in a section per picked place with its name and object. Photos, not bare cutouts, so the place is clear. Tap any number, then "Save 3 poses".
4. **Make an account:** up to three of the picked people fly over and stand with the pigeon. Apple, Google or email, or "Not now". New people then pick a username and name, which can also wait. Hidden for anyone already logged in.
5. **Poses:** the picks fly into Saved. Picked places come first in the row, in the order they were tapped, and the app opens on the first one. Each place starts with the poses whose 3D bodies are closest to the picks.

It is one pigeon the whole way: it lands on Welcome, flies to its spot on each page, takes a photo when a pose is tapped, stands at the bottom while the poses are scrolled, and flies off at the end.

Both questions have "Skip". Only ask what visibly changes the app, so no age, goals or experience. A name is only asked for with a username. The first tap on a pose then brings up:
- **Camera access:** the chosen pose, one reason, "Continue", then the iOS prompt.
- **Hand over:** the photo being copied fills the frame, "Hand your phone to whoever is shooting", then "Ready". The pigeon lands on the photo's bottom edge, on the side with more room, and plays the friend: it takes a photo, the picture flashes softly once, and it takes another now and then. "Ready" works the whole time. Then the pigeon flies off, the person peels off to the corner and leaves the blue figure standing in their place, and the photo drops away to the camera behind it, so the figure needs no explaining. With Reduce Motion it all fades and the pigeon stands still. Shown once a shoot: on the first pose, then again once the camera has been closed for an hour. Closing it without "Ready" doesn't count.
- **Camera:** the normal camera with the pose loaded. Right after the hand over the first line is "Line them up with the blue figure", until it sees someone or 4 seconds pass.

If camera access is refused: "Camera access is off", "Open Settings", "Browse poses". The chosen pose or scan is kept for when they come back, and Poses and Shots still work.

## The shoot
See `docs/shoot-mockup.png`. For two people. Shooting alone is not part of launch.
- **Who moves:** "Move the phone back" is for the person holding it. "Ask them to move this arm out" is for the person posing. If the person is off to one side, the phone turns ("Turn the phone a little right"), never the person, so no one has to work out whose left it is. Turning the body uses "their left". Name body parts, never objects, since live coaching only reads bodies.
- **Taking a shot:** the sticker drops into the bottom left pile with a light tap of haptics and "Saved in Shots", only once the save worked. The camera stays live and the next instruction returns. After a shot that matched, it says "Saved. Take a few more" until something changes. Quick shots in a row only update the pile. If saving fails, keep the photo, say so and offer to retry.
- **Lost the person:** clear the old instruction and any match at once, then "Bring them back into view".
- **No usable body in the photo:** "Use the photo as your guide", with no match shown.
- **Steady text:** hold an instruction through small wobbles.
- **Closing:** back to the same list, place, search and scroll position, with "5 takes in Shots" and "View", which opens that outing. From a scan, back to its results. After first launch, to Poses.
- **Swap pose:** a tick marks the current one. Earlier takes are kept.
- **Small screens and large text:** the photo area shrinks so instructions can wrap.

## Looking through takes
See `docs/takes-mockup.png`. Shots save to Shots automatically, so nothing here is about saving.
- **Take:** tall photo, back and grid top left, pose cutout top right, strip of the whole day's takes with a gap between poses, then delete, peel, "Pick as best" and share. Swipe the photo or the strip. Tapping the photo hides the buttons over it.
- **Going back:** the arrow and swiping the page away both land on Shots, and the photo shrinks into the cover of the pose being viewed.
- **The day's grid:** the grid button opens every take from that day by pose, laid out like Shots. Every take is the same size, two across so near-identical takes are easy to compare, with the best one first under its label. A row that isn't full stays empty at the end. "Shoot again" is on each pose's line.
- **Suggestion:** "Closest to the pose" under the closest take only, a small dot under it in the strip, "Closest" on it in the grid. "Best" is only ever a pick the person made. No score. The person still chooses.
- **Peeling from a take:** photos stay plain until someone taps the peel button or holds the photo. Then the white edge snaps on with the bottom corner curled up, showing foil that moves with the phone, and the line under the photo says "Pull the corner to peel". The sticker stays pinched at that corner: the fold follows the finger from there, and pushing back lays it flat instead of lifting another side. Pull it past halfway to take it off; letting go sooner sticks it back down. The button turns into a close, and swiping to another take also puts the photo back.
- **Best take:** a check on it in the strip. It is the pose's cover in Shots. Until one is picked, Shots uses the closest take.
- **Clear the rest:** the grid selects by tap or drag, then a red "Delete 5 takes", which says so if the best take is included. No confirmation, an "Undo" bar instead, which also brings back the best pick and order. The bar takes the delete button's place and nothing there opens the camera. Black bars rise from the bottom and leave the same way. Swiping one down puts it away from wherever it was let go, a short pull springs back, and for deleted takes that makes it final. Deleting the take being viewed moves to the nearest one left, from the same pose if there is one.

## Using your own photo
See `docs/own-photo-mockup.png`, drawn before the reading page and the card. The plus on Poses takes up to 10 photos, and so does the share menu.
- **Reading:** the photo opens right away and fills the screen. The pigeon stands on its bottom right corner with a magnifying glass, and a small clear circle with a thin white edge moves over the photo where the pigeon looks. No dimming, no drawn glass, no spinner. "Finding the pose". It lasts at least a second, so it never flickers by. A link opens the page before its photo is there: gray, the pigeon with an empty print, "Getting your photo".
- **Found:** the circle stops on the face. Then the photo shrinks into a tilted card like the ones in Saved, on Ice (the page color in dark mode). The person pops out over the top, the pigeon hops to the card's corner and waves, and a big "Got the pose" and the buttons come up. "Use this pose" brings the hand over up over this page, or opens the camera from the new card in Saved.
- **Didn't load:** stays on the page, "That photo didn't load", with "Try again" for a link.
- **Reduce Motion:** no circle, no hop, only fades.
- **Top half only:** stays full screen, says so, and still lets you copy the head and arms. Live coaching on half a body is untested.
- **No one there:** the circle goes away and the pigeon stays and looks around. "Couldn't spot a pose" (never "no one's here", since we might have missed them), "Choose another photo", or "Find poses for this place", which scans the photo. Animals, objects and people whose head and shoulders are out of frame, like passersby behind a photo of food, count as no one and never get a 3D figure.
- **Someone there, but no 3D model:** the same screen with the pigeon pecking, "Couldn't make a 3D model".
- **More than one person:** the biggest person starts picked. Whoever is picked is a sticker and everyone else stays in the dimmed photo, with no circles or boxes. "Tap the person to copy" moves the sticker. The photo zooms in as far as it can with everyone in view. Someone who can't be cut out stays bright and fades softly into the dimmed photo, with no outline. The title sits right under the photo. A wide photo becomes a card in the middle of the screen, below the close button. Library photos with more than one person ask the same way when their card is tapped, with no "Choose another photo". Saving happens per person, and a saved person opens the camera right away. Lists of cutouts, like "Swap pose", show each person on their own.
- **Saving:** every photo used is kept in "Saved", next to bookmarked poses.
- **Share menu notes:** a small sheet over the other app, never Apple's alert. For Instagram, TikTok, Lemon8 and videos the pigeon takes a picture of a photo and the print pops out, "Take a screenshot instead", "Got it".
- **Several at once:** they all land in "Saved" right away as plain photos. The pigeon goes from card to card, each person pops out as it moves on, and the bar says "Finding the pose in 2 of 4", then "4 poses added" with "Undo". Clear ones stay. The rest wait in "Saved" as "1 photo needs a look" until dealt with. "Review" goes one at a time: choose another photo, pick the person, or skip. Closing keeps it for later.

## Profile, settings and search
See `docs/profile-settings-mockup.png`, which was drawn before accounts. No bio, streak, counts, scores or milestones.
- **Getting there:** the person's picture at the top right of Shots. No fourth tab.
- **Profile:** picture, name, "Edit", then the sticker page. It starts empty and only holds stickers the person peeled and stuck there. Tapping a sticker opens a small card at the bottom: the sticker flies down into the photo it was peeled from and leaves an empty spot, next to the day, time, how it ranked among its takes, the pose and "Try this pose". The other stickers fade but stay tappable, and tapping one switches the card. Tapping the photo makes it bigger. Tapping empty space or swiping down closes it and the sticker flies home. "Arrange", or holding any sticker, starts arrange mode: every sticker can be dragged, pinched and turned, one after another, and the last one touched is lifted, on top, and can be shared. To remove one, drag it to the trash, which takes the place of the buttons at the bottom while a sticker is being dragged. Over it the trash turns red and the sticker shrinks above it; letting go there removes it, and dragging away brings it back. There is no remove button, so it is always clear which sticker goes. Empty space scrolls. A row of small round swatches above "Done" picks the paper: plain (default), blue, pink, green, yellow, kraft or dotted, each with a fine paper texture and a deeper version for dark mode. The paper scrolls with the stickers and shows in the shared picture, which is light or dark like the app. "Done" saves the whole page and the close button puts everything back. The first three stickers land big, the next three a bit smaller, then small; ones already placed never change size. Overlapping is fine. One sticker per photo, and deleting the photo removes it. The plus lists the poses that aren't on the page yet, and picking one goes straight to peeling it. Saved poses live on Poses only. Share shows the whole sheet first, with the person's name and picture on top, then sends it as a picture.
- **Edit:** name and picture only, full screen, from "Edit" or the picture itself. The picture is big at the top and moves, zooms and turns right in its circle, with no separate crop step. It starts with the whole head and hair on top of the circle, about the same size in every picture, and the body reaching the bottom. The head may rise out of the circle; once it would be cut off flat, the whole picture stays inside instead. A pose with wide arms starts smaller, so they fit in the circle too.
- **Picture choices:** initials, a library photo, or any sticker. Library photos are cut out too, with "Sticker" and "Photo" to switch. Six flat background colors: plain, blue, yellow, orange, green, pink. They hide for a plain photo, which covers the circle.
- **Settings:** one page. Also save shots to Photos (off at first), Appearance (System, Light, Dark), shots on this phone, delete everything, how Poser works, send feedback, privacy policy, version.
- **Account:** first in Settings. Logged out, it is one row, "Make an account or log in". Logged in, it is the @username, which opens email, how they log in, change password (email only) and delete account, then "Log out". Logging out asks first, goes back to Welcome, clears the first-run answers and hides that account’s shots, saved poses, stickers and profile until they log in again. A new account keeps what was on the phone. Logging in asks before adding it, because it could be someone else’s. Deleting an account leaves its photos on the phone. The profile shows the @username under the name, and Edit changes it. Logged out, "Make an account" sits next to Edit.
- **New password:** three thin bars under the field and one line that lists only what is still missing: 8 characters, an uppercase letter, a special character. One bar means something is missing, two that it can be used, three that it is also long. The bars grow with every letter and fill as one, so they never jump. Blue in light mode and white in dark, pale at first and full color once it is strong, never red or green, and the line always says the same thing in words. It keeps its height, so nothing moves while typing. The rules also live in Firebase, see `docs/password-rules.md`.
- **Delete everything:** asks first because there is no undo, and says what goes: shots, saved poses, name and picture, and recent searches. Photos already in the library stay.
- **Search:** recent searches, then poses by what the body is doing. Places stay on Poses. Needs every pose labeled.
- **Wording:** say "sticker" in the app, not "cutout". Accounts are only ever "Make an account", "Log in" and "Log out".

## Dark look
See `docs/dark-mockup.png` and `docs/dark-camera-mockup.png`. Same layouts, photos and stickers in both looks.

| Use | Light | Dark |
| --- | --- | --- |
| Page | White | Ink `#121213` |
| Tiles, quiet buttons, sheets | Mist | `#222224` |
| Text | Ink | White |
| Secondary text | Slate | `#A3A3A8` |
| Links, selected tab | Blue | White |
| Dividers | `#E7E7E9` | `#2E2E30` |
| Delete | `#D92D3A` | `#FF7F86` |
| Main button | Blue | Blue |

- White sticker edges stay white. Blanks on empty Shots use `#2A2A2C`.
- **The camera is always dark,** whatever Appearance says. That covers scanning, results, lining up, "Swap pose", takes opened from the camera, and the camera access message. Takes opened from Shots follow Appearance.
- **Going in:** the tapped card grows into the camera while its sticker moves to the top right corner, so the dark arrives with it. Closing reverses it if that card is still on screen, otherwise it fades. Under Reduce Motion, fade instead.

## Access and motion
Support VoiceOver, Dynamic Type and Reduce Motion. The outline fades in instead of snapping under Reduce Motion. In the sharing, account and report steps the page fades while its content rises, stickers pop up last and the pigeon keeps moving. Under Reduce Motion the page only fades and the pigeon stands still. Peel, long press and drag to select each need a plain button too.

## Logo
`PoserLogo`: "Poser" in tight Instrument Sans Bold, in Ink, with the pigeon posing on top. The pigeon does the posing, so the letters stay straight and plain. Very small, or next to the app icon, use the word alone. See `docs/logo-mockup.png`.

## Sharing
See `docs/side-by-side-mockup.png`. Sharing a take opens on **Side by side**: the pose and the shot next to each other, with people stepping out of their photos, on the paper from the person's own sticker page, with the logo at the bottom right. It is a square, light or dark like the app, and has no score. "Photo" and "Sticker" sit next to it. One "Share" button and one "Save to Photos" button work on whichever is picked, and the preview is exactly what gets sent. If someone can not be cut out, their side is the plain photo and "Sticker" is not offered. If saving to Photos fails, say the shot is still in Poser.

### Adding to Poses
See `docs/share-mockup.png`. Built, but off until it is turned on in Firebase.
- **Start:** an "Add to Poses" row under the share buttons, only for photos taken in Poser. The rules show once, before the first share.
- **Adults only:** the person sharing and everyone in the photo. Every photo is checked by a person before it shows.
- **Card:** the same as every other pose. The username shows on hold, never under the card. No likes, comments, followers or counts.
- **Age:** "Agree" asks Apple if they are 18 or older. If they are younger or say no, it says so above the button and nothing is saved.
- **Sending:** the card as others will see it, the place guessed from the pose that was copied, "Show my username", and one line to tick that everyone is an adult and said yes. It starts unticked and "Send" waits for it. Afterwards "Shared poses" opens with "Waiting for a check".
- **Decided:** a "View" bar says "Your pose is in Poses" or "wasn’t added" the next time the app is open. "Shared poses" in Settings always says why, and "Remove" is always there.
- **In the feed:** shared poses come first in their place, newest first. New ones wait until the app is opened again so the page never moves, and removed ones go right away.
- **In the camera:** the username is under the sticker. The full photo has "More from @username" and "Report".
- **Their page:** picture letter, username and poses only. The menu has "Report" and "Block". Blocking is quiet and undone in Settings.
- **Report:** in the hold menu, no account needed. "I'm in this photo" comes first and hides the photo from everyone right away while it is checked. It asks for a name and email. Every report ends with a number and "Block".
- **Report on the web:** the same questions at `/report`, for people without the app. They describe the photo instead of holding it.
- **Settings:** "Privacy and safety" has shared poses, blocked people, how to report, contact, community rules and terms.

## Not decided yet
- How close a body has to be to count as matched. Bodies differ from the reference, so test on a phone.
- Whether the tab bar uses native Liquid Glass.
- Error screens.
