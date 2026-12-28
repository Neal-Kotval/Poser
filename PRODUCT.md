# Product

<!-- impeccable:product-schema 1 -->

## Platform

ios

## Users

Two people with one iPhone: someone who wants a photo like one they saw, and the friend holding the phone. Shooting alone is not part of launch. They use Poser on location (outdoors, cafes, streets, travel spots) and while browsing inspiration before or during a shoot.

## Product Purpose

Poser is a camera-first personal photography assistant with social-app ergonomics. It helps users discover or import reference photos, match poses to their real surroundings, follow live camera guidance (a 3D pose figure and one short instruction at a time), and review and save their recreations with a pose match score and a few tips.

## Positioning

Combines on-device live coaching, pose matching, and scene matching with the familiar, low-friction browsing and capture ergonomics of social photo apps like Instagram and BeReal.

## Operating Context

- Native iOS 26+ SwiftUI app (`Poser.xcodeproj`), dark by default with a light option in Profile. The live camera is always dark.
- Three top-level swipeable tabs in a floating bottom glass capsule: Home (inspiration feed), Camera (live viewfinder, scene scan, shoot plan & review; opens first), and Profile (completed shots, saved poses, progress).
- Local-first on-device storage (`InspirationStore`, `ShootStore`, `UserProfileStore`, `ReferenceLikeStore`); likes on the Home feed are local bookmarks, not a social network.
- Simulator runs with a labeled sample preview and supports `-PoserDemoProfile` launch argument for demo data.

## Capabilities and Constraints

- Bundled catalog of 816 curated solo Instagram-style Pinterest reference photos (`ReferenceCatalog`) with setting and pose tags, local text search, and scene matching.
- Photo library import (up to 10 photos with review sheet) into a local inspiration library (`InspirationStore`) with edit/bulk-delete support.
- Live camera with a 3D pose figure, one short instruction at a time, and arrows for the limb to fix ([how it works](docs/live-coaching.md)). Tips after the shot and an optional finishing tip (iOS 27 with Apple Intelligence) are built but not shown on any screen since the redesign.
- Must support Dynamic Type, Reduce Motion, Reduce Transparency fallbacks, and 44pt minimum touch targets. The redesign follows the system look, with a light and dark choice in Settings. The camera is always dark.
- Reference asset rights are unverified (development-only bundled Pinterest references). Do not invent creator names or engagement numbers.

## Brand Commitments

- Name: **Poser**
- Visual language: Clean white interface, Instrument Sans, one family of blues, and stickers with a white edge as the only decoration: people cut out of photos, plus our own pigeon and place objects. This is the redesign target, documented in `DESIGN.md`. The current code still uses the older neutral and Liquid Glass look.
- UX ergonomics: Draw structural inspiration from Instagram and BeReal (e.g., full-bleed vertical feed, edge-to-edge photo grids) while staying true to Poser's personal photography tool identity.

## Evidence on Hand

- `DESIGN.md`: redesign target. `Poser/Design.swift`: tokens and components the current code uses.
- `Poser/PinterestLibrary/`: 816 bundled reference photos + `catalog.json`.
- `Poser/HomeView.swift`, `Poser/Camera.swift`, `Poser/ProfileView.swift`: full working SwiftUI implementation.
- Account screens exist (Apple, Google, email, usernames) but aren't connected to Firebase yet. Accounts are optional. No live social backend or real engagement metrics exist.

## Product Principles

1. **Photo first, chrome second.** Reference photos and the live viewfinder own the viewport; controls recede until needed.
2. **Social-app muscle memory, utility-grade speed.** Borrowing Instagram/BeReal layout rhythm reduces friction without turning the app into noisy social media.
3. **One tap from inspiration to camera.** Every saved or discovered pose should launch a guided shoot with minimal detours.
4. **Honest on-device feedback.** Be clear about what is measured and what is estimated, and say nothing when the app isn't sure.

## Direction

Live guidance is the main feature. It stays on device and shows one clear instruction at a time. The next steps are listed in `README.md`, and the photo advice is explained in `docs/photo-advice.md`. The UI is about to be redesigned, so treat current layouts as a starting point.
