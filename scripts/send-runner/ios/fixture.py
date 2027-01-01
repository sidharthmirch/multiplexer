"""Add fault injection and reply evidence to the local real-clock fixture."""
import json
import sys
import time
import uuid
from pathlib import Path
from urllib.parse import urlsplit

sys.path.insert(0, str(Path.home() / "mux-builds/speed-fixture/real-clock-send"))
import matrix_fixture as base


class UpgradeFixture(base.Fixture):
    def reset(self):
        # Match the seeded upgrade Simulator's synthetic user and room IDs.
        self.host = "mux-upgrade.test"
        self.user = "@test1:" + self.host
        self.peers = [f"@fixture{letter}:{self.host}" for letter in "abc"]
        self.media = {}
        super().reset()


class Drop(Exception):
    pass


class Handler(base.Handler):
    def handle_request(self):
        path = urlsplit(self.path).path
        if path.startswith("/_matrix/") and path.endswith("/upload") and self.command in ("POST", "PUT"):
            length = int(self.headers.get("Content-Length", "0"))
            if not 0 < length <= 25000000:
                self.send_error(400)
                return
            data = self.rfile.read(length)
            key = uuid.uuid4().hex
            f = self.server.fixture
            with f.lock:
                f.media[key] = data
                f.logs.append({"class": "upload", "media_id": key, "bytes": len(data),
                               "header": data[:64].hex()})
            self.respond(json.dumps({"content_uri": f"mxc://{f.host}/{key}"}).encode())
            return
        if any(k in path for k in ("/download/", "/thumbnail/")):
            blob = self.server.fixture.media.get(path.rsplit("/", 1)[-1])
            if blob:
                self.respond(blob, "application/octet-stream")
                return
        try:
            super().handle_request()
        except Drop:
            self.close_connection = True

    def respond(self, data, content_type="application/json"):
        self.send_response(200)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def route(self, path, query, body):
        fixture = self.server.fixture
        if self.command == "POST" and path == "/control/network":
            with fixture.lock:
                fixture.offline = bool(body["offline"])
                return "network", 200, {"offline": fixture.offline}
        if self.command == "POST" and path == "/control/incoming":
            room = f"!{fixture.run_id}{body['room']}:{fixture.host}"
            with fixture.lock:
                event = fixture.event(room, uuid.uuid4().hex, int(time.time() * 1000),
                                      fixture.peers[0], "m.room.message",
                                      {"body": body["body"], "msgtype": "m.text"})
                fixture.rooms[room][2].append(event)
                fixture.pending.setdefault(room, []).append(event)
                return "incoming", 200, {"event_id": event["event_id"], "room_id": room}
        if path.startswith("/_matrix/"):
            with fixture.lock:
                if getattr(fixture, "offline", False):
                    if "/send/" in path:
                        fixture.logs.append({"class": "offline-drop", "body": body.get("body")})
                    raise Drop
        return super().route(path, query, body)

    def send_event(self, fixture, room_id, action, body):
        # A killed client may never read the response. Record arrival before
        # the artificial delay, then let the base fixture deduplicate by txn.
        with fixture.lock:
            fixture.logs.append({"class": "arrival", "body": body.get("body"),
                                 "room_id": room_id, "txn": action.split("/", 2)[2]})
        result = super().send_event(fixture, room_id, action, body)
        self.detail.update(room_id=room_id, relation=body.get("m.relates_to"),
                           msgtype=body.get("msgtype"), mxc=body.get("url"),
                           voice="org.matrix.msc3245.voice" in body)
        return result


if __name__ == "__main__":
    if "--run-id" not in sys.argv:
        sys.argv.extend(["--run-id", "inda1"])
    if "--port" not in sys.argv:
        sys.argv.extend(["--port", "18768"])
    base.USER = "test1"
    base.Fixture = UpgradeFixture
    base.Handler = Handler
    base.main()
