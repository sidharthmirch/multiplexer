#!/usr/bin/env bash
# runs the preview kind tests with no server, no simulator and no matrix sdk: it stages the real
# RoomSummary (cut out of MatrixCore.swift), its preview helpers, LatestMessages and NewestMessages.Found sources, plus the real preview-kind
# functions cut out of MatrixAccount.swift and MessageActions.swift, beside small stand-ins
# for the few sdk types they name (Stubs.swift), in a throwaway package, and runs XCTest on macOS.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
src="$here/../../Sources/MatrixCore"
work="$(mktemp -d "${TMPDIR:-/tmp}/preview-kind-offline.XXXXXX")"
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/Sources/Staged" "$work/Tests/StagedTests"
cat > "$work/Package.swift" <<'PKG'
// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "Staged", platforms: [.macOS(.v14)],
    targets: [.target(name: "Staged"), .testTarget(name: "StagedTests", dependencies: ["Staged"])])
PKG

cp "$src/RoomSummaryPreview.swift" "$work/Sources/Staged/"
cp "$here/Stubs.swift" "$work/Sources/Staged/"
cp "$here/PreviewKindTests.swift" "$work/Tests/StagedTests/"
python3 - "$src" "$work/Sources/Staged" <<'PY'
import re, sys
src, out = sys.argv[1], sys.argv[2]

def lines(name): return open(f"{src}/{name}").read().split("\n")

def cut(name, start, end):
    """The lines from the first one matching `start` to the first later one matching `end` (inclusive)."""
    text = lines(name)
    i = next(n for n, l in enumerate(text) if re.match(start, l))
    j = next(n for n in range(i + 1, len(text)) if re.match(end, text[n]))
    return "\n".join(text[i:j + 1])

# the room summary struct, which MatrixCore.swift keeps beside the sdk-free message types it names (Stubs.swift).
open(f"{out}/RoomSummaryStaged.swift", "w").write("import Foundation\n" + cut("MatrixCore.swift", r"^public struct RoomSummary", r"^\}"))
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
swift test --package-path "$work" "$@"
