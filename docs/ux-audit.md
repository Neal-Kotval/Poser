# Poser UX audit, second pass

Reviewed commit `3dd5c3e` against the [updated spec](../.impeccable/design-full.md) and the five boards linked below. This is a static walkthrough for two people sharing one phone. Gesture timing, outdoor readability and how people interpret the cues still need a prototype.

**Keep the revised camera. Change the library grouping before building it.** The first shot now stays live, the reference is visible at handoff, Scan describes its action, and closing restores the starting collection. The biggest remaining gap is what the owner sees when they get the phone back.

## 1. One cover per camera session, one best take per pose

[Library 5 to 7](library-mockup.png) shows two shoots with different settings. That example makes separate covers look useful. Try five poses against the same café wall. Five nearly identical covers fill three rows of Today, repeat the cup five times and force the owner to remember which thumbnail contains which takes. The first audit recommended grouping takes by pose. I'd keep that for comparison and change how those groups appear in Shots.

**Proposed example**

Today → one photo labeled “5 poses · 18 takes” → five pose groups, each with its own best take and filmstrip. For a single pose, open the take directly. Reuse the existing grid with pose sections for multiple poses. Keep “Closest to the pose” scoped to one reference. Scores across different references shouldn't decide the cover.

| Action | Expected result |
| --- | --- |
| Try A, switch to B without shooting, then shoot C | One cover with A and C. No empty B |
| Return to A and shoot again | Append to A, preserving its chosen best |
| Open the thumbnail while shooting | Show the latest take. Grid shows all poses from this session. Close restores the current live pose |
| Close after 18 successful saves | “18 takes in Shots” and View open that same session |
| Leave for a different location, then reopen the camera | Start a new session on the first successful save, even with the same pose |
| Delete the last take of a pose | Remove its section, fall back to a remaining cover, and let Undo restore the original order and picks |

Use the first photographed pose's best as a stable default cover. Keep one sticker per pose on [Profile 2](profile-settings-mockup.png), so grouping doesn't shrink the sticker sheet. Omit place art on mixed categories. The cup describes the reference, so it can't reliably identify an outing.

**The tradeoff is closing to find another pose.** [Swap pose](dark-camera-mockup.png) shows six choices. If the seventh requires closing, the session splits anyway. Put “Browse all” inside Swap with Saved and search. Dismiss back to the same live camera. Explicit close ends the session. “Shoot again” from the library starts a new one. Test this boundary before adding automatic grouping by time or location.

## 2. “Ask them” solves who moves. Left still needs work.

[Shoot 2 to 4](shoot-mockup.png) clearly separates “Move the phone back” from “Ask them to…”. Keep that grammar without a tutorial. The remaining problem happens when the friend repeats the instruction aloud. Facing each other, their lefts are opposite.

- For the horizontal arrow shown, try **“Ask them to move to your left.”** The photographer can say “a little to my left.” Keep the arrow in screen coordinates. Test with the subject facing toward and away from the camera.
- In frame 4 the bright target floats over the bench. The arrow starts near the head. “Lower this arm” leaves the photographer to connect the hand, elbow and target. Start the arrow at the real wrist and end it at the target. For this image, try **“Ask them to lower the hand by their face”** only if that relationship can be detected. Otherwise use the reliable body side and a simple cue.
- Frame 6 still shows the hand covering the face despite the correction in frame 4. The café reference has the hand much lower. Redraw the actual correction before judging whether “Looks good” feels earned. If the matcher accepts that difference, decide which deviations matter before tuning the animation.

## 3. Keep the ring with the words

[Shoot 5 to 7](shoot-mockup.png) and [Dark camera 5](dark-camera-mockup.png) work because the guide clears and “Looks good. Take the shot” gives an explicit action. The ring alone doesn't mean “now.” It actually gets darker when ready. Blue against Ink is about 3.23:1, compared with roughly 18.7:1 for white. That's a reason to test in sunlight, not a reason to bring back dimming.

Keep the white center and the text. If people miss the change, try a slightly thicker blue ring with a thin white outer edge. Don't add a second haptic that could feel like capture. Check the sequence **ready → press → saved → still ready**. If the subject holds the pose, immediately repeating “Take the shot” may imply the press failed. Try “Hold that pose” after a successful match capture until something changes. Let rapid saves update the thumbnail count without repeatedly displacing live guidance.

The thumbnail in Shoot 6 shows a different scene from the shot in 5. Dark camera 5 to 6 also changes subjects. Use a continuous example so it's possible to verify the last photo, active reference and selected take at a glance.

## 4. Keep bookmarks in discovery, simplify Saved

[Library 1 to 3](library-mockup.png) and [Dark 1](dark-mockup.png) show a worthwhile trade. A visible shortcut lets people plan without opening the camera. The small dark circles generally recede, but the white filled states compete with faces and sticker edges. In Saved every card repeats the same information.

- Keep the corner action in discovery and search results. Give the small glyph a separate 44-point hit area. Verify a near miss doesn't launch the camera while someone is trying to save.
- In Saved, use a visible Select action for removal and a context menu for individual items. Explain when removing an imported reference deletes Poser's copy. Offer Undo. Keep card tap for shooting.
- The place row ends cleanly at Grass even though Water is also available. Show a partial next item or another indication of horizontal scrolling. Give the active place a non-color cue in both themes.

## 5. Other interaction gaps worth drawing

| Evidence | What to change |
| --- | --- |
| [Library 3 and 4](library-mockup.png) | “1 needs a look” depends on a temporary Review action. Keep unresolved items accessible in Saved after dismissal. Distinguish closing review from skipping that photo. |
| [Library 6 and 7](library-mockup.png) | Red makes delete clearer, but the grid immediately reflows and puts Shoot again under the same thumb. Prevent a double tap from launching capture. If the previously viewed take was deleted, Back should show its nearest survivor. Keep Undo available there. |
| [Library 8](library-mockup.png) | The two previews clearly distinguish photo and sticker. Draw the one-photo version when extraction fails, and show that the local take remains safe if Photos export fails. |
| [Dark 2 and 6](dark-mockup.png) | The silhouette search tiles and empty Shots action work well. Check the search layout with the keyboard open and large text. Make the lower categories scroll above the keyboard. |
| [Profile and settings 2, 5, 6, 8](profile-settings-mockup.png) | Preview the full sticker sheet before sharing, especially when it extends below the screen. Clarify whether “Delete everything” also resets the profile and recent searches. On permission return, restore the selected pose or scan. |

## Next prototype test

Give a pair the phone without explaining the controls. Ask them to save a pose, take a photo before the guide matches, then follow the left and arm cues. Ask when they think a photo was taken. Observe whether the correct person moves, which direction they move first and whether the photographer waits for blue.

Then have them try five poses at one café, including one outside the six suggestions, and return to the first. Compare five covers against one grouped cover using the same photos. Ask the owner to find the second pose, pick a favorite, export the original and undo a deletion. Track wrong covers opened, lost takes, extra taps and whether the owner can predict where the next shot will go.
