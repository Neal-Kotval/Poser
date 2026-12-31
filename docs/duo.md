# Two people in one pose

Built December 30, 2026. Coaching two live people and importing pairs still need a try on a real phone.

**Decided by Nathan:**

- Pink is a second color, for the pigeons and the camera figures.
- The switch is the words Solo and Duo, in place of the "Poses" title.
- A third person always holds the phone, like today. Leaning it on something is out of scope.

## The idea

One switch, **Solo** or **Duo**, says how many people are posing. Everything follows it: the wall, Saved, search, scan results and "Swap pose". It stays how it was left.

Blue is whoever stands on the left and pink is whoever stands on the right, as seen on the screen. It goes by place, never by gender or by person. If they trade places, the colors stay put. Pink is only for the right-hand pigeon and figure. Buttons, links and text stay blue, black and white.

## Flows

1. **Browse:** Poses, tap "Duo", tap a pose, hand the phone over, line up, shoot. One tap more than solo, and none once the switch is on Duo.
2. **Own photo:** plus, pick a photo of two people. Both start picked. Tap one to copy just them, tap the other to get both back. The switch moves to Duo when a pair is saved.
3. **Scan:** same scan. Results follow the switch, which also sits above them.
4. **Change of plan:** "Swap pose" has the switch too, for when one of them leaves or wants a photo alone. Takes from both stay in the same outing.
5. **Share it:** the phone reads who is really in the take. Both found goes under Duo, one person left goes under Solo, and a pair it can't read leads back to the takes. Both bodies are sent with the photo, so phones that can't read a touching pair can still copy it. Screens: `docs/share-blocked-screens.png`.
6. **After:** one take, one sticker with both people, side by side says "Our shot".

## Rules for the screens

- **Wall:** a pair wider than it is tall gets a full-width card. In a normal card it is too small and its heads don't reach the top.
- **Saved:** shows what matches the switch.
- **Places with no duo poses:** the two pigeons peck, with "Add a photo" and "See all duo poses".
- **Pigeons:** in duo they are the two people posing, so neither wears a camera. Same drawing for both, only the color and direction differ.
- **One sticker:** the pair is cut out together. One person alone is only offered when there is a clear gap between the two, at least 2% of the photo’s width. On 13 test photos the app separated both people in 12, but someone with an arm around the other came out with holes.
- **More than two people in a photo:** "Copying these two", the two biggest start picked. Tapping someone else swaps them in.
- **Figures:** both are drawn in one 3D space, so whoever is nearer covers the other, like in the photo. How big people look says about how far apart they are, and where they overlap the photo corrects that (`Body3D.sideBySide`). A few stray pixels can't outweigh a clear difference in size. Someone who already matches leaves, and the other one shows whole.
- **Hugs:** the body model often misses an arm around someone, but it finds the arm when told where the hand is. So a hand in the photo that is far from every wrist goes to the arm it most likely belongs to, and that person is read again with it (`BodyReader.together`). An arm Vision sees in the same place stays. A hand that can be seen on someone is in front of them, so the camera also looks closely around each wrist without a hand.
- **People who look like one:** nobody has two faces, so a face without a head in the readings means someone was missed. Vision's outline of the person with that face says who to read (`ImportInspection.posed`). [How well both work](../Tools/DuoEvaluation/README.md).
- **Keeping both in view:** the camera compares where people are with where their bodies just were. Only the part of a body inside the frame counts, because the model makes up cut-off legs and Vision doesn't. Before that, a second look at the same frame lost 40 of 56 people who touch, and now 12. Following a body when Vision misses someone was tried: it hardly helped and kept people who had left.
- **VoiceOver:** the switch reads "Solo poses" and "Duo poses". Tips are read out as written, since they already say left or right.

## What the camera needs from the coaching

| The screen shows | So the coaching has to say |
| --- | --- |
| Two figures, blue left and pink right | A body for each person in the photo, ordered left to right |
| Which figure is gone and which half of the ring is filled | Whether each side matches, on its own |
| A full ring and "Looks good. Take the shot" | Both match at the same moment. Hold a side through small wobbles, or it never happens |
| One tip | Who it is for: the phone, both, left or right |
| An empty figure when someone is missing | Which side has nobody |

- **Order of tips:** the phone first, then the space between them, then one side at a time. Finish one person before starting the other, so the friend isn't sent back and forth.
- **Who is who:** match people to figures by place and size, then keep following them. Someone walking past must not take a spot.
- **Phones without the big model** can place two people but can’t read a touching pair well. There the camera only gives framing and spacing tips, the figures stay up as a guide, and the ring never fills or says "Looks good".
- **Only one left or right per tip.** "Ask the one on the left to lift this arm" works. "Ask the one on the left to lift their right arm" doesn't. Use the arrow, or "toward each other".

| Tips only duo needs |
| --- |
| Line them up with the two figures |
| Get them both in the frame |
| Ask them to stand closer together |
| Ask them to leave more space between them |
| Ask the one on the right to step back |
| Ask them to look at each other |

## Open

1. **Speed.** Two bodies per look is more work for the phone. If tips get slow, check the side that isn't done more often.
2. **Details.** What they hold and where they look is only checked for one person.
3. **Focus** stays on the person on the left. Someone standing much closer or farther may be soft.
