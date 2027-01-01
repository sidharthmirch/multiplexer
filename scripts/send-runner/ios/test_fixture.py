"""Negative controls against an independent, disposable loopback ledger."""
import http.client
import json
import secrets
import threading
import unittest
from contextlib import redirect_stdout
from io import StringIO

from fixture import Handler, UpgradeFixture, base
from smoke import check_delivery, control


class FixtureTest(unittest.TestCase):
    def test_actual_puts(self):
        server = base.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.addCleanup(server.server_close)
        port = server.server_port
        server.fixture = UpgradeFixture(port, old_clock=True, run_id="inda1")
        server.user_id = server.fixture.user
        server.token = secrets.token_urlsafe()
        server.resume_synthetic_session = False
        thread = threading.Thread(target=server.serve_forever, args=(.02,), daemon=True)
        thread.start()
        self.addCleanup(thread.join)
        self.addCleanup(server.shutdown)
        room = "!inda1004:mux-upgrade.test"

        def put(dest, txn):
            conn = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
            try:
                conn.request("PUT", f"/_matrix/client/v3/rooms/{dest}/send/m.room.message/{txn}",
                             json.dumps({"body": "fault", "msgtype": "m.text"}),
                             {"Authorization": "Bearer " + server.token, "Content-Type": "application/json"})
                reply = conn.getresponse()
                reply.read()
                self.assertEqual(reply.status, 200)
            finally:
                conn.close()

        def delivered():
            entries = control("logs", port=port)["entries"]
            return check_delivery(entries, "fault", room)

        with redirect_stdout(StringIO()):
            self.assertFalse(delivered())
            put(room, "first")
            self.assertTrue(delivered())
            put(room, "first")
            self.assertTrue(delivered())
            put(room, "second")
            with self.assertRaisesRegex(RuntimeError, "duplicate"):
                delivered()
            put("!inda1003:mux-upgrade.test", "third")
            with self.assertRaisesRegex(RuntimeError, "wrong room"):
                delivered()
