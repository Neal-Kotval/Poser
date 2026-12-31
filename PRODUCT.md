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

- Native iOS 26+ SwiftUI app (`Poser.xcodeproj`), follows the system look, with a light and dark choice in Settings. The live camera is always dark.
- A plain tab bar with Poses (browse by place, search, and saved poses; opens first), Scan (opens the camera to find poses for a place), and Shots (photos by day). Profile and Settings open from the picture at the top of Shots. Boards sit on top of Saved: poses to shoot on a trip, which come first in the camera and turn into your own photos once shot.
- Local-first on-device storage (`InspirationStore`, `ShootStore`, `UserProfileStore`, `ReferenceLikeStore`); saved poses are local bookmarks, not a social network. Each account has its own set on the phone (`Belongings`), hidden while it is logged out.
- Simulator runs with a labeled sample preview and supports `-PoserDemoProfile` launch argument for demo data.

## Capabilities and Constraints

- Bundled catalog of 268 solo and 33 duo reference photos from Dupe Photos and 36 of our own (`ReferenceCatalog`) with setting and pose tags, local text search, and scene matching.
- Photo library import (up to 10 photos with review sheet, screenshots of other apps cropped to the photo in them), or the iPhone share menu (`PoserShare`), which also takes Pinterest links and loads the photo from their preview, into a local inspiration library (`InspirationStore`) with edit/bulk-delete support.
- Live camera with a 3D pose figure, one short instruction at a time, and arrows for the limb to fix ([how it works](docs/live-coaching.md)). Tips after the shot and an optional finishing tip (iOS 27 with Apple Intelligence) are built but not shown on any screen since the redesign.
- Must support Dynamic Type, Reduce Motion, Reduce Transparency fallbacks, and 44pt minimum touch targets. The redesign follows the system look, with a light and dark choice in Settings. The camera is always dark.
- Dupe photos are used with written permission and carry their creator and source in the catalog. Do not invent creator names or engagement numbers.

## Brand Commitments

- Name: **Poser**
- Visual language: Clean white interface, Instrument Sans, one family of blues, and stickers with a white edge as the only decoration: people cut out of photos, plus our own pigeon and place objects. Documented in `DESIGN.md`.
- UX ergonomics: Draw structural inspiration from Instagram and BeReal (e.g., full-bleed vertical feed, edge-to-edge photo grids) while staying true to Poser's personal photography tool identity.

## Evidence on Hand

- `DESIGN.md`: how the app looks. `Poser/Design.swift`: tokens and components.
- `Poser/PinterestLibrary/`: 337 bundled reference photos + `catalog.json`.
- `Poser/HomeView.swift`, `Poser/Camera.swift`, `Poser/ProfileView.swift`: full working SwiftUI implementation.
- Accounts are optional and use Firebase. Email, password and usernames work; Apple and Google aren't set up yet. No live social backend or real engagement metrics exist.

## Product Principles

1. **Photo first, chrome second.** Reference photos and the live viewfinder own the viewport; controls recede until needed.
2. **Social-app muscle memory, utility-grade speed.** Borrowing Instagram/BeReal layout rhythm reduces friction without turning the app into noisy social media.
3. **One tap from inspiration to camera.** Every saved or discovered pose should launch a guided shoot with minimal detours.
4. **Honest on-device feedback.** Be clear about what is measured and what is estimated, and say nothing when the app isn't sure.

## Direction

Live guidance is the main feature. It stays on device and shows one clear instruction at a time. The next steps are listed in `README.md`, and the photo advice is explained in `docs/photo-advice.md`. The UI is about to be redesigned, so treat current layouts as a starting point.
