#!/usr/bin/env bash
# downloads the pinned matrix-rust-sdk swift bindings, checks the binary against
# the checksum in the release's Package.swift, and copies the sdk and matrix-core
# into the exact app's native module folder. when scripts/build-matrix-sdk-macos.sh
# has built the macos slice, the xcframework gets it beside the released ios slices.
# the download is kept in one per-user cache (MUX_SDK_CACHE moves it), so a new
# worktree only clones it.
set -euo pipefail

version="26.10.27"
checksum="a44ed51afdf6a65d07801eddfb8eec8ff084776862ebd4de0f4c0ff887b8fc7e"
repo="https://github.com/element-hq/matrix-rust-components-swift"

root="$(cd "$(dirname "$0")/.." && pwd)"
vendor="$root/vendor/matrix-sdk/$version"
modules="$root/apps/multiplexer/modules/apple"
cache="${MUX_SDK_CACHE:-$HOME/Library/Caches/mux/matrix-sdk}"
entry="$cache/$version-$checksum"
zip="MatrixSDKFFI.xcframework.zip"

# the zip must match the pinned checksum, and what was unpacked and cloned from it
# must not have changed since.
entry_is_good() {
  [ -f "$entry/$zip" ] && (
    cd "$entry" &&
      echo "$checksum  $zip" | shasum -a 256 -c --status - &&
      shasum -a 256 -c --status unpacked.sha256 &&
      [ -d src/.git ] && [ -z "$(git -C src status --porcelain)" ]
  )
}

# a killed setup cannot remove the folder it was filling: drop those a day old, which nothing fills now.
if [ -d "$cache" ]; then
  find "$cache/" -mindepth 1 -maxdepth 1 -type d -name '.fill.??????' -mmin +1440 -exec rm -rf {} + || true
fi

if [ ! -d "$vendor/unpacked/MatrixSDKFFI.xcframework" ] || [ ! -d "$vendor/src" ]; then
  mkdir -p "$cache" "$vendor"
  tmp=""
  trap 'rm -rf "$tmp"' EXIT
  if ! entry_is_good; then
    # fill a folder beside the entry and rename it into place, so the entry is never half filled.
    tmp="$(mktemp -d "$cache/.fill.XXXXXX")"
    if [ -e "$entry" ]; then
      echo "the cached sdk in $entry is damaged: downloading it again" >&2
      mv "$entry" "$tmp/damaged" 2>/dev/null || true
    fi
    mkdir "$tmp/entry"
    curl -fsSL -o "$tmp/entry/$zip" "$repo/releases/download/$version/$zip"
    (cd "$tmp/entry" && echo "$checksum  $zip" | shasum -a 256 -c -)
    unzip -q "$tmp/entry/$zip" -d "$tmp/entry/unpacked"
    (cd "$tmp/entry" && find unpacked -type f -exec shasum -a 256 {} + > unpacked.sha256)
    git clone -q --depth 1 --branch "$version" "$repo.git" "$tmp/entry/src"
    # rename(2) fails if another setup published first; mv would move ours inside theirs.
    python3 -c 'import os, sys; os.rename(*sys.argv[1:])' "$tmp/entry" "$entry" 2>/dev/null || entry_is_good
    rm -rf "$tmp"
  fi

  # clone beside vendor's folders and move them in, so an interrupted run leaves no half of one.
  tmp="$(mktemp -d "$vendor/.fill.XXXXXX")"
  cp -cR "$entry/$zip" "$entry/unpacked" "$entry/src" "$tmp/"
  [ -d "$vendor/unpacked/MatrixSDKFFI.xcframework" ] || { rm -rf "$vendor/unpacked" && mv "$tmp/unpacked" "$vendor/"; }
  [ -d "$vendor/src" ] || mv "$tmp/src" "$vendor/"
  mv -f "$tmp/$zip" "$vendor/"
  rm -rf "$tmp"
fi

# the released xcframework has only ios slices; exact's mac build needs a macos one.
framework="$vendor/unpacked/MatrixSDKFFI.xcframework"
if [ -f "$vendor/macos-arm64/libmatrix_sdk_ffi.a" ]; then
  framework="$vendor/combined/MatrixSDKFFI.xcframework"
  if [ ! -d "$framework" ] || [ "$vendor/macos-arm64/libmatrix_sdk_ffi.a" -nt "$framework" ]; then
    rm -rf "$vendor/combined"
    args=()
    for slice in "$vendor/unpacked/MatrixSDKFFI.xcframework"/ios-* "$vendor/macos-arm64"; do
      args+=(-library "$slice/libmatrix_sdk_ffi.a" -headers "$slice/Headers")
    done
    xcodebuild -create-xcframework "${args[@]}" -output "$framework" >/dev/null
  fi
fi

# exact compiles every top-level .swift file in modules/apple into one module
# and links every .xcframework there. it refuses symlinks in the app, so these
# are copies: apfs clones (cp -c), which cost no disk space.
mkdir -p "$modules"
rm -rf "$modules"/sdk-*.swift "$modules"/core-*.swift "$modules/MatrixSDKFFI.xcframework"
cp -cR "$framework" "$modules/MatrixSDKFFI.xcframework"
for f in "$vendor"/src/Sources/MatrixRustSDK/*.swift; do
  cp -c "$f" "$modules/sdk-$(basename "$f")"
done
# rerun this script after an edit in matrix-core.
for f in "$root"/matrix-core/Sources/MatrixCore/*.swift; do
  cp -c "$f" "$modules/core-$(basename "$f")"
done
slices="$(cd "$modules/MatrixSDKFFI.xcframework" && ls -d */ | tr -d / | tr '\n' ' ')"
echo "matrix-rust-sdk $version ($slices) and matrix-core copied into apps/multiplexer/modules/apple"
