import unittest

from smoke import check_delivery, find, verify_upgrade, verify_pair, verify_refusal, verify_restart


class DeliveryTests(unittest.TestCase):
    def setUp(self):
        self.put = dict(body="one", room_id="A", txn="t1", **{"class": "arrival"})
        self.sent = {**self.put, "class": "send", "event_id": "e1", "status": 200,
                     "relation": None, "delivered": False}
        self.events = [self.put, self.sent]

    def test_lost_response_still_counts_as_accepted_and_retry_is_idempotent(self):
        self.assertTrue(check_delivery(self.events, "one", "A"))
        self.assertTrue(check_delivery(self.events * 2, "one", "A"))
        self.assertFalse(check_delivery(self.events + [self.put], "one", "A"))

    def test_refusal_is_not_delivery(self):
        failed = [self.put, dict(self.sent, status=403)]
        self.assertFalse(check_delivery(failed, "one", "A"))
        self.assertTrue(check_delivery(failed + self.events, "one", "A"))

    def test_missing_or_mismatched(self):
        self.assertFalse(check_delivery([], "one", "A"))
        self.assertFalse(check_delivery([self.put, dict(self.sent, txn="other")], "one", "A"))

    def test_late_duplicate_or_wrong_room_even_before_response(self):
        with self.assertRaisesRegex(RuntimeError, "duplicate"):
            check_delivery(self.events + [dict(self.sent, event_id="e2")], "one", "A")
        with self.assertRaisesRegex(RuntimeError, "wrong room"):
            check_delivery(self.events + [dict(self.put, room_id="B")], "one", "A")

    def test_upgrade_loss(self):
        verify_upgrade("before", {"value": "before"}, [])
        with self.assertRaisesRegex(RuntimeError, "draft"):
            verify_upgrade("before", {"value": ""}, [])
        with self.assertRaisesRegex(RuntimeError, "login"):
            verify_upgrade("before", {"value": "before"}, [{"class": "login"}])

    def test_mid_send_restart(self):
        response = [{"response_started_ns": 30}]
        verify_restart("1", "2", 10, response)
        for pid, request in (("1", 10), ("2", 31)):
            with self.assertRaises(RuntimeError):
                verify_restart("1", pid, request, response)

    def test_quick_sends(self):
        pair = [dict(body="one", received_ns=10, response_started_ns=30),
                dict(body="two", received_ns=40, response_started_ns=45)]
        verify_pair(pair, "one", "two", 20)
        for events, request in ((pair[:1], 20), (pair, 31), ([pair[0], dict(pair[1], received_ns=9)], 20)):
            with self.assertRaises(RuntimeError):
                verify_pair(events, "one", "two", request)

    def test_automatic_retry(self):
        verify_refusal([self.put], "one")
        with self.assertRaisesRegex(RuntimeError, "automatic"):
            verify_refusal([self.put, self.put], "one")

    def test_reply(self):
        self.sent["relation"] = {"m.in_reply_to": {"event_id": "source"}}
        self.assertTrue(check_delivery(self.events, "one", "A", "source"))
        with self.assertRaisesRegex(RuntimeError, "parent"):
            check_delivery(self.events, "one", "A", "other")

    def test_composer_is_the_native_text_area(self):
        outer = dict(identifier="composer", role="ExactKit.NodeView", rect={"width": 9})
        field = dict(outer, role="ExactKit.TextArea")
        self.assertIs(find({"nodes": [outer, field]}, "composer"), field)
