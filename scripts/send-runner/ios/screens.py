"""Functional checks on the seeded, synthetic Mux Dev Simulator."""
import argparse
import time
import subprocess
from pathlib import Path

from offline import enter, snapshot
from smoke import BUNDLE, control, device, find, require, tap, wait


def room_ids(state):
    return {n["identifier"] for n in state["nodes"]
            if (n.get("identifier") or "").startswith("room-!") and n.get("hittable")}


def space_id():
    device("open", BUNDLE, "--relaunch", "--no-snapshot")
    tap(wait(lambda: find(snapshot(), "inboxes-button"), "missing inbox switcher"))
    def selected():
        return [n["identifier"] for n in snapshot()["nodes"]
                if n.get("label") == "Upgrade Fixture Space"
                and (n.get("identifier") or "").startswith("inboxes-community-")
                and n.get("hittable")]
    ids = wait(selected, "missing saved Space")
    require(len(ids) == 1, "duplicate Space")
    return ids[0]


def verify_space(before, after):
    require(before and before == after, "Space identity changed")


def space_upgrade(previous, candidate):
    require(all(p and p.is_dir() and p.suffix == ".app" for p in (previous, candidate)),
            "requires previous and candidate Simulator bundles")
    require(previous.resolve() != candidate.resolve(), "identical upgrade paths")
    device("install", BUNDLE, previous)
    before = space_id()
    device("install", BUNDLE, candidate)
    verify_space(before, space_id())
    print("saved Space name and id preserved")


def verify_scroll(before, after):
    require(after - before and before - after, "inbox did not scroll")


def scroll():
    device("open", BUNDLE, "--relaunch", "--no-snapshot")
    wait(lambda: find(snapshot(), "inboxes-button"), "login")
    before = wait(lambda: room_ids(snapshot()), "empty inbox")
    device("gesture", "fling", "up", 198, 652, 490)
    time.sleep(.9)
    after = room_ids(snapshot())
    verify_scroll(before, after)
    print("scroll", len(before), len(after))


def verify_media(entries, voice):
    kind = "m.audio" if voice else "m.image"
    sent = [e for e in entries if e["class"] == "send" and e["status"] == 200]
    require(len({e["event_id"] for e in sent}) == 1, "media missing or duplicated")
    require(all(e["room_id"] == "!inda1004:mux-upgrade.test" and e["msgtype"] == kind
                and e["voice"] == voice for e in sent), "wrong media type or room")
    # An image can have a separately uploaded thumbnail. Match the main URI.
    uploads = [e for e in entries if e["class"] == "upload"
               and "mxc://mux-upgrade.test/" + e["media_id"] == sent[0]["mxc"]]
    require(len(uploads) == 1 and uploads[0]["bytes"] > 0, "upload missing or duplicated")
    upload = uploads[0]
    require(all(e["mxc"] == "mxc://mux-upgrade.test/" + upload["media_id"] for e in sent),
            "media event did not reference upload")
    data = bytes.fromhex(upload["header"])
    if voice:
        require(data.startswith(b"OggS") and b"OpusHead" in data, "not Ogg Opus")
    else:
        require(data.startswith((b"\x89PNG", b"\xff\xd8")), "not PNG or JPEG")


def photo():
    device("open", BUNDLE, "--relaunch", "--no-snapshot")
    enter()
    tap(wait(lambda: find(snapshot(), "add"), "add"))
    tap(wait(lambda: find(snapshot(), "panel-photos"), "photos"))
    time.sleep(3)
    # Dedicated Simulator with the preseeded image first. Verify its name
    # in the app before sending even when Photos exposes no cell identifier.
    device("press", 66, 368)
    time.sleep(.6)
    tray = "tray-Independent Fixture Photo.png"
    if not find(snapshot(), tray):
        device("press", 364, 100)
    send_staged_photo()


def send_staged_photo():
    wait(lambda: find(snapshot(), "tray-Independent Fixture Photo.png"), "synthetic photo missing")
    state = snapshot()
    require((find(state, "chat-name") or {}).get("label") == "B Second Text", "wrong chat")
    cursor = control("logs")["cursor"]
    tap(require(find(state, "send"), "no media Send"))
    def entries():
        return control(f"logs?from={cursor}")["entries"]
    wait(lambda: any(e["class"] == "send" for e in entries()), "no photo")
    time.sleep(2)
    verify_media(entries(), False)
    print("photo sent once")


def voice(app):
    cursor = control("logs")["cursor"]
    subprocess.run(["bun", "--no-env-file", Path(__file__).with_name("voice.mjs"), app], check=True)
    verify_media(control(f"logs?from={cursor}")["entries"], True)
    print("voice sent once")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("case", choices=("scroll", "photo", "space", "voice"))
    parser.add_argument("--app", type=Path, default=Path(__file__).resolve().parents[3] / "apps/multiplexer")
    parser.add_argument("--previous", type=Path)
    parser.add_argument("--candidate", type=Path)
    args = parser.parse_args()
    case = args.case
    if case == "voice":
        voice(args.app)
    elif case == "scroll":
        scroll()
    elif case == "photo":
        photo()
    else:
        space_upgrade(args.previous, args.candidate)
