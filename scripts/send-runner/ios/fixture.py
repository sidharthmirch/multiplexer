"""Add fault injection and reply evidence to the local real-clock fixture."""
import sys
import time
import uuid
from pathlib import Path

sys.path.insert(0, str(Path.home() / "mux-builds/speed-fixture/real-clock-send"))
import matrix_fixture as base


class Drop(Exception):
    pass


class Handler(base.Handler):
    def handle_request(self):
        try:
            super().handle_request()
        except Drop:
            self.close_connection = True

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
                return "incoming", 200, {"event_id": event["event_id"]}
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
        self.detail.update(room_id=room_id, relation=body.get("m.relates_to"))
        return result


if __name__ == "__main__":
    base.Handler = Handler
    base.main()
