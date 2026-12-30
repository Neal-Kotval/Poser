# Poser UX audit, implemented app

December 28, 2026 · Release simulator build · 473e6a4 plus local HomeView and ProfileView edits

| Dimension | Score | Main observation |
| --- | --- | --- |
| Accessibility | 2/4 | Live announcements and scalable type work in the implementation. Many photos sound identical. |
| Performance | 3/4 | Lazy feed and cached thumbnails. Capture still encodes two images on the main actor. |
| Appearance and theming | 4/4 | The white cutout edges, blue controls and restrained camera UI work across both appearances sampled. |
| Platform conformance | 3/4 | Pass. The picker, sheets and share flow feel native. Some filter targets are narrow. |
| Adaptivity | 3/4 | The feed switches to one column at accessibility sizes. Large cards can run into the category rail. |
| **Total** | **15/20** | **Good native foundation. Release blocked by the reference library.** |

One P0, four P1s, five P2s and one P3. The score covers native UI quality. It does not certify distribution readiness.

**Keep** the six visual choices, the handoff showing the chosen pose, the one-line camera prompt, the filmstrip and the explicit Photos opt-in. The sticker treatment ties discovery to the finished photo. Avoid adding a tutorial or more permanent camera controls. The biggest gains come from making each state tell the truth.

## P0 · Before distribution

**1. Replace the development library.** Done December 30, 2026: the Pinterest photos are out. What this said before: All 816 records in Poser/PinterestLibrary/catalog.json have unverified rights. README.md:70 explicitly excludes them from distribution. The Release build copies the directory, including 23 references excluded from suggestions. Replacing just the visible feed leaves those assets in the package. Replace or clear every asset for distribution, regenerate previews, stickers, body and scene data, and update the hardcoded selections in HomeView.swift:171 and ReferenceSearch.swift:24. Check the built bundle, all six first choices, welcome collage, search examples and previously saved IDs. Block packaging if development-only entries remain.

## P1 · Fix before release

**2. First-time coaching implies the photographer lost someone.** Camera.swift:101,108,618 and LiveCoach.swift:316,359,543. Both initial acquisition and loss use the same state. The display maps even a prepared starting cue to “Bring them back into view.” This appeared in the sample camera with a visible person. Start with the available height and distance, falling back to “Get them in frame.” Reserve “Bring them back into view” for a previously tracked person. Test a fresh pose, tracking loss, recovery and a swap with VoiceOver. The simulator cannot establish detection accuracy.

**3. The grid calls a fallback “Best.”** ShootStore.swift:22–26 and ProfileView.swift:312–329,418,505–536,627. The grid marks the closest match or even the first unscored take as Best. The strip and deletion warning use the person's explicit choice. A take can say Best, offer Pick as best and get no best-take warning. Keep the automatic cover, reserve Best everywhere for a manual pick and use “Closest to the pose” only with a score. Test unscored, scored, picked, unpicked, deleted and restored states. A background score must never look like a user decision.

**4. Search contradicts the place filters.** HomeView.swift:163–169,768, ReferenceSearch.swift:35–45 and ReferenceCatalog.swift:221–235. Counts below use the 793 sticker-backed records and the implemented literal matching rules. These terms have no additional pose aliases.

| Visible term | Filter | Typed search |
| --- | ---: | ---: |
| Steps | 79 | 0 |
| Grass | 183 | 0 |
| Water | 165 | 83 |
| Street | 279 | 103 |

Share one place vocabulary between both paths. Expand the place term before applying a pose qualifier. Verify identical ID sets for each exact filter name and test “steps sitting.” Consider “Parks” or “Outdoors” after reviewing the landscape images. For no results, try “Search by place or pose, like café or sitting.”

**5. Delete everything omits pending imports.** ProfileView.swift:1437,1468 and InspirationStore.swift:53–54,143. The confirmation counts accepted imports and bookmarks. Clearing removes the entire import folder, including photos awaiting review. With only pending imports it can report zero saved poses. Include a separate pending count, use singular forms and mention profile stickers. Example with one pending import, “Delete 2 takes, 1 saved pose and 1 photo awaiting review? This also clears your profile, stickers and recent searches. Copies in Photos stay there. You can’t undo this.” Verify Cancel preserves pending originals and Delete clears them.

## P2 · Next pass

**6. VoiceOver cannot distinguish neighboring choices.** HomeView.swift:614,1075, Camera.swift:933 and ProfileView.swift:81. The 793 suggestions have 26 titles, including 48 instances of “Street · Walking.” Shots covers announce only counts. Add reviewed descriptions to the replacement library, for example “Seated, looking right, holding a cup.” Announce saved state and distinguish Shots covers by pose, time and take count. Test choosing a particular reference and returning to its takes without sight.

**7. Swap buries the owner's choices.** Camera.swift:719–739,890–901. The sheet is scrollable, but same-setting matches precede imports and bookmarks. A friend may have to scroll past dozens of poses to reach one the owner saved. Offer a Saved filter including imports, keep the current selection visible and preserve the live session. Test with a saved beach pose while shooting in a café.

**8. The two save paths can produce different photos.** Camera.swift:978–1012, ShootStore.swift:139–150,294 and ProfileView.swift:959. Automatic Photos saving receives the capture. Later export uses a JPEG capped at 1,800 pixels on its longest side at quality 0.84. With automatic saving off by default, the user may only have the reduced copy. Preserve the original for export or explain the limit before capture. Compare dimensions and detail for the same high-resolution device capture through both paths. Profile repeated captures on device before moving encoding off the main actor.

**9. Empty and failure copy overstates what happened.** Use the following replacements. Keep the direct recovery buttons.

| Where | Current | Suggested |
| --- | --- | --- |
| Shots, ProfileView.swift:109 | Take one and your sticker goes here. | Your photos will show up here, grouped by pose. |
| Import, HomeView.swift:1559 | No one in this photo | Couldn’t find a person |
| Peel, PeelView.swift:535–536 | This photo has no person to cut out. | Couldn’t make a sticker from this take. Try another photo. |
| Scan, Camera.swift:614 | Point at where you want to shoot | Aim at the spot where they’ll stand |
| Settings, ProfileView.swift:1402 | Send feedback | Open GitHub Issues |

The last link opens a new GitHub issue. Tell people where they're going before they include personal photos. For seated poses use the more general “Aim at the spot for your photo.”

**10. Cutouts crowd the filters at larger sizes.** HomeView.swift:452–478,544–578 and Design.swift:397–409. On iPad and the accessibility-size phone the first head reaches the rail boundary. The top inset stays fixed while the cutout can extend upward by about 18% of card height. Derive clearance from card height, cap oversized cards or add a column on wide screens. Give every filter at least 44 points of tappable width as well as height. Recheck the tallest subject in each column at the top of the feed.

## P3 · Polish

**11. Set up the two-person use case earlier.** HomeView.swift:909–912 and Motion.swift:212. “Copy a pose you like” works. Replace the repeated invitation below it with “Pick a pose, then hand your phone to a friend. Poser will guide them.” Keep “Pick a pose” and the existing Ready handoff. Check that first-time users know who holds the phone before granting access.

## Recommended actions and verification

1. Resolve the library and record descriptions together. Retest the first run with the replacement assets.
2. Fix the four state and data mismatches before cosmetic work. Use clarify for copy, harden for state handling, adapt for sizing and optimize for measured capture stalls.
3. Run a two-person outdoor test on a physical iPhone. Have the owner import a group photo, choose a person, hand over, swap to a saved reference, take several photos, pick a favorite, undo a deletion, peel and export. Repeat with camera and Photos access denied and with VoiceOver. Check whether the friend can follow left/right cues without help.

**Evidence limits.** Built and inspected iOS 27.2 simulator screens on iPhone 17e and iPad Pro 13-inch. Samples included welcome, first choices, light and dark feeds, accessibility XL, empty and populated Shots, review, sample camera and Scan. Used launch arguments and existing simulator data. Other paths including permissions, import, destructive actions, profile, sharing and persistence were traced in source. No physical camera, instrumented performance, complete assistive technology session or individual review of every photo. The earlier mockup audit remains separate.
