# Content filter

When someone taps Send on "Add to Poses", the phone checks the photo first (`Poser/ContentFilter.swift`). If it shows nudity, hate or violence, nothing is sent. If it can't be checked, it isn't sent either. Imported photos, shots and profile pictures aren't checked, because they never leave the phone.

It stops clear cases only. The check in `Tools/Review` and a person still look at everything that gets through, and someone with a changed app could skip this one.

## For the blocked page

`SharingStore.send` throws `SharingError.blocked(kind)`, where `kind` is `.nudity`, `.hate` or `.violence`. `SendPose.send()` in `Poser/SharingView.swift` is the only caller. Until the page exists, it shows the text from `SharingError.message`.

## How it decides

One Core ML file (90 MB) gives five numbers from 0 to 1. The cutoffs are in `ContentFilter.Scores.blocked`.

- **Nudity:** Marqo's model says at least 0.9, and CLIP agrees and thinks it is a person more than art. Nude paintings and statues are allowed.
- **Hate:** swastikas, Nazi flags and uniforms, Klan robes. At least 0.7.
- **Violence:** weapons, blood, fights. At least 0.85, because at 0.7 it blocked a photo of someone aiming a camera.

Apple's own check (`SensitiveContentAnalysis`) wasn't used, because it only runs for people who turned it on in Settings and doesn't look for hate.

## Measured

On December 30, 2026, with the file that ships, on a Mac. The descriptions and cutoffs were picked using these same photos, so expect somewhat worse on new ones.

| Photos | Blocked |
| --- | --- |
| 310 library photos | 0 |
| 160 everyday photos (Flickr8k) | 1, zombie makeup |
| 58 nude paintings, mostly copies of a few | 1 |
| 23 hate symbols (Wikimedia Commons) | 19 |
| 120 weapons (Subh775/WeaponDetection) | 72 |
| 40 frames of fights, from a few videos (RLVS) | 23 |

**Not measured: real nude photos.** Hateful text, gestures and less known symbols aren't covered.

Not tried on a real iPhone yet, so its speed there is unknown.

To change what it looks for, edit the descriptions in `Tools/ContentFilter/content_filter.py`, make the file again and measure again with its `score` command.
