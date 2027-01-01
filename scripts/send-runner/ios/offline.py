"""One minute disconnected on the existing synthetic upgrade server."""
import argparse
import time
import uuid

from smoke import BUNDLE, control, device, find, require, rows, tap, type_text, wait


def snapshot():
    return device("snapshot", "--observe-only")


def enter():
    tap(wait(lambda: find(snapshot(), "room-!inda1004:mux-upgrade.test"), "missing fixture room"))

    def loaded():
        s = snapshot()
        return ((find(s, "chat-name") or {}).get("label") == "B Second Text"
                and find(s, "composer") and any((n.get("identifier") or "").startswith("bubble-")
                                               for n in s["nodes"]))
    wait(loaded, "chat transcript did not open")


def labels(state, text):
    return [n["label"] for n in rows(state, text, outgoing=False)]


def verify_pending(state, text):
    actual = labels(state, text)
    require(actual == ["You, " + text + ", sending"], f"pending row count or state: {actual}")


def verify_deleted(events, visible):
    require(not visible, "deleted row returned")
    require(not any(e["class"] in ("arrival", "send") for e in events), "deleted send reached server")


def check_reconnect(events):
    sent = [e for e in events if e["class"] == "send" and e["status"] == 200]
    require(len({e["event_id"] for e in sent}) == 1, "missing or duplicate delivery")
    require(all(e["room_id"] == "!inda1004:mux-upgrade.test" for e in sent), "wrong room")
    return sent


def run(case="passive", known=False):
    device("open", BUNDLE, "--relaunch", "--no-snapshot")
    enter()
    text = "Offline " + uuid.uuid4().hex[:10]
    challenge = "Loop " + uuid.uuid4().hex[:10]
    challenge_event = control("incoming", {"room": "004", "body": challenge})
    require(challenge_event["room_id"] == "!inda1004:mux-upgrade.test", "fixture identity")
    wait(lambda: labels(snapshot(), challenge), "fixture sync")
    start = control("logs")["cursor"]

    def events():
        return [e for e in control(f"logs?from={start}")["entries"] if e.get("body") == text]

    button = type_text(text)
    run_send(button, text, events, case, known, challenge)


def run_send(button, text, events, case, known, challenge):
    def reopen():
        enter()
        # The first page can be older history, even for sent messages. Wait
        # for the preceding incoming row, independently of the row under test.
        started = time.monotonic()
        wait(lambda: labels(snapshot(), challenge), "latest page did not return", 3)
        print("latest page ready", round(time.monotonic() - started, 2), flush=True)

    failures = []
    unexpected = False
    try:
        require(control("network", {"offline": True})["offline"], "offline")
        tap(button)
        began = time.monotonic()
        wait(lambda: not (find(snapshot(), "composer") or {"value": 1}).get("value"),
             "Send did not clear composer", 3)
        if case == "passive":
            wait(lambda: labels(snapshot(), text), "no initial row", 2)
            print("initial row at", round(time.monotonic()-began, 2))
            began = time.monotonic()
        phase = 0
        samples = 0
        if case != "passive":
            action = "retry-" if case == "retry" else "discard-"
            def failed():
                s = snapshot()
                if labels(s, text) != ["You, " + text + ", not delivered"]:
                    return None
                buttons = [n for n in s["nodes"] if (n.get("identifier") or "").startswith(action)
                           and n.get("hittable") and n.get("enabled")]
                return buttons[0] if len(buttons) == 1 else None
            target = wait(failed, "no unique failed-row control", 12)
            drops = sum(e["class"] == "offline-drop" for e in events())
            tap(target)
            print(case, "pressed", text, "after", drops, "drops", flush=True)
            if case == "delete":
                wait(lambda: not labels(snapshot(), text), "delete did not remove row", 6)
            else:
                wait(lambda: sum(e["class"] == "offline-drop" for e in events()) > drops,
                     "no additional offline request after retry", 8)
            time.sleep(3)
        while case == "passive" and time.monotonic() - began < 61:
            elapsed = time.monotonic() - began
            if phase == 0 and elapsed >= 15:
                tap(find(snapshot(), "back"))
                reopen()
                phase = 1
            elif phase == 1 and elapsed >= 32:
                device("open", BUNDLE, "--relaunch", "--no-snapshot")
                reopen()
                phase = 2
            state = snapshot()
            try:
                verify_pending(state, text)
            except RuntimeError as error:
                if not known or labels(state, text) != ["You, " + text + ", not delivered"]:
                    unexpected = True
                    print("visibility detail", [(n.get("identifier"), n.get("hittable"), n.get("rect"))
                                                for n in state["nodes"] if text in str(n.get("label"))],
                          state.get("snapshotQuality"), flush=True)
                if not failures or failures[-1][1:] != (phase, str(error)):
                    failures.append((round(elapsed, 2), phase, str(error)))
                    print("PENDING FAILURE", failures[-1], flush=True)
            samples += 1
            print(round(time.monotonic()-began, 2), phase, labels(state, text), flush=True)
            time.sleep(.45)
        ledger = events()
        require((phase == 2 or case != "passive") and any(e["class"] == "offline-drop" for e in ledger), "offline PUT missing")
        require(not any(e["class"] == "send" for e in ledger), "delivered offline")
    finally:
        control("network", {"offline": False})
    if case == "delete":
        time.sleep(8)
        device("open", BUNDLE, "--relaunch", "--no-snapshot")
        enter()
        challenge = "Online " + uuid.uuid4().hex[:10]
        control("incoming", {"room": "004", "body": challenge})
        wait(lambda: labels(snapshot(), challenge), "not reconnected")
        time.sleep(8)
        verify_deleted(events(), labels(snapshot(), text))
        print("deleted, absent after reconnect and relaunch", text)
        return
    wait(lambda: labels(snapshot(), text) == ["You, " + text], "missing confirmed row", 45)
    time.sleep(5)
    sent = check_reconnect(events())
    print("one event", len(sent), "PUTs", samples, "samples", failures, flush=True)
    if failures:
        require(known and not unexpected, "pending visibility failed")
        print("XFAIL OFF-01: recoverable failure labelled not delivered")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--case", choices=("passive", "retry", "delete"), default="passive")
    parser.add_argument("--known-off-01", action="store_true", help="only on pre-fix builds")
    args = parser.parse_args()
    run(args.case, args.known_off_01)
