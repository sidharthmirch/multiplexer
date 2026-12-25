#!/usr/bin/env bash
# runs the preview kind tests with no server, no simulator and no matrix sdk: it stages the real
# RoomSummary, LatestMessages and NewestMessages.Found sources, plus the real preview-kind
# functions cut out of MatrixAccount.swift and MessageActions.swift, beside small stand-ins
# for the few sdk types they name (Stubs.swift), in a small package, and runs XCTest on macOS.
# the package stays in matrix-core/.build, so a repeat run only rebuilds what changed.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
src="$here/../../Sources/MatrixCore"
work="$here/../../.build/offline-preview"
mkdir -p "$work"
# one run at a time: a second one waits, so it cannot restage the sources mid-build.
# not lockf(1), which takes an open descriptor only from macos 15. the lock outlives python, as fd 9 is the shell's.
exec 9>"$work/lock"
python3 -c 'import fcntl; fcntl.flock(9, fcntl.LOCK_EX)'
stage="$(mktemp -d "${TMPDIR:-/tmp}/preview-kind-offline.XXXXXX")"
trap 'rm -rf "$stage"' EXIT

mkdir -p "$stage/Sources/Staged" "$stage/Tests/StagedTests"
cat > "$stage/Package.swift" <<'PKG'
// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "Staged", platforms: [.macOS(.v14)],
    targets: [.target(name: "Staged"), .testTarget(name: "StagedTests", dependencies: ["Staged"])])
PKG

cp "$src/RoomSummary.swift" "$stage/Sources/Staged/"
cp "$here/Stubs.swift" "$stage/Sources/Staged/"
cp "$here/PreviewKindTests.swift" "$stage/Tests/StagedTests/"
python3 - "$src" "$stage/Sources/Staged" <<'PY'
import re, sys
src, out = sys.argv[1], sys.argv[2]

def lines(name): return open(f"{src}/{name}").read().split("\n")

def cut(name, start, end):
    """The lines from the first one matching `start` to the first later one matching `end` (inclusive)."""
    text = lines(name)
    i = next(n for n, l in enumerate(text) if re.match(start, l))
    j = next(n for n in range(i + 1, len(text)) if re.match(end, text[n]))
    return "\n".join(text[i:j + 1])

# the cache class and Found, above the sdk-bound extension.
news = "\n".join(lines("NewestMessages.swift")[:next(n for n, l in enumerate(lines("NewestMessages.swift")) if l.startswith("extension MatrixAccount"))])
open(f"{out}/NewestMessagesStaged.swift", "w").write(news)
# the newest-message cache, which ListFreshness.swift keeps beside an account-data poller that needs the sdk.
open(f"{out}/LatestMessagesStaged.swift", "w").write("import Foundation\n" + cut("ListFreshness.swift", r"^final class LatestMessages", r"^\}"))
# fillDeleted
deleted = cut("MessageActions.swift", r"^extension RoomSummary \{", r"^\}")
open(f"{out}/FillDeletedStaged.swift", "w").write(deleted)
# fillLast, previewKind and the displayName it reads
last = cut("MatrixAccount.swift", r"^extension RoomSummary \{", r"^\}") + "\n\n" \
     + cut("MatrixAccount.swift", r"^func previewKind\(for content", r"^\}") + "\n\n" \
     + cut("MatrixAccount.swift", r"^func previewKind\(for type", r"^\}") + "\n\n" \
     + cut("MatrixAccount.swift", r"^private func displayName", r"^\}")
open(f"{out}/FillLastStaged.swift", "w").write("import Foundation\n" + last.replace("private func displayName", "func displayName"))
PY
# -c compares contents, so an unchanged file keeps its timestamp and swift does not rebuild it;
# --delete drops a staged file that no longer exists.
rsync -rc --delete "$stage/Sources" "$stage/Tests" "$stage/Package.swift" "$work/"
swift test --package-path "$work" "$@" 9>&-
