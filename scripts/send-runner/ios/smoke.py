"""Run under mx-lock auth-drive on a dedicated, seeded loopback Simulator."""
import argparse
import http.client
import json
import os
from pathlib import Path
import shutil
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
    require(shutil.disk_usage("/tmp").free > 20.3 * 2**30, "Simulator disk floor")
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
    return next((n for n in reversed(state["nodes"]) if n.get("identifier") == name
                 and (name != "composer" or n.get("role","").endswith("TextArea") or n.get("type") == "TextView")
                 and n.get("rect", {}).get("width", 0) > 0), None)


def rows(state, text, *, outgoing=True):
    matched = {n["index"]: n for n in state["nodes"] if text in (n.get("label") or "")
               and (not outgoing or n["label"].startswith("You, " + text))
               and n.get("hittable", True) and not n.get("inheritsLabel")}
    parents = {n["index"]: n.get("parentIndex") for n in state["nodes"]}
    def nested(index):
        parent = parents.get(index)
        while parent is not None and parent < index:
            if parent in matched:
                return True
            index, parent = parent, parents.get(parent)
        return False
    return [n for i, n in matched.items() if not nested(i)]


def pid():
    udid = str(uuid.UUID(os.environ["SIMULATOR"])).upper()
    output = subprocess.check_output(["ps", "-Ao", "pid=,comm="], text=True)
    found = [line.split()[0] for line in output.splitlines()
             if f"/Devices/{udid}/" in line and line.endswith("/Mux.app/Mux")]
    require(len(found) == 1, "expected one Simulator app process")
    return found[0]


def tap(node):
    if node.get("identifier") == "send":
        return device("press", "@" + node["ref"])
    r = node["rect"]
    device("press", round(r["x"] + r["width"]/2), round(r["y"] + r["height"]/2))


def type_text(text, *, already_focused=False):
    field = require(find(device("snapshot"), "composer"), "missing composer")
    require(not field.get("value"), "existing draft")
    if not already_focused and not field.get("focused"):
        tap(field)
        time.sleep(.55)
    device("type", text)

    def ready():
        state = device("snapshot")
        send = find(state, "send")
        if (find(state, "composer") or {}).get("value") == text and send and send.get("enabled"):
            return send if send.get("label") == "Send" else None
    wait(ready, "draft or Send not verified", 5)
    if not already_focused:
        time.sleep(1.4)
    return require(ready(), "draft or Send changed")


def control(path, payload=None, *, port=18768):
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

def verify_upgrade(draft, field, events):
    require(draft and field and field.get("value") == draft, "lost upgrade draft")
    require(not any(e["class"] == "login" for e in events), "unexpected login")


def verify_restart(previous, current, requested, responses):
    require(previous != current, "process did not restart")
    require(responses and requested < min(e["response_started_ns"] for e in responses),
            "relaunch requested too late")


def verify_pair(pair, first, second, requested):
    times = [[e for e in pair if e["body"] == t] for t in (first, second)]
    require(all(times), "missing quick send")
    a, b = [min(e["received_ns"] for e in group) for group in times]
    require(a < b, "reversed sends")
    require(requested < min(e["response_started_ns"] for e in times[0]),
            "second send requested too late")


def verify_refusal(events, text):
    require(sum(e["class"] == "arrival" and e["body"] == text for e in events) == 1,
            "automatic retry after refusal")


def run(port, candidate):
    nonce = uuid.uuid4().hex[:12]
    started = time.monotonic()

    def control_local(path, payload=None):
        return control(path, payload, port=port)

    cursor = control_local("logs")["cursor"]

    def events():
        return control_local(f"logs?from={cursor}")["entries"]

    def enter(number, title):
        device("open", BUNDLE, "--relaunch", "--no-snapshot")
        room = f"!inda1{number}:mux-upgrade.test"
        tap(wait(lambda: find(device("snapshot"), "room-" + room), "missing synthetic login or room"))
        def ready():
            s = device("snapshot")
            if (find(s, "chat-name") or {}).get("label") in title:
                return find(s, "composer")
        field = wait(ready, "chat did not open")
        field["pid"] = pid()
        print("opened", number, "pid", field["pid"], flush=True)
        return room, field

    def incoming(number):
        text = "Fixture " + uuid.uuid4().hex
        event = control_local("incoming", {"room": number, "body": text})
        row = wait(lambda: find(device("snapshot"), "bubble-" + event["event_id"]),
                   "live fixture challenge failed")
        return event["event_id"], row

    if candidate:
        require(candidate.is_dir() and candidate.suffix == ".app", "missing candidate")
        draft = "Upgrade " + nonce
        _, original = enter("002", ("Clock C Safety", "Clock C Old"))
        incoming("002")
        if original.get("value"):
            draft = original["value"]
        else:
            type_text(draft)
        tap(require(find(device("snapshot"), "back"), "missing back"))
        wait(lambda: find(device("snapshot"), "room-list"), "draft not left in inbox")
        device("install", BUNDLE, candidate)
        _, field = enter("002", ("Clock C Safety", "Clock C Old"))
        incoming("002")
        verify_upgrade(draft, find(device("snapshot"), "composer"), events())
        print("upgrade login and draft verified", flush=True)

    room, current = enter("004", ("B Second Text",))
    parent, target = incoming("004")
    rect = target["rect"]
    device("longpress", round(rect["x"] + rect["width"] / 2),
           round(rect["y"] + rect["height"] / 2), 740)
    try:
        tap(wait(lambda: find(device("snapshot"), "menu-reply"), "reply menu", 3))
    except RuntimeError:
        rect = require(find(device("snapshot"), "bubble-" + parent), "reply target")["rect"]
        device("gesture", "pan", round(rect["x"] + rect["width"]/2),
               round(rect["y"] + rect["height"]/2), 103, 0, 250)
    wait(lambda: find(device("snapshot"), "cancel-reply"), "reply composer")
    expected = {}

    def confirm(text):
        def done():
            state = device("snapshot")
            field = require(find(state, "composer"), "composer disappeared")
            require(pid() == current["pid"], "unexpected process change")
            matches = rows(state, text)
            if len(matches) > 1:
                raise RuntimeError("duplicate visible row")
            return (check_delivery(events(), text, room, expected[text]) and matches
                    and matches[0]["label"] == "You, " + text and not field.get("value"))
        wait(done, "missing confirmed row or delivery")
        print(text.split()[0], round(time.monotonic() - started, 1), flush=True)

    for case in ("reply", "ordinary", "relaunch"):
        text = case + " " + nonce
        expected[text] = parent if case == "reply" else None
        if case == "relaunch":
            control_local("send", {"body": text, "hold_ms": 5000})
        button = type_text(text)
        tap(button)
        if case == "reply":
            wait(lambda: check_delivery(events(), text, room, parent), "missing reply")
            cancel = find(device("snapshot"), "cancel-reply")
            if cancel:
                tap(cancel)
            wait(lambda: not find(device("snapshot"), "reply-list"), "still replying")
            time.sleep(.6)
        if case == "relaunch":
            wait(lambda: any(e["class"] == "arrival" and e["body"] == text
                             for e in events()), "no held PUT", 4)
            wait(lambda: len(rows(device("snapshot"), text)) == 1, "missing held row", 3)
            before = time.monotonic_ns()
            _, reopened = enter("004", ("B Second Text",))
            held = wait(lambda: [e for e in events() if e["class"] == "send"
                                 and e["body"] == text], "missing held response")
            verify_restart(current["pid"], reopened["pid"], before, held)
            current = reopened
        confirm(text)

    first, second = "first " + nonce, "second " + nonce
    expected.update({first: None, second: None})
    control_local("send", {"body": first, "hold_ms": 5000})
    tap(type_text(first))

    def cleared():
        state = device("snapshot")
        field = find(state, "composer")
        return field and not field.get("value") and len(rows(state, first)) == 1
    wait(cleared, "first draft not cleared", 4)
    button = type_text(second, already_focused=True)
    requested = time.monotonic_ns()
    tap(button)
    confirm(first)
    confirm(second)
    pair = [e for e in events() if e["class"] == "send" and e["body"] in (first, second)]
    verify_pair(pair, first, second, requested)

    refused = "retry " + nonce
    expected[refused] = None
    control_local("send", {"body": refused, "status": 403})
    try:
        tap(type_text(refused))
        wait(lambda: any(e["class"] == "send" and e["body"] == refused and e["status"] == 403
                         for e in events()), "no refusal")

        def retry_button():
            state = device("snapshot")
            matches = rows(state, refused)
            require(len(matches) <= 1, "duplicate refusal")
            if matches and "not delivered" in matches[0]["label"]:
                buttons = [n for n in state["nodes"] if (n.get("identifier") or "").startswith("retry-")
                           and n.get("enabled") and n.get("hittable")]
                if len(buttons) == 1:
                    return buttons[0]
        wait(retry_button, "missing failed row or retry")
    finally:
        control_local("send", {"body": refused, "status": 200})
    button = require(retry_button(), "failed row vanished")
    verify_refusal(events(), refused)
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
