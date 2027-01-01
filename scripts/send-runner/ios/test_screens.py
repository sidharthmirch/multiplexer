import unittest

from offline import check_reconnect, verify_deleted, verify_pending
from screens import verify_media, verify_scroll, verify_space


class FaultTests(unittest.TestCase):
    def test_pending_label_and_ancestry(self):
        root = dict(index=1, label="You, one, sending")
        middle = dict(index=2, parentIndex=1)
        nested = dict(root, index=3, parentIndex=2)
        verify_pending({"nodes": [root, middle, nested]}, "one")
        for nodes in ([], [dict(root, label="You, one, not delivered")],
                      [root, dict(root, index=4)]):
            with self.subTest(nodes=nodes), self.assertRaisesRegex(RuntimeError, "pending"):
                verify_pending({"nodes": nodes}, "one")

    def test_deleted_message(self):
        verify_deleted([{"class": "offline-drop"}], [])
        for kind in ("arrival", "send"):
            with self.assertRaisesRegex(RuntimeError, "reached server"):
                verify_deleted([{"class": kind}], [])
        with self.assertRaisesRegex(RuntimeError, "returned"):
            verify_deleted([], ["You, deleted"])

    def test_reconnect(self):
        event = {"class": "send", "status": 200, "event_id": "e", "room_id": "!inda1004:mux-upgrade.test"}
        check_reconnect([event])
        for events in ([], [event, dict(event, event_id="e2")], [dict(event, room_id="other")]):
            with self.subTest(events=events), self.assertRaises(RuntimeError):
                check_reconnect(events)

    def test_saved_space(self):
        verify_space("one", "one")
        for after in ("", "replacement"):
            with self.assertRaisesRegex(RuntimeError, "Space"):
                verify_space("one", after)

    def test_inbox_did_not_move(self):
        verify_scroll({"a", "b"}, {"b", "c"})
        for after in (set(), {"a", "b"}, {"a", "b", "c"}):
            with self.assertRaisesRegex(RuntimeError, "scroll"):
                verify_scroll({"a", "b"}, after)

    def test_wrong_media(self):
        for voice, kind, data in ((True, "m.audio", b"OggS...OpusHead"), (False, "m.image", b"\xff\xd8")):
            upload = {"class": "upload", "media_id": "file", "bytes": len(data), "header": data.hex()}
            event = {"class": "send", "status": 200, "event_id": "e", "room_id": "!inda1004:mux-upgrade.test",
                     "msgtype": kind, "voice": voice, "mxc": "mxc://mux-upgrade.test/file"}
            verify_media([upload, event], voice)
            for entries in ([event], [upload, event, dict(event, event_id="extra")],
                            [upload, dict(event, room_id="other")], [upload, dict(event, voice=not voice)],
                            [dict(upload, header="00"), event], [dict(upload, media_id="wrong"), event]):
                with self.subTest(voice=voice, entries=entries), self.assertRaises(RuntimeError):
                    verify_media(entries, voice)
