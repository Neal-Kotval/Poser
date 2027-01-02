"""Checks who can share, see, hide and report poses. Needs a local Firestore:

firebase emulators:exec --only firestore --project demo-poser "python3 -m unittest Tests/test_firestore_rules.py"
"""
import base64
import json
import os
import unittest
import urllib.error
import urllib.request

HOST = os.environ.get("FIRESTORE_EMULATOR_HOST")
ROOT = "projects/demo-poser/databases/(default)/documents"
POSE = "AAAAAAAA-0000-4000-8000-00000000000A"
OTHER = "BBBBBBBB-0000-4000-8000-00000000000B"
NAMED, UNNAMED = "n" * 36, "u" * 36
OWNER = "owner"


def token(uid):
    if uid is None:
        return None
    if uid == OWNER:
        return OWNER
    part = lambda value: base64.urlsafe_b64encode(json.dumps(value).encode()).decode().rstrip("=")
    claims = {"sub": uid, "user_id": uid, "aud": "demo-poser", "iss": "https://securetoken.google.com/demo-poser"}
    return f"{part({'alg': 'none', 'typ': 'JWT'})}.{part(claims)}."


def call(path, body=None, uid=None, method=None):
    headers = {"Content-Type": "application/json"}
    if uid:
        headers["Authorization"] = f"Bearer {token(uid)}"
    request = urllib.request.Request(f"http://{HOST}/v1/{path}", json.dumps(body).encode() if body is not None else None, headers, method=method)
    try:
        with urllib.request.urlopen(request) as reply:
            return True, json.loads(reply.read() or "{}")
    except urllib.error.HTTPError as error:
        reply = error.read().decode()
        if error.code not in (403, 404) and "PERMISSION_DENIED" not in reply:
            raise AssertionError(reply)
        return False, reply


def value(item):
    if item is None:
        return {"nullValue": None}
    if isinstance(item, bool):
        return {"booleanValue": item}
    if isinstance(item, int):
        return {"integerValue": str(item)}
    if isinstance(item, list):
        return {"arrayValue": {"values": [value(one) for one in item]}}
    if isinstance(item, dict):
        return {"mapValue": {"fields": {key: value(one) for key, one in item.items()}}}
    if isinstance(item, bytes):
        return {"bytesValue": base64.b64encode(item).decode()}
    return {"stringValue": item}


def put(path, fields, now=None, only=None):
    write = {"update": {"name": f"{ROOT}/{path}", "fields": {key: value(item) for key, item in fields.items()}}}
    if only:
        write["updateMask"] = {"fieldPaths": only}
        write["currentDocument"] = {"exists": True}
    if now:
        write["updateTransforms"] = [{"fieldPath": now, "setToServerValue": "REQUEST_TIME"}]
    return write


def drop(path):
    return {"delete": f"{ROOT}/{path}"}


def commit(uid, *writes):
    return call(f"{ROOT}:commit", {"writes": list(writes)}, uid)[0]


def read(uid, path):
    return call(f"{ROOT}/{path}", uid=uid)[0]


def submission(uid="sam", username="sam", author=NAMED, **changes):
    fields = {"uid": uid, "author": author, "username": username, "place": "cafe", "status": "waiting", "fingerprint": "f" * 64}
    return {**fields, **changes}


def send(uid="sam", pose=POSE, photo=b"jpeg", pair=None, **changes):
    return commit(uid, put(f"submissions/{pose}", submission(**changes), now="createdAt"), put(f"photos/{pose}", {"jpeg": photo, **({"pair": pair} if pair is not None else {})}))


def report(reason="inPhoto", number="ABCD2345", **more):
    return put(f"reports/{number}", {"reason": reason, "pose": POSE, "author": NAMED, "status": "open", **more}, now="createdAt")


CONTACT = {"name": "Alex", "email": "alex@example.com", "intimate": False, "forSomeoneElse": False}


@unittest.skipUnless(HOST, "needs the Firestore emulator")
class SharingRules(unittest.TestCase):
    def setUp(self):
        urllib.request.urlopen(urllib.request.Request(f"http://{HOST}/emulator/v1/{ROOT}", method="DELETE"))
        self.assertTrue(commit(OWNER, put("config/sharing", {"on": True, "contact": "help@example.com"}), put("reviewers/rev", {"on": True}), put("robots/bot", {"on": True}),
                               put("users/sam", {"username": "sam"}), put("usernames/sam", {"uid": "sam"}), put("users/kim", {"username": "kim"})))
        for uid in ("sam", "kim"):
            self.assertTrue(commit(uid, put(f"sharers/{uid}", {"named": NAMED, "unnamed": UNNAMED, "version": 1}, now="agreed")))

    def approve(self):
        self.assertTrue(send())
        self.assertTrue(commit("rev", put(f"poses/{POSE}", {"author": NAMED, "username": "sam", "place": "cafe", "hidden": False}, now="createdAt"),
                               put(f"submissions/{POSE}", {"status": "live"}, only=["status"])))

    def hide(self, number="ABCD2345", reason="inPhoto", with_report=True):
        writes = [put(f"poses/{POSE}", {"hidden": True, "report": number}, only=["hidden", "report"]),
                  put(f"submissions/{POSE}", {"status": "hidden"}, only=["status"])]
        return commit(None, *([report(reason, number, **CONTACT)] if with_report else []), *writes)

    def test_nothing_is_public_until_a_reviewer_adds_it(self):
        self.assertTrue(send())
        self.assertTrue(read("sam", f"photos/{POSE}"))
        for uid in (None, "kim"):
            for path in (f"photos/{POSE}", f"submissions/{POSE}", f"poses/{POSE}"):
                self.assertFalse(read(uid, path), path)
        pose = put(f"poses/{POSE}", {"author": NAMED, "username": "sam", "place": "cafe", "hidden": False}, now="createdAt")
        self.assertFalse(commit("sam", pose))
        self.assertFalse(commit("sam", put(f"submissions/{POSE}", {"status": "live"}, only=["status"])))
        self.assertTrue(commit("rev", pose))
        self.assertTrue(read(None, f"photos/{POSE}"))
        self.assertTrue(read(None, f"poses/{POSE}"))
        self.assertFalse(read(None, f"submissions/{POSE}"), "says whose it is")

    def test_only_an_honest_submission_is_taken(self):
        self.assertFalse(send(uid=None))
        self.assertFalse(send(uid="kim"), "someone else's id")
        self.assertFalse(send(username="kim"))
        self.assertFalse(send(username=None), "a hidden name under the named group would give them away")
        self.assertFalse(send(author=UNNAMED))
        self.assertFalse(send(status="live"))
        self.assertFalse(send(place="moon"))
        self.assertFalse(send(photo=b"x" * 900001))
        self.assertFalse(commit("sam", put(f"submissions/{POSE}", submission(), now="createdAt")), "no photo")
        self.assertFalse(commit("sam", put(f"photos/{POSE}", {"jpeg": b"jpeg"})), "no submission")
        self.assertTrue(send(username=None, author=UNNAMED))
        self.assertFalse(commit("sam", put(f"photos/{POSE}", {"jpeg": b"swapped"})), "the photo can't change after it is checked")

    def test_a_duo_pose_comes_with_both_bodies(self):
        self.assertFalse(send(duo="tall"), "no bodies")
        self.assertFalse(send(pair=b"[]"), "bodies on a solo pose")
        self.assertFalse(send(duo="square", pair=b"[]"))
        self.assertFalse(send(duo=None, pair=b"[]"))
        self.assertFalse(send(duo="wide", pair=b"x" * 4001))
        self.assertFalse(send(duo="wide", pair="[]"))
        self.assertTrue(send(duo="wide", pair=b"[]"))

    def test_the_rules_have_to_be_agreed_to_first(self):
        self.assertTrue(commit("sam", drop("sharers/sam")))
        self.assertFalse(send())
        self.assertFalse(commit("kim", put("sharers/kim", {"named": UNNAMED, "unnamed": NAMED, "version": 1}, now="agreed")))
        self.assertFalse(commit("kim", put("sharers/sam", {"named": NAMED, "unnamed": UNNAMED, "version": 1}, now="agreed")))

    def test_the_switch_and_a_ban_stop_sharing(self):
        self.approve()
        self.assertFalse(commit("sam", put("bans/sam", {"on": True})))
        self.assertTrue(commit("rev", put("bans/sam", {"on": True})))
        self.assertFalse(send(pose=OTHER))
        self.assertFalse(commit("sam", drop("bans/sam")))
        self.assertTrue(commit(OWNER, drop("bans/sam"), put("config/sharing", {"on": False})))
        self.assertFalse(send(pose=OTHER))
        self.assertFalse(read(None, f"poses/{POSE}"))
        self.assertFalse(read(None, f"photos/{POSE}"))
        self.assertFalse(commit("rev", put("config/sharing", {"on": True})))

    def test_someone_in_the_photo_hides_it_for_everyone(self):
        self.approve()
        self.assertFalse(self.hide(with_report=False))
        self.assertFalse(self.hide(reason="other"))
        self.assertTrue(self.hide())
        self.assertFalse(read(None, f"poses/{POSE}"))
        self.assertFalse(read(None, f"photos/{POSE}"))
        self.assertTrue(read("sam", f"photos/{POSE}"))
        for uid in (None, "sam"):
            self.assertFalse(commit(uid, put(f"poses/{POSE}", {"hidden": False}, only=["hidden"])))
        self.assertTrue(commit("rev", put(f"poses/{POSE}", {"hidden": False}, only=["hidden"]), put(f"submissions/{POSE}", {"status": "live"}, only=["status"])))
        self.assertFalse(self.hide(with_report=False), "an old report can't be used again")
        self.assertTrue(self.hide(number="ZZZZ2345"))

    def test_reports_come_from_anyone_and_stay_private(self):
        self.assertTrue(commit(None, report("other")))
        self.assertFalse(commit(None, report("hate")), "a report can't be written over")
        self.assertFalse(commit(None, report("inPhoto", "EEEE2345")), "no way to answer")
        self.assertTrue(commit(None, report("inPhoto", "FFFF2345", **CONTACT)))
        self.assertFalse(commit(None, report("other", "GGGG2345", details="x" * 2001)))
        self.assertFalse(read("sam", "reports/ABCD2345"))
        self.assertTrue(read("rev", "reports/ABCD2345"))

    def test_a_new_username_follows_their_poses(self):
        self.approve()
        rename = lambda name: [put(f"{path}/{POSE}", {"username": name}, only=["username"]) for path in ("submissions", "poses")]
        self.assertFalse(commit("sam", *rename("samuel")), "not theirs yet")
        self.assertTrue(commit(OWNER, put("users/sam", {"username": "samuel"})))
        self.assertFalse(commit("kim", *rename("kim")))
        self.assertTrue(commit("sam", *rename("samuel")))

    def test_someone_can_see_why_their_pose_was_taken_down(self):
        self.approve()
        gone = put(f"submissions/{POSE}", {"status": "removed", "reason": "No"}, only=["status", "reason"])
        self.assertFalse(commit("kim", gone))
        self.assertTrue(commit("rev", drop(f"poses/{POSE}"), drop(f"photos/{POSE}"), gone))
        self.assertTrue(read("sam", f"submissions/{POSE}"))
        self.assertFalse(read("sam", f"photos/{POSE}"))
        self.assertFalse(commit("sam", put(f"submissions/{POSE}", {"status": "live"}, only=["status"])))
        self.assertFalse(commit("sam", put(f"photos/{POSE}", {"jpeg": b"again"})), "it can't come back without a new check")
        self.assertTrue(commit("sam", drop(f"poses/{POSE}"), drop(f"photos/{POSE}"), drop(f"submissions/{POSE}")))

    def test_people_can_take_their_own_poses_back(self):
        self.approve()
        everything = [drop(f"{path}/{POSE}") for path in ("poses", "photos", "submissions")]
        self.assertFalse(commit("kim", *everything))
        self.assertFalse(commit(None, *everything))
        self.assertTrue(commit("sam", *everything, drop("sharers/sam")))
        self.assertFalse(read(None, f"photos/{POSE}"))

    def test_the_robot_can_turn_photos_away_but_never_add_one(self):
        self.assertTrue(send())
        self.assertTrue(read("bot", f"photos/{POSE}"))
        change = lambda **fields: put(f"submissions/{POSE}", fields, only=list(fields))
        self.assertFalse(commit("kim", change(check="fine")))
        self.assertTrue(commit("bot", change(check="fine")))
        self.assertFalse(commit("bot", change(status="live")))
        self.assertFalse(commit("bot", change(username="kim")))
        self.assertFalse(commit("bot", put(f"poses/{POSE}", {"author": NAMED, "username": "sam", "place": "cafe", "hidden": False}, now="createdAt")))
        self.assertFalse(commit("bot", drop(f"submissions/{POSE}")))
        self.assertTrue(commit("bot", change(status="rejected", reason="No")))
        self.assertFalse(read("bot", f"photos/{POSE}"), "nothing left to check")
        self.assertFalse(commit("bot", change(status="waiting")), "its own decision is final too")
        self.assertFalse(commit("bot", put("bans/sam", {"on": True})))

    def test_the_robot_only_counts_open_reports(self):
        self.assertTrue(commit(None, report("other")))
        self.assertTrue(read("bot", "reports/ABCD2345"))
        self.assertTrue(commit("bot", put("reports/ABCD2345", {"pinged": 1}, only=["pinged"])))
        self.assertFalse(commit("bot", put("reports/ABCD2345", {"status": "closed"}, only=["status"])))
        self.assertTrue(commit("rev", put("reports/ABCD2345", {"status": "closed"}, only=["status"])))
        self.assertFalse(read("bot", "reports/ABCD2345"))

    # Friends. Sam and Kim know each other, and Lee is someone else.

    def ask(self, uid="sam", other="kim", names=None, **changes):
        pair = sorted([uid, other])
        fields = {"members": pair, "from": uid, "names": names or {uid: uid, other: other}, "status": "asked"}
        return commit(uid, put(f"friendships/{'_'.join(pair)}", {**fields, **changes}, now="createdAt"))

    def answer(self, uid, **fields):
        return commit(uid, put("friendships/kim_sam", fields, only=list(fields)))

    def meet(self):
        self.assertTrue(commit(OWNER, put("usernames/kim", {"uid": "kim"}), put("users/lee", {"username": "lee"}), put("usernames/lee", {"uid": "lee"})))
        self.assertTrue(commit("lee", put("sharers/lee", {"named": NAMED, "unnamed": UNNAMED, "version": 1}, now="agreed")))

    def befriend(self):
        self.meet()
        self.assertTrue(self.ask())
        self.assertTrue(self.answer("kim", status="friends"))

    def mail(self, uid="sam", to="kim", pose=POSE, photo=b"jpeg", **changes):
        return commit(uid, put(f"sends/{pose}", {"from": uid, "to": to, **changes}, now="createdAt"), put(f"sentPhotos/{pose}", {"jpeg": photo}))

    def test_friends_have_to_say_yes(self):
        self.meet()
        self.assertFalse(self.ask(status="friends"))
        self.assertFalse(self.ask(**{"from": "kim"}), "asking for someone else")
        self.assertFalse(self.ask(names={"sam": "poser", "kim": "kim"}), "a made up name")
        self.assertFalse(self.ask(names={"sam": "sam", "kim": "lee"}), "someone else's name")
        self.assertFalse(self.ask(other="sam"))
        self.assertFalse(self.mail(), "not friends yet")
        self.assertTrue(self.ask())
        self.assertFalse(self.mail(), "only asked")
        self.assertFalse(self.answer("sam", status="friends"), "can't say yes for them")
        self.assertFalse(self.answer("lee", status="friends"))
        for uid, sees in (("sam", True), ("kim", True), ("lee", False), ("rev", False), (None, False)):
            self.assertEqual(read(uid, "friendships/kim_sam"), sees, uid)
        self.assertTrue(self.answer("kim", status="friends"))
        self.assertTrue(self.mail())
        self.assertTrue(self.mail("kim", "sam", OTHER))

    def test_the_rules_and_bans_count_for_friends_too(self):
        self.meet()
        self.assertTrue(commit("sam", drop("sharers/sam")))
        self.assertFalse(self.ask())
        self.assertTrue(self.ask("kim", "sam"))
        self.assertFalse(self.answer("sam", status="friends"), "hasn't agreed to the rules")
        self.assertTrue(commit("sam", put("sharers/sam", {"named": NAMED, "unnamed": UNNAMED, "version": 1}, now="agreed")))
        self.assertTrue(self.answer("sam", status="friends"))
        self.assertTrue(commit("rev", put("bans/sam", {"on": True})))
        self.assertFalse(self.mail())
        self.assertTrue(commit(OWNER, drop("bans/sam"), put("config/sharing", {"on": False})))
        self.assertFalse(self.mail())

    def test_only_the_two_of_them_see_a_sent_photo(self):
        self.befriend()
        self.assertFalse(self.mail(to="lee"))
        self.assertFalse(self.mail(photo=b"x" * 900001))
        self.assertFalse(commit("sam", put(f"sends/{POSE}", {"from": "sam", "to": "kim"}, now="createdAt")), "no photo")
        self.assertFalse(commit("kim", put(f"sends/{POSE}", {"from": "sam", "to": "kim"}, now="createdAt"), put(f"sentPhotos/{POSE}", {"jpeg": b"jpeg"})), "from someone else")
        self.assertTrue(self.mail())
        for path in (f"sends/{POSE}", f"sentPhotos/{POSE}"):
            for uid, sees in (("sam", True), ("kim", True), ("lee", False), ("rev", False), ("bot", False), (None, False)):
                self.assertEqual(read(uid, path), sees, f"{uid} {path}")
        self.assertFalse(commit("sam", put(f"sentPhotos/{POSE}", {"jpeg": b"swapped"})))
        both = [drop(f"sends/{POSE}"), drop(f"sentPhotos/{POSE}")]
        self.assertFalse(commit("lee", *both))
        self.assertTrue(commit("kim", *both))
        self.assertTrue(self.mail())
        self.assertTrue(commit("sam", *both))

    def test_lists_only_work_for_your_own(self):
        self.befriend()
        self.assertTrue(self.mail())
        def find(uid, collection, field, op, who):
            query = {"structuredQuery": {"from": [{"collectionId": collection}], "where": {"fieldFilter": {"field": {"fieldPath": field}, "op": op, "value": value(who)}}}}
            worked, reply = call(f"{ROOT}:runQuery", query, uid)
            return sum("document" in row for row in reply) if worked else None
        self.assertEqual(find("kim", "sends", "to", "EQUAL", "kim"), 1)
        self.assertEqual(find("sam", "sends", "from", "EQUAL", "sam"), 1)
        self.assertEqual(find("sam", "friendships", "members", "ARRAY_CONTAINS", "sam"), 1)
        self.assertIsNone(find("lee", "sends", "to", "EQUAL", "kim"))
        self.assertIsNone(find("lee", "friendships", "members", "ARRAY_CONTAINS", "sam"))

    def test_blocking_ends_it_and_stays_secret(self):
        self.befriend()
        self.assertFalse(self.answer("lee", status="blocked", **{"from": "lee"}, members=["lee"]))
        self.assertFalse(self.answer("kim", status="blocked", **{"from": "sam"}, members=["sam"]), "blocking for someone else")
        self.assertTrue(self.answer("kim", status="blocked", **{"from": "kim"}, members=["kim"]))
        self.assertFalse(self.mail())
        self.assertFalse(self.ask())
        self.assertFalse(read("sam", "friendships/kim_sam"))
        self.assertFalse(commit("sam", drop("friendships/kim_sam")))
        self.assertTrue(commit("kim", drop("friendships/kim_sam")))
        self.assertTrue(self.ask())

    def test_a_new_username_reaches_friends(self):
        self.befriend()
        self.assertFalse(self.answer("sam", names={"sam": "samuel", "kim": "kim"}), "not theirs yet")
        self.assertTrue(commit(OWNER, put("users/sam", {"username": "samuel"})))
        self.assertFalse(self.answer("sam", names={"sam": "samuel", "kim": "x"}))
        self.assertTrue(self.answer("sam", names={"sam": "samuel", "kim": "kim"}))

    def test_a_reported_photo_reaches_reviewers_as_it_was_sent(self):
        self.befriend()
        self.assertTrue(self.mail(photo=b"p" * 800000))
        def tell(uid="kim", photo=b"p" * 800000, sender="sam", evidence=True):
            report = put("reports/ABCD2345", {"reason": "sexual", "status": "open", "sender": sender}, now="createdAt")
            return commit(uid, report, *([put("evidence/ABCD2345", {"jpeg": photo, "send": POSE})] if evidence else []), drop(f"sends/{POSE}"), drop(f"sentPhotos/{POSE}"))
        self.assertFalse(tell(photo=b"fake"), "not what was sent")
        self.assertFalse(tell(sender="lee"), "blaming someone else")
        self.assertFalse(tell(uid="lee"))
        self.assertFalse(tell(evidence=False))
        self.assertTrue(tell())
        self.assertTrue(read("rev", "evidence/ABCD2345"))
        for uid in ("sam", "kim", "lee", None):
            self.assertFalse(read(uid, "evidence/ABCD2345"))
        self.assertFalse(read("sam", f"sends/{POSE}"), "looks like it was deleted")
        self.assertTrue(commit("rev", drop("evidence/ABCD2345"), put("bans/sam", {"on": True}), put("reports/ABCD2345", {"status": "closed"}, only=["status"])))

    def test_nobody_can_make_themselves_a_reviewer(self):
        self.assertFalse(commit("sam", put("robots/sam", {"on": True})))
        self.assertFalse(commit("sam", put("reviewers/sam", {"on": True})))
        self.assertFalse(read("sam", "reviewers/rev"))


if __name__ == "__main__":
    unittest.main()
