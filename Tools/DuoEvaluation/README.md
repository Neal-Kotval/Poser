# Duo evaluation

How well the app reads two people who touch, on 35 photos that weren't used to build it.

```sh
Tools/DuoEvaluation/run.sh
```

It takes about two minutes, mostly building. Every photo goes through the app's own import and camera reading. For every hand that can be seen, it checks that the arm is drawn, that the wrist is within 20 cm, and that a hand on the other person is drawn in front of them. Drawings go to `~/Documents/poser-duo-test/drawings`, with the marked arms on the left and the figures on the right. A red bar means an arm is wrong.

**Photos.** They come from [COCO](https://cocodataset.org) 2017 and are downloaded on the first run. Many don't allow commercial use, so never commit them or put them in the app. `photos.json` only has their numbers and where the arms are (COCO annotations, CC BY 4.0). They were picked before looking at any figure: two people of about the same size, posing and touching.

**Marks.** COCO often calls a hand on someone's shoulder hidden, which hid most of the mistakes. Claude marked 36 more hands by eye, with a 3 instead of a 2.

**Limits.** 34 of the 35 come from COCO's training photos, which the big model may have learned from, so real photos can do worse. Look at the drawings too: legs and arms nobody can see aren't checked.

## Results, December 30, 2026

| | At first | Choosing between two readings | Told where the hands are | And a closer look for hands |
|---|---|---|---|---|
| Read as two people | 27 of 35 | 27 of 35 | 32 of 35 | 32 of 35 |
| Every visible arm right | 8 of 35 | 11 of 35 | 20 of 35 | 22 of 35 |
| Arms on the other person wrong | 23 of 41 | 16 of 41 | 13 of 54 | 10 of 54 |
| Other arms wrong | 3 of 46 | 3 of 46 | 2 of 53 | 2 of 53 |

- **Why hints:** given the marked wrists, the body model put all 41 hands on the other person within 10 cm, from 24 without. The rest of the body moved about 1 cm. It believes a wrong hint just as much, so what matters is whose hand it is.
- **Whose hand it is** was worked out on 240 other COCO photos, not these. Only about 17 hands there were far from every wrist, so the rule is kept simple. Some of the fixes did come from looking at mistakes in these 35, so new photos can do a bit worse.
- **Nobody invented:** none of the 277 library photos of one person reads as two, and all 33 duos still read as pairs.
- **Hands drawn behind the other person** were hands the camera didn't know about: Vision finds different ones when the same photo is edited a little. Looking closely around each wrist without a hand fixed 3 of 6. Giving each arm its own depth was tried and removed. It moved an arm in 2 of 68 photos, by up to 4 cm, and fixed none.
- **Still wrong:** 3 are missing, 4 are over 20 cm off and 2 are behind, so 9 of 54 since the change below.

## Who is in front

`depth.json` has 112 spots in 44 photos where two people overlap, marked by eye by Claude with who is in front: 25 in the library, 87 in these photos. The run prints how many the figures get right.

| | Cutouts decide | Size counts, cutouts correct it |
|---|---|---|
| Library | 22 of 25 | 23 of 25 |
| These photos | 72 of 87 | 77 of 87 |

- **Why:** cutouts are worst where people touch. A black sleeve on a black coat ended up in both, and a few stray pixels then put the arm behind her.
- **How sure:** the two weights were picked on these photos. Picked on half and scored on the other half, it gained about 2 of 58 spots, and did better in 69% of splits and worse in 20%. Expect a small gain on new photos.
- **Didn't help:** counting arms that are in both cutouts (fixed one photo, broke two), not letting bodies pass through each other, and Apple's Depth Anything V2 Small (50 MB, no better than size).
- **Room left:** one depth per person could get nearly all of them right, so better evidence is what's missing.
