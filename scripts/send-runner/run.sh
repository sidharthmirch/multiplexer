#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 2 || $# -gt 3 ]]; then
  echo "usage: $0 <Exact checkout with cached debug contract> <scratch directory> [--baseline-only]" >&2
  exit 2
fi

root=$(cd "$(dirname "$0")/../.." && pwd)
exact=$(cd "$1" && pwd)
scratch=$(cd "$2" && pwd)
target="${CARGO_TARGET_DIR:-$exact/target}/debug"
rustc=$(cd "$exact" && rustup which rustc)
compiler="$target/libcontract.rlib"
if [[ ! -f "$compiler" ]]; then
  echo "missing cached Exact compiler library at $compiler" >&2
  exit 1
fi

# Select the runner and types linked into this compiler, even when the target
# contains several builds of each crate. The metadata query reads the cache.
metadata=$(RUSTC_BOOTSTRAP=1 "$rustc" -Z ls=root "$compiler")
externs=(--extern "contract=$compiler")
for crate in exact_runner exact_kernel exact_plan exact_js_value serde_json; do
  artifact=$(awk -v name="$crate-" 'index($2, name) == 1 { print $2; exit }' <<< "$metadata")
  if [[ ! -f "$target/deps/lib$artifact.rlib" ]]; then
    echo "missing the cached $crate used by $compiler" >&2
    exit 1
  fi
  externs+=(--extern "$crate=$target/deps/lib$artifact.rlib")
done

run=$(mktemp -d "$scratch/mux-send-runner.XXXXXXXX")
trap 'rm -f "$run/runner"; rmdir "$run"' EXIT
cd "$run"
"$rustc" --edition=2024 "$root/scripts/send-runner/main.rs" -L "dependency=$target/deps" "${externs[@]}" -o "$run/runner"
"$run/runner" "$root/apps/multiplexer/app.contract" "$root/scripts/send-runner/native.ts" "${@:3}"
