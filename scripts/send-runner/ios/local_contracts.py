"""Run the existing authored iOS suite once against a seeded local test server."""
import argparse
import os
from pathlib import Path
import re
import subprocess
import tempfile
import uuid

ROOT = Path(__file__).resolve().parents[3]
APP = ROOT / "apps/multiplexer"


def localize(source, port, dead_port):
    if not (1024 <= port <= 65535 and 1024 <= dead_port <= 65535 and port != dead_port):
        raise ValueError("need distinct loopback ports")
    for old, new in (("matrix.org", f"http://127.0.0.1:{port}"),
                     ("multiplexer.invalid", f"http://127.0.0.1:{dead_port}"),
                     ("multiplexer-no-such-user", "test1")):
        if old not in source:
            raise ValueError("review changed auth cases before running")
        source = source.replace(old, new)
    return source


def contracts(port, dead_port):
    result = {}
    for path in sorted(APP.glob("*.test.contract")):
        source = path.read_text()
        if path.name == "app.test.contract":
            source = localize(source, port, dead_port)
        elif 'tap "sign-in"' in source:
            raise ValueError(f"review new login in {path.name}")
        for line in source.splitlines():
            if 'type "server"' in line and not re.fullmatch(
                    r'\s*type "server" "http://127\.0\.0\.1:[0-9]+"', line):
                # Help and sample only assert the typed value. Keep their
                # expectations in sync without ever typing a public hostname.
                if 'type "server" "example.org"' not in line:
                    raise ValueError(f"nonlocal server in {path.name}")
        result[path.name] = source.replace('"example.org"', f'"http://127.0.0.1:{port}"')
    if "app.test.contract" not in result:
        raise ValueError("missing auth tests")
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("sim", type=uuid.UUID)
    parser.add_argument("port", type=int)
    parser.add_argument("dead_port", type=int)
    args = parser.parse_args()
    suite = contracts(args.port, args.dead_port)
    # Long worktree-based TMPDIRs overflow the 103-byte Darwin socket path.
    with tempfile.TemporaryDirectory(dir="/tmp", prefix="mx-") as tmp:
        paths = []
        for name, source in suite.items():
            path = Path(tmp) / name
            path.write_text(source)
            paths.append(path)
        subprocess.run([ROOT / "scripts/mx-lock.sh", "sudu-build", "local-contracts", "--",
                        "bun", "exact.mjs", "test", "ios", "--sim", str(args.sim).upper(), *paths],
                       cwd=APP, env={**os.environ, "TMPDIR": "/tmp"}, check=True)
