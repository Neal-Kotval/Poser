# Product

<!-- impeccable:product-schema 1 -->

## Platform

ios

## Users

Everyday iPhone users and solo photo-takers who want better portraits and candid shots without hiring a photographer or guessing angles. They use Poser on location (outdoors, cafes, streets, travel spots) and while browsing inspiration before or during a shoot.

## Product Purpose

Poser is a camera-first personal photography assistant with social-app ergonomics. It helps users discover or import reference photos, match poses to their real surroundings, follow live camera guidance (pose overlay, framing, level, distance/tilt cues), and review/save their recreations with a Vision-based pose match score.

## Positioning

Combines on-device Apple Vision pose/scene matching and optional Gemini qualitative coaching with the familiar, low-friction browsing and capture ergonomics of social photo apps like Instagram and BeReal.

## Operating Context

- Native iOS 26+ SwiftUI app (`Poser.xcodeproj`), dark-only (`preferredColorScheme(.dark)`).
- Three top-level swipeable tabs in a floating bottom glass capsule: Home (inspiration feed), Camera (live viewfinder, scene scan, shoot plan & review — opens first), and Profile (completed shots, saved poses, progress).
- Local-first on-device storage (`InspirationStore`, `ShootStore`, `UserProfileStore`, `ReferenceLikeStore`); social elements on the Home feed (demo handles, mock like counts) are local ergonomics rather than a live social network.
- Simulator runs with a labeled sample preview and supports `-PoserDemoProfile` launch argument for demo data.

## Capabilities and Constraints

- Bundled catalog of 816 curated solo Instagram-style Pinterest reference photos (`ReferenceCatalog`) with setting and pose tags, plus optional Typesense keyword search and on-device scene matching.
- Photo library import (up to 10 photos with review sheet) into a local inspiration library (`InspirationStore`) with edit/bulk-delete support.
- Live camera viewfinder with pose skeleton overlay (drag/pinch/snap), thirds grid, motion level, pre-shot animated pictogram pose guide, and post-capture comparison with Vision pose score and optional Gemini photo tips.
- Must preserve existing dark `#090A0E` + native iOS 26 Liquid Glass design language, Dynamic Type, Reduce Motion, Reduce Transparency fallbacks, and 44pt minimum touch targets.
- Reference asset rights are unverified (development-only bundled Pinterest references); do not present mock handles or demo likes as real creator attribution or live social engagement.

## Brand Commitments

- Name: **Poser**
- Visual language: Existing dark, photo-focused canvas (`#090A0E`) paired with native Liquid Glass controls, continuous rounded corners, SF Rounded display/titles, SF Pro body, monochrome white-on-dark contrast, and floating bottom glass capsule navigation (documented in `DESIGN.md`).
- UX ergonomics: Draw structural inspiration from Instagram and BeReal (e.g., full-bleed vertical feed, edge-to-edge photo grids) while staying true to Poser's personal photography tool identity.

## Evidence on Hand

- `DESIGN.md` and `Poser/Design.swift`: established design tokens and Liquid Glass components.
- `Poser/PinterestLibrary/`: 816 bundled reference photos + `catalog.json`.
- `Poser/HomeView.swift`, `Poser/Camera.swift`, `Poser/ProfileView.swift`, `Poser/PoseTutorial.swift`: full working SwiftUI implementation.
- No live social backend, user accounts, or real engagement metrics exist.

## Product Principles

1. **Photo first, chrome second.** Reference photos and the live viewfinder own the viewport; controls recede until needed.
2. **Social-app muscle memory, utility-grade speed.** Borrowing Instagram/BeReal layout rhythm reduces friction without turning the app into noisy social media.
3. **One tap from inspiration to camera.** Every saved or discovered pose should launch a guided shoot with minimal detours.
4. **Honest on-device feedback.** Keep mock social metadata clearly non-attributive and Vision/Gemini guidance transparent about what is measured vs. estimated.

## Planned Direction: On-Device Graphic-Driven Live Guidance + Local Qwen VLM

Poser is phasing out pre-shot and post-shot text advice (and cloud Gemini API calls) in favor of a **100% on-device, graphic-driven live camera experience** with $0 marginal cost per user. Live guidance uses a **two-speed local architecture**:

1. **Fast loop (4 Hz, deterministic CV + Core Motion -> instant viewfinder graphics):**
   - Built on existing Apple Vision, Core Motion, and segmentation signals in `LiveCoach.swift`, `PoseMatcher.swift`, and `Camera.swift`.
   - **Reactive silhouette guide:** Muted/dashed outline when misaligned, shifting to crisp white/green on lock. Highlight only the single most misaligned limb/segment with a soft amber pulse and a small directional arc instead of text strings and percentage badges.
   - **Camera alignment reticles:** Minimal center split-line level for roll, visual horizon checks (`VNDetectHorizonRequest`), and a thin vertical edge gauge with a target tick for camera height and pitch.
   - **Lock-in feedback:** Haptic tap (`UIImpactFeedbackGenerator`) and subtle shutter ring pulse when framing, level, and pose align (with optional short-hold auto-capture for solo/tripod shots).
   - **Local lighting & distraction cues:** Subtle backlit/exposure icon when subject face luminance is far darker than the background (via `vImage` on the existing segmentation mask and face box), plus Vision attention saliency (`VNGenerateAttentionBasedSaliencyImageRequest`) outside the person mask to flag bright background distractions.
   - **Visual guardrails:** Keep the tappable reference thumbnail for quick pose/expression peeks, and use a curved rotation arrow (or minimal 2-word whisper) for 3D body yaw when a 2D outline alone is ambiguous.

2. **Slow loop (event-driven every ~2 to 4s on settled frames, fine-tuned local Qwen VLM via `mlx-swift`):**
   - Handles semantic framing and composition beyond deterministic CV (background distractions like parked cars/signs, architectural framing like arches/doorways, window light pockets, and scene-aware composition shifts).
   - **Target models (4-bit MLX, in-app on-demand download):**
     - `Qwen3.5-0.8B` (~500 to 650 MB disk, ~1.2 to 1.8 GB peak RAM, ~0.5 to 1.2s/check): safest tier to coexist live with `AVCaptureSession` + Vision.
     - `Qwen3.5-2B` / `Qwen3-VL-2B` (~1.3 to 1.6 GB disk, ~2.5 to 3.5 GB peak RAM, ~1.2 to 2.5s/check): higher visual quality, likely gated to 8 GB+/Pro iPhones with tighter Vision throttling during inference.
   - **Structured graphic output, not chat text:** QLoRA fine-tuned (feasible locally on a 12 GB desktop GPU such as an RTX 5070) on `(336 to 448px frame + compact CV JSON) -> ~15 to 25 output tokens` returning structured framing actions (`shift`, distraction/target bounding boxes, and a <=6-word whisper) that render directly onto the graphic viewfinder.
   - **Live runtime constraints:** Trigger only when Core Motion gyro settles (~0.3 to 0.5s steady) or on scene change (capped at ~2 to 4s intervals), pause at `.hold`, cap `MLX.GPU` cache limits, skip overlapping Vision ticks during VLM prefill to keep `CameraPreview` at 60 FPS, and back off to pure Vision HUD when `ProcessInfo.thermalState` reaches `.serious`.
   - **Optional baseline note:** On iOS 27+ Apple Intelligence devices, Apple's built-in multimodal `FoundationModels` (`Attachment(pixelBuffer)` + `@Generable`) is a zero-download fallback for coarse scene cues, though limited by a 4,096-token context window and lack of pixel-accurate bounding boxes.

- **Validation & migration path:**
  1. **Hardware spike first (before dataset/training):** Load stock 4-bit `Qwen3.5-0.8B` and `Qwen3.5-2B` via `mlx-swift` in a test branch alongside active `CameraScreen` + `LiveFrameAnalyzer` on a physical iPhone to benchmark peak RAM (jetsam headroom), latency, 60 FPS preview stability, and 3-minute thermals in Xcode Instruments.
  2. **Upgrade the fast graphic HUD:** Refactor `PoseMatcher.swift` and `LiveCoach.swift` to emit continuous alignment deltas and mismatched limb vectors directly to `AdjustableCameraGuide` in `Camera.swift`.
  3. **Train & integrate the slow VLM loop:** Fine-tune the validated Qwen tier on distilled + hand-curated `(448px frame + CV state) -> structured framing JSON` data, ship via on-demand download, and remove `GeminiImageCoach.swift` / Firebase AI Logic once pre/post-shot text advice is phased out.
