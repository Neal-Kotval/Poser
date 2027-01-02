# Team test

The four of us try sharing on our own phones before anyone else does. Written January 1, 2027. Delete it once the test is done.

## 1. Set up

1. **Build from Nathan's Mac.** It has the current photos and the large pose model. Pull the latest `main` first.
2. **Install on each phone.** Plug it in, choose it in Xcode and press Run, keeping the normal **Debug** build. If asked, turn on Developer Mode on the phone (Settings > Privacy & Security) and trust the developer (Settings > General > VPN & Device Management).
3. **Sign up** in the app on each phone and pick a username.
4. **Create a shared Gmail** for the contact address. Everyone using the app can see it.
5. **Send Aarush the usernames and that email.** Then, in Firestore, each of us gets a document in `reviewers` named after our account ID, and `config/sharing` gets `on: true` and the email as `contact`.

With a free Apple developer account, the app stops opening after about 7 days. Install it again.

## 2. Public sharing

A, B and C are three different phones.

| Do this | You should see |
| --- | --- |
| **A:** open a shot, then Share > Add to Poses | "Waiting for a check" |
| **B:** log in at [the review page](https://poser-d7d98.web.app/review) with the app login and approve it | It leaves the waiting list |
| **C:** close and reopen Poser | The photo is in Poses |
| **C:** hold the photo and tap "More from @A" | Only A's approved photos that show A's username |
| **A:** share another, and **B** rejects it | A sees the reason |
| **C:** report A's photo with "I'm in this photo" | It disappears for everyone |

## 3. Friends

| Do this | You should see |
| --- | --- |
| **A:** Settings > Friends, then add B | B gets a request |
| **A:** before B accepts, try to send B a photo | B isn't in the list |
| **B:** accept, then **A:** Share > Send to a friend | Only B gets it |
| **B:** report the photo | It's gone for both, and a copy is on the review page |
| **A:** send another, then **B** blocks A | The photo is gone for both, and A can't add B again |

## 4. The content filter

- **Should be blocked:** a clear photo of a toy or kitchen knife. It misses some weapons, so note the result either way.
- **Should go through:** normal poses, someone holding a camera, and a museum statue.
- **Time it:** count the seconds after tapping Send. It has never run on a real iPhone.

## Ground rules

- Use only photos of adults who agreed to it. **Don't test with real nudes.**
- For anything odd, write down the phone, what you tapped and what happened, with a screenshot.
