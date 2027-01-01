"""Run under mx-lock auth-drive on a dedicated, seeded loopback Simulator."""
import argparse
import http.client
import json
import os
from pathlib import Path
import subprocess
import time
import uuid

BUNDLE = "com.ramimaalouf.multiplexer"


def require(ok, reason):
    if not ok:
        raise RuntimeError(reason)
    return ok


def check_delivery(events, text, room, parent=None):
    rows = [e for e in events if e.get("body") == text and e["class"] in ("arrival", "send")]
    require(all(e["room_id"] == room for e in rows), "wrong room")
    responses = [e for e in rows if e["class"] == "send"]
    accepted = [e for e in responses if e["status"] == 200]
    ids = {e["event_id"] for e in accepted}
    require(len(ids) <= 1, "duplicate delivery")
    for e in accepted:
        actual = (e["relation"] or {}).get("m.in_reply_to", {}).get("event_id")
        require(actual == parent, "wrong reply parent")
    arrivals = sorted(e["txn"] for e in rows if e["class"] == "arrival")
    return bool(ids) and sorted(e["txn"] for e in responses) == arrivals


def device(*args):
    # The caller supplies the executable bound by device_open to this Simulator.
    result = subprocess.run([os.environ["MUX_PROBE_AGENT"], *map(str, args), "--json"],
                            capture_output=True, timeout=55)
    require(result.returncode == 0, f"{args[0]} failed")
    reply = json.loads(result.stdout)
    require(reply["success"], f"{args[0]} rejected")
    data = reply["data"]
    if args[0] == "snapshot":
        require(data["appBundleId"] == BUNDLE, "unexpected foreground app")
    return data


def wait(read, why, seconds=20):
    stop = time.monotonic() + seconds
    while time.monotonic() < stop:
        value = read()
        if value:
            return value
        time.sleep(.2)
    raise RuntimeError(why)


def find(state, name):
    return next((n for n in state["nodes"] if n.get("identifier") == name
                 and (name != "composer" or n["role"].endswith("TextArea"))
                 and n.get("rect", {}).get("width", 0) > 0), None)


def rows(state, text):
    return [n for n in state["nodes"] if (n.get("identifier") or "").startswith("bubble-")
            and text in (n.get("label") or "")]


def tap(node):
    device("press", "@" + node["ref"])


def type_text(text):
    field = require(find(device("snapshot"), "composer"), "missing composer")
    require(not field.get("value"), "existing draft")
    if not field.get("focused"):
        tap(field)
        time.sleep(.55)
    device("type", text)

    def ready():
        state = device("snapshot")
        send = find(state, "send")
        if (find(state, "composer") or {}).get("value") == text and send and send.get("enabled"):
            return send if send.get("label") == "Send" else None
    return wait(ready, "draft or Send not verified", 5)


def run(port, candidate):
    nonce = uuid.uuid4().hex[:12]
    started = time.monotonic()

    def control(path, payload=None):
        conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
        try:
            conn.request("GET" if payload is None else "POST", "/control/" + path,
                         None if payload is None else json.dumps(payload),
                         {"Content-Type": "application/json"})
            response = conn.getresponse()
            require(response.status == 200, "fixture control failed")
            return json.load(response)
        finally:
            conn.close()

    cursor = control("logs")["cursor"]

    def events():
        return control(f"logs?from={cursor}")["entries"]

    def enter(number, title):
        device("open", BUNDLE, "--relaunch", "--no-snapshot")
        room = f"!clock{number}:127.0.0.1:{port}"
        tap(wait(lambda: find(device("snapshot"), "room-" + room), "missing synthetic login or room"))
        def ready():
            s = device("snapshot")
            if (find(s, "chat-name") or {}).get("label") == title:
                return find(s, "composer")
        field = wait(ready, "chat did not open")
        print("opened", number, "pid", field["pid"], flush=True)
        return room, field

    def incoming(number):
        text = "Fixture " + uuid.uuid4().hex
        event = control("incoming", {"room": number, "body": text})
        row = wait(lambda: rows(device("snapshot"), text), "live fixture challenge failed")
        return event["event_id"], row[0]

    if candidate:
        require(candidate.is_dir() and candidate.suffix == ".app", "missing candidate")
        draft = "Upgrade " + nonce
        enter("001", "Clock B Long")
        incoming("001")
        type_text(draft)
        tap(require(find(device("snapshot"), "back"), "missing back"))
        wait(lambda: find(device("snapshot"), "room-list"), "draft not left in inbox")
        device("install", BUNDLE, candidate)
        _, field = enter("001", "Clock B Long")
        incoming("001")
        require(field.get("value") == draft, "lost upgrade draft")
        require(not any(e["class"] == "login" for e in events()), "unexpected login")
        print("upgrade login and draft verified", flush=True)

    room, current = enter("000", "Clock A Short")
    parent, target = incoming("000")
    rect = target["rect"]
    device("longpress", round(rect["x"] + rect["width"] / 2),
           round(rect["y"] + rect["height"] / 2), 740)
    tap(wait(lambda: find(device("snapshot"), "menu-reply"), "reply menu"))
    wait(lambda: find(device("snapshot"), "cancel-reply"), "reply composer")
    expected = {}

    def confirm(text):
        def done():
            state = device("snapshot")
            field = require(find(state, "composer"), "composer disappeared")
            require(field["pid"] == current["pid"], "unexpected process change")
            matches = rows(state, text)
            require(len(matches) <= 1, "duplicate visible row")
            return (check_delivery(events(), text, room, expected[text]) and matches
                    and matches[0]["label"] == "You, " + text and not field.get("value"))
        wait(done, "missing confirmed row or delivery")
        print(text.split()[0], round(time.monotonic() - started, 1), flush=True)

    for case in ("reply", "ordinary", "offline", "relaunch"):
        text = case + " " + nonce
        expected[text] = parent if case == "reply" else None
        if case == "relaunch":
            control("send", {"body": text, "hold_ms": 5000})
        button = type_text(text)
        if case == "offline":
            try:
                control("network", {"offline": True})
                tap(button)
                wait(lambda: any(e["class"] == "offline-drop" and e["body"] == text
                                 for e in events()), "no dropped PUT")
                require(len(rows(device("snapshot"), text)) == 1, "missing offline row")
            finally:
                control("network", {"offline": False})
        else:
            tap(button)
        if case == "reply":
            wait(lambda: check_delivery(events(), text, room, parent), "missing reply")
            cancel = find(device("snapshot"), "cancel-reply")
            if cancel:
                tap(cancel)
            wait(lambda: not find(device("snapshot"), "reply-list"), "still replying")
        if case == "relaunch":
            wait(lambda: any(e["class"] == "arrival" and e["body"] == text
                             for e in events()), "no held PUT", 4)
            require(len(rows(device("snapshot"), text)) == 1, "missing held row")
            before = time.monotonic_ns()
            _, reopened = enter("000", "Clock A Short")
            require(reopened["pid"] != current["pid"], "process did not restart")
            current = reopened
            held = wait(lambda: [e for e in events() if e["class"] == "send"
                                 and e["body"] == text], "missing held response")
            require(before < held[0]["response_started_ns"], "relaunch requested too late")
        confirm(text)

    first, second = "first " + nonce, "second " + nonce
    expected.update({first: None, second: None})
    control("send", {"body": first, "hold_ms": 5000})
    tap(type_text(first))

    def cleared():
        state = device("snapshot")
        field = find(state, "composer")
        return field and not field.get("value") and len(rows(state, first)) == 1
    wait(cleared, "first draft not cleared", 4)
    button = type_text(second)
    requested = time.monotonic_ns()
    tap(button)
    confirm(first)
    confirm(second)
    pair = [e for e in events() if e["class"] == "send" and e["body"] in (first, second)]
    a, b = [min(e["received_ns"] for e in pair if e["body"] == t) for t in (first, second)]
    require(a < b, "reversed sends")
    require(requested < min(e["response_started_ns"] for e in pair if e["body"] == first),
            "second send requested too late")

    refused = "retry " + nonce
    expected[refused] = None
    control("send", {"body": refused, "status": 403})
    try:
        tap(type_text(refused))
        wait(lambda: any(e["class"] == "send" and e["body"] == refused and e["status"] == 403
                         for e in events()), "no refusal")

        def retry_button():
            state = device("snapshot")
            matches = rows(state, refused)
            require(len(matches) <= 1, "duplicate refusal")
            if matches and "not delivered" in matches[0]["label"]:
                suffix = matches[0]["identifier"].removeprefix("bubble-")
                return find(state, "retry-" + suffix)
        wait(retry_button, "missing failed row or retry")
    finally:
        control("send", {"body": refused, "status": 200})
    button = require(retry_button(), "failed row vanished")
    require(sum(e["class"] == "arrival" and e["body"] == refused for e in events()) == 1,
            "automatic retry after refusal")
    tap(button)
    confirm(refused)
    final = events()
    for text, reply in expected.items():
        require(check_delivery(final, text, room, reply), "unresolved PUT")
    require(all(e["body"] in expected for e in final if e["class"] == "arrival"), "unexpected send")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--upgrade", type=Path, help="candidate Simulator .app over seeded previous build")
    args = parser.parse_args()
    run(args.port, args.upgrade)
