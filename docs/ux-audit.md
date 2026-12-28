# Poser UX audit

**Keep the visual direction. Change what happens between picking a pose and handing the phone back.** A friend should be able to take three photos without asking who moves, whether the shutter works yet, or where the photos went.

This is a walkthrough of all nine mockup boards against [DESIGN.md](../DESIGN.md) and the [full design](../.impeccable/design-full.md). The always-dark camera supersedes the earlier white controls. I used the [friend handoff](redesign-research.md) as the primary scenario. The app still has the previous UI, so these are design findings and proposed behaviors. Timing, gesture recognition, accessibility and actual user behavior remain untested.

## Fix before building the camera

### 1. Keep the photographer in the camera

In [onboarding, frames 5 to 7](onboarding-mockup.png), the owner hands over the phone. One shutter press later, the photographer sees “Your first shot,” “Take another” and “Save to Photos.” They lose the live view, have no visible Done action and could trigger a permission request on someone else's phone. This is exactly when the subject might still be holding the pose.

Keep the viewfinder live. Animate the first take into the bottom-left thumbnail, briefly show “Saved in Shots” after the write succeeds, then restore the cue. Keep the shutter responsive throughout. Move the first-shot celebration and Photos export to the first intentional review. If the write fails, keep the image available for retry and say it wasn't saved.

The owner also needs to see the reference before handing over the phone. Let them enlarge it from the handoff screen and close it without advancing. For a returning photographer, the camera itself has to explain the task because Ready appears only once.

### 2. Make every instruction identify who moves

In [the café sequence](redesign-mockup.png), “Take two steps back” could move either person. “Lift the cup a little” addresses the person who can't see the screen. The [live coach](photo-advice.md) measures limb angles. Prop recognition is only described for a later finishing tip.

| Situation | Suggested cue | Feedback |
| --- | --- | --- |
| Camera too close | “Move the phone back” | Keep the target steady |
| Subject needs to move | “Ask them to step left” | Point in the intended screen direction |
| Wrist too low | “Ask them to raise this hand” | Point at the detected wrist and show where it should go |
| Good match | “Looks good. Take the shot” | Keep the shutter in place |
| Tracking lost | “Bring them back into view” | Clear the stale correction |
| Reference has no usable skeleton | “Use the photo as your guide” | Expandable photo, ordinary shutter, no match promise |

Test mirrored directions face to face. For VoiceOver, name the subject's side when reliable instead of saying “this hand.” Hold a cue through small tracking fluctuations and only announce stable changes. If the person leaves the frame, clear the match immediately.

### 3. Separate a match from a capture

The [dark camera, frame 5](dark-camera-mockup.png) dims the scene, outlines the person and turns the shutter blue. [Picking a best take](takes-mockup.png) uses nearly the same effect. A friend could think the camera already fired, or wait for blue before shooting. Dimming also makes the background harder to check at the exact moment of capture.

Prototype a lighter match state with a ring and the existing text. Reserve the full sticker reveal for review. Give an actual capture distinct feedback through the thumbnail and a light haptic. Compare both versions by asking a first-time photographer when a photo was taken and whether they can shoot early. Keep the shutter available even with no detection.

## Make entry and exit predictable

The [transition board](dark-camera-mockup.png) starts in Poses and ends in Shots. The full spec describes reversing into the source card. The [takes grid](takes-mockup.png) shows Keep shooting without a visible way back to the library. These need one navigation rule.

| Entry | Proposed behavior on close |
| --- | --- |
| Poses, search, Yours or profile saved poses → camera | Return to that collection with the same filter, query and scroll position, even after taking photos |
| Camera → scan → results → camera | Return to the same results. Back returns to scan. Closing scan restores the previous tab |
| First launch → camera | Land in Poses after dismissal. The thumbnail opens the new shoot directly |
| Camera → thumbnail → take → grid | Back from grid returns to the same take. Close review returns to the live pose |
| Shots → take → grid | Back returns to the take, then Shots. Offer “Shoot again” as an explicit new shoot |

After swapping poses, reverse the card animation only if the matching source is still visible. Otherwise fade. Preserve the prior takes and start a new group on the first capture of the new pose. Returning from review should never reset framing.

## Discovery and imports

**Camera currently means scan.** The center camera icon opens a scanner with no shutter. Keep the explicit “Scan this place” button, which avoids accidentally scanning when trying to shoot. Test “Scan” as the label with a framing icon. Offer “Browse poses” both before scanning and alongside populated results. The [empty state](graphics-mockup.png) already has this escape. A plausible but useless set of results needs it too. In the [local evaluation](photo-advice.md), only 26% of suggestions for walls fit. That measures individual picks, not failed scans.

**Planning shouldn't require camera access.** Tapping a card launches capture, while the bookmark appears in the spec and early camera but disappears in later café frames. Give each Poses card a separate bookmark target. Keep a visible saved state and make it work before camera permission. Preserve one tap anywhere else to shoot. Show “Yours” consistently or reveal it explicitly on first save. Use the same collection name in [profile](profile-settings-mockup.png). Show a way to clear a place filter when searching across places.

**A batch can contain several different problems.** In [own photo, frame 4](own-photo-mockup.png), a temporary message reports a skipped image but doesn't identify it. Import clear matches immediately. Keep unresolved thumbnails available through “Review 2 photos” for missing people or multiple people. Let users pick a person, retry or skip individually. Provide a list alternative to tapping overlapping bodies. Explain whether “Use this pose” also saves a single import. Distinguish removing a bookmark from deleting an imported copy. For upper-body references, suppress lower-body cues and use reference-only mode until partial tracking works.

## Review, deletion and sharing

- **Show shoots within a day.** [Shots](dark-mockup.png) pairs a single place icon with a date and a take count. Try a café and a waterfront shoot on the same day. Use the date as the heading, then one tappable cover and count per shoot. Keep place art with the shoot. Give older stickers enough photo context to distinguish two similar sessions.
- **Preserve the difference between closest and favorite.** “Closest to the pose” plus “Pick as best” is strong. Keep the user's pick through later captures. Pinch to inspect eyes and expressions. At normal zoom, swipes change takes. While zoomed, drags pan. Keep the suggestion row's height stable so the filmstrip never jumps.
- **Make destructive selection unmistakable.** “Delete 5 takes” uses the same blue as Keep shooting in the same location. Use the destructive color, show the count, and flag inclusion of the chosen best. Keep Undo available through the grid reflow and restore the prior best and ordering. Specify what happens when the last take is removed. Return to the live pose or Shots according to entry, with Undo still accessible.
- **Preview what leaves the app.** The profile share icon remains over Saved poses even though it exports the sticker sheet. Show it only on Stickers and preview the sheet. From a take, offer “Share photo” and “Share sticker.” In [Peel](peel-mockup.png), call the export “Save sticker to Photos” and provide a visible cancel action. Keep the peel gesture as a shortcut with a button equivalent. For denied Photos access, make clear the local shot is safe.

## Visual and interaction checks

Keep the white edges, the pigeon outside live coaching, the separate instruction area and the dark camera across appearances. The stickers are particularly useful in search, where a silhouette explains a pose faster than its label. The best place to reduce visual emphasis is the live match, where the photographer still needs to judge the real picture.

- The same café image stands in for the reference, live subject and result. This hides the hardest visual problem. Redraw with different people, a different chair height, one occluded arm and a bright window. Show a genuinely wrong pose, the correction and the photo that gets saved. Check that the blue figure doesn't hide the real elbow and that the sticker doesn't cover a face.
- The six [swap options](dark-camera-mockup.png) lack a visible current selection. Mark it with a check, keep the current pose on dismiss and show the new reference immediately on selection. Let a tap on the corner preview show the full reference including surroundings. If drag and pinch still adjust the guide, give them a visible reset and accessible alternatives.
- The 640-point preview on an 844-point screen leaves 204 points for cues, controls and bottom inset. Test long cues at accessibility text sizes on a small phone. Allow wrapping and resize the preview without changing the saved crop. Check the 44-point targets around the reference, grid, close, filters and filmstrip. Verify the white controls over both sky and dark clothing.
- Test with Reduce Motion, Reduce Transparency and VoiceOver. A fade should still reveal the selected reference. Announce capture, selected best and deletion. Give drag selection, long press and peel equivalent single-tap actions.

## First prototype test

Give a pair of people a phone with one pose selected. Ask for three photos, one with a different pose, then have the owner pick a favorite and export the original. Don't explain the controls. Record who moves on the first cue, any pauses waiting for blue, shutter presses versus photos saved, and whether the owner can find both shoots. Then ask them to undo deletion of the favorite.

Run a second pass with a poor scan, camera access denied and a mixed import. Check that each path preserves the user's work. If solo shooting remains a launch goal as [PRODUCT.md](../PRODUCT.md) suggests, test it separately. The current handoff assumes a second person and shows no way to trigger the shutter from the subject's position.
