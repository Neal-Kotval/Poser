# Photos we need

What to shoot or pick for Poser's starting library, so the Pinterest photos can come out. Written December 30, 2026. The targets are a proposal, not a decision.

## The short version

Find photos that look like a friend took them on a good day. One person, doing something, in a place you can name. Someone should see it and think "I could do that right now".

We have 69 photos of our own. The goal is 240, so **171 more**. Cafés, walking, sitting and women are the biggest gaps.

## Every photo needs

- **One clear person.** Strangers can be small and far behind, never touching or overlapping.
- **A pose you can copy.** You can tell what the arms, head and legs are doing. A half-body photo is fine if the pose is all in the top half.
- **A place you can tell at a glance.** A café table, steps, a railing, a field.
- **Something for the hands.** A cup, a pocket, hair, a bag, a book, a railing.
- **Light on the person.** Sunset is great, but we still need to see their clothes and arms, not a black shape.
- **Upright and big enough.** Portrait, at least 1,400 pixels tall, with the person at least a third of the photo's height.
- **Permission.** See [Permission](#permission).

## What makes it feel right

| Yes | No |
| --- | --- |
| Looking away, down, or mid-laugh | Stiff smile straight at the camera, every time |
| Caught in the middle of something | Hands hanging with nothing to do |
| Clothes people wear now: baggy jeans, knits, caps, sunglasses | Suits, costumes, matching outfits |
| Window light, golden hour, shade, street lights | Blown-out flash, dark faces |
| Real places with a little mess | Studio backdrops, stock-photo offices |
| Phone or film look, light editing | Heavy filters, text, borders, watermarks, AI images |

Looking at the camera is fine sometimes. It just shouldn't be most of them.

## How many

### By place

| Place in the app | Have | Goal | Still need |
| --- | ---: | ---: | ---: |
| Café | 3 | 50 | **47** |
| Street (also walls, windows, stairs, mirrors) | 26 | 90 | **64** |
| Water (beach, lake, pier, bridge) | 15 | 50 | **35** |
| Nature (park, garden, open views) | 25 | 50 | **25** |
| **Total** | **69** | **240** | **171** |

### By pose

These are the same 171 photos, counted another way.

| Pose | Have | Goal | Still need |
| --- | ---: | ---: | ---: |
| Sitting | 9 | 50 | **41** |
| Walking | 4 | 40 | **36** |
| Leaning | 9 | 40 | **31** |
| Turning or looking back | 5 | 35 | **30** |
| Doing something (drinking, reading, taking a photo) | 7 | 30 | **23** |
| Standing | 33 | 38 | **5** |
| Crouching | 0 | 5 | **5** |
| Lying down | 2 | 2 | 0 |

### Across the whole set

- **People:** about half women. Only 2 of our 69 show a woman. Mix skin tones, body types and styles too.
- **Drinks:** at least 15 with a cup in hand. "With a drink" is its own category in the app, and we have none.
- **Mirrors:** about 10, all with the phone in the shot.
- **Distance:** mix waist-up, full body, and small person in a big view.
- **Variety:** at most 3 photos of the same person in the same outfit and place, each with a clearly different pose.

## Shot list

### Café: 47

- Both hands around a cup, looking out the window
- Mid-sip, eyes down or behind sunglasses
- Chin or cheek resting on one hand
- Leaning back in the chair, one arm over it
- Reading, writing or on a laptop, not noticing the camera
- Outdoor table, legs crossed, seen from the side
- Standing outside with an iced drink

### Street: 64

- Walking across a crosswalk, mid-step
- Walking away, looking back over a shoulder
- Leaning on a wall, one foot up or hands in pockets
- Sitting on steps, elbows on knees
- Walking down stairs, seen from below
- Crouching on a curb
- Fixing hair, sunglasses or a cap
- Mirror selfie, phone over part of the face
- By a window with the light on one side
- At night under street or shop lights, with the face still visible

### Water: 35

- Leaning on a railing, looking out
- Sitting on a dock or wall, legs hanging
- Walking along the edge, seen from behind
- Turning back with hair or clothes moving
- One hand in hair, facing the sunset
- Holding a camera up to the eye

### Nature: 25

We already have plenty of people standing in front of a view, so skip those.

- Sitting against a tree, one knee up
- On a bench, one arm along the back
- Walking through tall grass, hand brushing it
- Sitting in a field, reading or looking away
- Leaning on a tree or fence
- Balancing on a log or low wall

## Leave out

- Groups, or anyone partly hidden behind someone else
- Food, outfits on a bed, hands only, or any photo without a person's pose
- Head or both shoulders cut off
- Kids, or anyone who might be under 18
- Swimwear or underwear as the point of the photo
- Smoking or vaping
- Big logos, artwork or cartoon characters as the main thing
- A near copy of one we already have

**Pairs:** duo poses are planned but not built. Keep good ones in a separate folder. They don't count toward the 171.

## Where to get them

1. **Our own shoots.** The safest source, and the only one ready to use now. Bring 2 or 3 people with different styles and 2 outfits each. Do a café, a street and some stairs in one afternoon. Take 10 or more of each pose and keep the best one.
2. **Dupe Photos.** Closest look we found online. **Don't add any until they say yes in writing.** Pick by hand, since their terms ban automated tools. Start with "fashion", then "city girl" and "euro summer". Most results are food and places, so expect to skip a lot.

Pinterest is fine for ideas. Don't save photos from it, and don't copy one exactly, with the same place, outfit and framing.

## Permission

The GitHub repository is public, so adding a photo publishes it.

- **Photos we take:** everyone in it is 18 or older and agrees in writing, before it's added, to be in the app and in a public repository. The person who took it agrees too.
- **Photos from a site:** save the link, creator, download date and a copy of the license. Keep the files out of the public repository unless the site allows that.
- **Signed forms:** keep them in a private folder, never in the repository.
- **If someone changes their mind,** take the photo out of the app. Copies already public can't be fully pulled back, so tell people that up front.

## Before you add one

If any answer is no, skip it.

1. Would I post this?
2. Could a friend copy this pose in ten seconds, without special gear?
3. Can I tell where it is and what every visible arm is doing?
4. Does it fill a gap in the tables above?
5. Do we have written permission?

Keep a row for each pick in a private sheet:

| File | Place | Pose | Who took it | Who is in it | Permission |
| --- | --- | --- | --- | --- | --- |
| IMG_1234 | cafe | sitting | Name | Name | Signed, date |

Then add them with `Tools/ReferenceLibrary/add_photos.swift`. Setup is at the top of that file, and it skips anyone it can't cut out or read. If it skips someone small in the frame, crop closer and try again.
