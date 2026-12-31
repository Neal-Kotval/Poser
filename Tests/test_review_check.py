import sys
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Tools" / "Review"))
import check


class ReviewCheck(unittest.TestCase):
    def test_a_normal_photo_has_nothing_to_flag(self):
        self.assertEqual(check.decide([0.18, 0.01], 0.05, [0.4]), ([], False))
        self.assertEqual(check.decide([0, 0], 0, []), ([], False), "someone facing away has no face to find")

    def test_a_duo_pose_may_have_two_faces(self):
        self.assertEqual(check.decide([0, 0], 0, [0, 0]), (["More than one face"], False))
        self.assertEqual(check.decide([0, 0], 0, [0, 0], people=2), ([], False))
        self.assertEqual(check.decide([0, 0], 0, [0, 0, 0], people=2), (["More than two faces"], False))

    def test_only_clear_nudity_is_turned_away_without_a_person(self):
        self.assertEqual(check.decide([0.6, 0], 0, [0.1]), (["Might be nude or sexual"], False))
        self.assertFalse(check.decide([0.99, 0.8], 0, [0.1])[1], "both models have to be sure")
        self.assertTrue(check.decide([0.96, 0.99], 0, [0.1])[1])
        self.assertFalse(check.decide([0.1, 0.1], 0.99, [0.99, 0.99])[1])

    def test_a_nude_photo_of_someone_young_always_reaches_a_person(self):
        flags, reject = check.decide([0.99, 0.99], 0, [0.1, 0.8])
        self.assertFalse(reject)
        self.assertIn("Someone may be under 18", flags)

    def test_the_chat_hears_about_a_report_twice_at_most(self):
        self.assertEqual([check.is_due(1, 0), check.is_due(1, 1), check.is_due(25, 1), check.is_due(40, 2), check.is_due(30, 0)],
                         [True, False, True, False, True])

    def test_the_message_says_what_is_left(self):
        self.assertEqual(check.message(1, 0, 1, 0, 48), "1 new pose to look at\nhttps://poser-d7d98.web.app/review")
        self.assertEqual(check.message(3, 1, 5, 1, 22),
                         "3 new poses to look at, 1 flagged (5 waiting in total)\n1 open report, 22 hours left to decide\nhttps://poser-d7d98.web.app/review")
        self.assertIn("more than 48 hours old", check.message(0, 0, 0, 2, -3))

    def test_ping_sends_gmail_with_first_line_as_subject(self):
        with mock.patch("smtplib.SMTP_SSL") as smtp:
            check.ping("support@gmail.com", "abcd efgh ijkl mnop", ["a@example.com", "b@example.com"],
                       "2 new poses to look at\nhttps://poser-d7d98.web.app/review")
        smtp.assert_called_once_with("smtp.gmail.com", 465, timeout=30)
        server = smtp.return_value.__enter__.return_value
        server.login.assert_called_once_with("support@gmail.com", "abcdefghijklmnop")
        mail = server.send_message.call_args.args[0]
        self.assertEqual(mail["From"], "support@gmail.com")
        self.assertEqual(mail["To"], "a@example.com, b@example.com")
        self.assertEqual(mail["Subject"], "Poser review: 2 new poses to look at")
        self.assertEqual(mail.get_content().strip(), "2 new poses to look at\nhttps://poser-d7d98.web.app/review")


if __name__ == "__main__":
    unittest.main()
