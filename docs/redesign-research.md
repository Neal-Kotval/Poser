# Poser redesign research

**Design for the moment someone hands a friend their phone.** The friend should see the intended picture, know who needs to move, and take several photos without learning the app. The person posing should get the phone back with all the takes together.

This is a design hypothesis. I reviewed the [product brief](../PRODUCT.md), [roadmap](../README.md), [design system](../DESIGN.md), [evaluation](photo-advice.md) and SwiftUI flows. I inspected launch, Home, guided capture with a simulated arrow, and a populated Profile on an iPhone 17 simulator. External evidence below comes from public Mobbin screen descriptions. MCP flow searches and observation of real shoots are still pending. A screen documents a pattern, not its success rate.

## What gets in the way today

| Moment | Evidence | Likely cost |
| --- | --- | --- |
| Open Camera | The same white circle means “Scan this scene” and “Take photo” depending on the recipe in [Camera.swift](../Poser/Camera.swift). | Someone handed the phone could scan when they expect to capture. |
| Find a pose again | In [HomeView.swift](../Poser/HomeView.swift), hearts update ReferenceLikeStore. Saved reads InspirationStore, also used by Profile’s Poses. | The person who liked a catalog photo can open two collections and still miss it. |
| Line up | In the simulator, “Step back” appears over the subject’s legs. The reference, plan, grid, guide visibility, shutter and three tabs share the frame. | Two people can interpret the same instruction as theirs. The control layers also compete with the outline. |
| Shoot twice | Single shots require an explicit save. A plan waits for analysis and saves the accepted take on Continue. | The photographer has to know which flow they entered to predict what survives. |
| Find the result | [ProfileView.swift](../Poser/ProfileView.swift) puts identity, stats, editing and sharing above the photos. Scores repeat on thumbnails. | People looking for the best expression have to look past a measure of limb alignment. |

## Patterns worth borrowing

| Public iOS reference | What Mobbin describes | Poser decision to test |
| --- | --- | --- |
| [Halide Mark III](https://mobbin.com/explore/screens/2a02a8c4-4251-4f7f-9942-89f56efdba95) and [Turo](https://mobbin.com/explore/screens/6faa32f8-1bb9-4ae2-a811-a29589497c78) | Halide has a circular bottom capture control. Turo separates the shutter from Done. | Reserve the circle for photos. Give finishing a shoot its own action. |
| [Etsy wall scan](https://mobbin.com/explore/screens/5318d711-fd9d-460f-b00a-7b99f9fe5433) and [Apple Store AR](https://mobbin.com/explore/screens/26a54f6b-8a78-4cc5-8eef-550efefa97dc) | Both prompt movement in the camera. Apple names the device to move. | Keep one live cue in a stable location. Explicitly distinguish moving the phone from directing the subject. |
| [Pinterest Home](https://mobbin.com/explore/screens/2a38b8d6-5263-40a0-87c8-2183a31ccd13) and [Save](https://mobbin.com/explore/screens/181bb372-a7b0-45ef-8f17-521399c3eff8) | Two-column discovery and a grid with a save affordance. | Compare silhouettes at a glance. Keep save separate from starting a shoot. Test against the current large feed because small crops can hide hand placement. |
| [Google photo library](https://mobbin.com/explore/screens/d314c62d-0d4f-4fc7-b868-80d4145d7525) and [Airbnb selection](https://mobbin.com/explore/screens/24cad372-e87f-4b6d-b395-b331f9b50f42) | A searchable grid with selection controls, and a selection grid with a distinct commit button. | A tap normally opens one pose. Only show selection counts and a commit button after someone chooses to make a plan. |

## Proposed experience

Keep three destinations in the floating glass bar. Open on **Camera**. **Poses** holds things to try. **Shots** holds things taken. An avatar in Shots opens profile, sharing, appearance and progress. Keep the warm neutrals and rounded titles in the libraries. Reserve glass for controls above imagery. Keep the live view dark.

### 1. Choose a starting point

- **On location**. Lead with a labeled “Scan surroundings” button and a smaller “Choose pose” action. Show a live preview. Omit the shutter until a pose is active. This preserves the current guided scope. If people repeatedly look for a plain camera, test unguided capture separately.
- **Planning ahead**. Poses opens a two-column grid with search, Saved and import within reach. Preserve the whole pose in each image. Tap the image to start coaching, tap the bookmark to save. Offer a labeled preview action from the context menu and VoiceOver. Restore query and scroll position on return.
- **Bringing a screenshot**. Show imported and bookmarked references together in Saved with an optional Imported filter. Carry existing likes forward. Keep batch review for up to ten imports. For one, offer “Use now” directly in review. Distinguish removing a bookmark from deleting an imported copy.
- **No camera access**. Keep Poses and Shots usable. Explain the permission when starting a shoot and provide Open Settings. Preserve the chosen pose on return.

### 2. Match a place without committing to a plan

Keep a strip of the scanned scene visible above a sheet of suggestions. Tap one to shoot immediately. “Select multiple” starts an ordered plan with numbered selections and “Start 3 poses”. Allow changing the scene or browsing all poses without rescanning.

Keep “Browse all” available even with results. In the [local evaluation](photo-advice.md), 71% of top-eight suggestions fit overall, but only 26% fit plain walls and 43% fit gardens. Those figures describe picks, not the odds that a specific scan succeeds. Avoid confidence percentages and forced best matches.

### 3. Hand over the phone

The selected reference stays visible through preparation, capture and comparison. During preparation, show it immediately with Cancel. On the camera, anchor it in a corner and let a tap expand it. Keep the same crop so people can check a hand or foot without losing orientation.

| Region | Contents |
| --- | --- |
| Top | Close, expandable reference, plan count when relevant, options for grid and guide |
| Frame | Adjustable outline and a single directional arrow. Keep the subject’s face and joints clear of labels. |
| Lower edge | One high-contrast line such as “Move the phone back” or “Ask them to turn sideways”. Use “Hold still” only when supported by the coach. |
| Bottom | Latest take, fixed shutter, Next for a plan or Done for a single pose |

Hide global tabs during guided capture. Close returns to the originating collection or scan. Drag and pinch belong to the outline. Provide reset and accessible adjustments. Never block capture on a perfect match. If tracking drops, remove stale arrows and show a recovery cue only when useful.

### 4. Keep shooting, then compare

Follow the roadmap’s automatic saving goal. **Proposed default** is local storage in Poser for each take. Export to Photos stays explicit. Explain this once at first capture. Scans are temporary inputs. Confirm a save only after the write succeeds. On failure, hold the photo and offer Retry or Save to Photos before leaving.

Keep the camera ready after each shutter press. Update the latest thumbnail and preserve outline placement. Analyze independently. Next changes pose, Done opens the shoot. Neither should require grading the last photo first.

Shots groups takes by shoot and pose. Open a take at full size with a filmstrip. Compare switches between it and the reference in the same frame, with a visible toggle for people who cannot hold a gesture. Surface one supported suggestion with “Try again”, keeping the other tips expandable. Hide percentages throughout review, grids, progress and accessibility labels. Keep milestones based on activity. A missing tip needs no empty panel.

## What to prototype first

Build the handoff from one pose through three takes and back to comparison. It tests the camera controls, actor-specific cues, saving and review together. Then test discovery and scan selection with the same destination. Leave profile styling until the storage model is clear.

Run paired tests on a real phone with a friend and a subject, then repeat the discovery and review tasks alone. Include bright sunlight, a plain wall, large text and Reduce Transparency. Keep controls at least 44 pt, support VoiceOver and Reduce Motion, and let cues wrap outside the subject area.

| Task | Observe |
| --- | --- |
| Hand over a phone on the launch screen and ask what the main action does. | Wrong predictions about saving a photo versus scanning. |
| Find a seated café pose, save it, leave, then use it. Compare grid and large feed in alternating order. | Time to guided camera, wrong poses opened, whether Saved is found unaided. |
| Ask a pair to match a shot without explaining the arrows. | Who moves first, reversals, time to first usable take and whether either person has to ask for help. |
| Capture three attempts, move to another pose, return and export only the favorite. | Lost takes, unintended exports, and whether the person can say where each photo lives. |

Use development references only during internal prototyping. Replace the bundled images before distribution.
