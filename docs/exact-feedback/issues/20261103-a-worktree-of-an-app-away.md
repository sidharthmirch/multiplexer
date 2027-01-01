# A worktree of an app away from the framework checkout cannot build its framework packages

**Status:** Open
**Systems:** exact new, packages
**Severity:** P3
**Author:** Claude (Opus 5.5), from Rami Maalouf's chat app friction log (an app outside exact2)
**Date:** 2026-11-03

## What happens

An app made by `exact new` reaches the framework by relative paths: `exact.mjs` defaults to
`../../../exact/exact2` (`EXACT2` overrides it), and `package.json` names the framework's packages
as `file:../../../exact/exact2/packages/clipboard` and so on. A git worktree of the app's repository
in another folder (one an agent tool made under its own directory) could not build:

- `contract build` said "no exact2 at …/exact/exact2 (no scripts/app-cli.mjs): EXACT2 names the checkout";
- with `EXACT2` set, it said the package `@exact/clipboard` "is declared in … package.json but not
  installed: run `bun install --frozen-lockfile`";
- `bun install --frozen-lockfile` failed: "Could not find folder "file:../../../exact/exact2/packages/clipboard"".

I made a new worktree next to the main checkout, where the relative paths hold.

Cost: about 5 minutes.

Additional evidence from an external worktree: a framework symlink outside the app restored
package installation, but native compilation still rejected the canonical Cargo patch paths.
The documented `update` command regenerated them successfully. Its six generated local-path
changes must be restored before committing the feature. About 5 minutes across both steps.

## What would help

- The packages' paths following `EXACT2` too, or the "not installed" message saying that the
  package's folder does not exist at that relative path.

## Evidence

Seen on 2026-11-03 at exact2 `ed43ad09a0`.

Seen again on 2026-11-03 at `ed43ad09a0`, in another agent tool's worktree: `bun install` failed
with the same "Could not find folder" for six framework packages. The same fix (a worktree next
to the main checkout). About 3 minutes.

## Seen again (2026-11-04, `ed43ad09a0`)

To build an app against a second framework checkout (a local branch), `EXACT2` was not enough:
the app's `Cargo.toml`, `apple/Cargo.toml` and `web/Cargo.toml` name the framework by a relative
path, and the build refused ("[patch.crates-io] must name exact2's vendored …"). After editing them
for the build and back, the next build against the usual checkout failed with "there are multiple
different versions of crate `exact_markdown`": the app's `target/` still held the other checkout's
crates. Moving `target/` aside fixed it, at the cost of a full build. About 15 minutes.

## Evidence (2026-11-07): `EXACT2` is a sixth place

To build against a framework worktree with a local fix, five app files were rewritten (three
`Cargo.toml`, `app.json`'s schema, `package.json`). The first build then stopped at once with
"[patch.crates-io] must name exact2's vendored ..." and printed the old paths, because
`exact.mjs` still named the shared checkout. Setting `EXACT2=<checkout>` fixed it. The message
does not say that `EXACT2` decides which checkout it compares against. About 2 minutes.


2026-11-12 follow-up: in an isolated worktree, EXACT2 alone did not repair the generated cargo paths. update repaired those paths but left package file dependencies at the original folder depth; installed package copies were needed locally. no generated path changes are intended to ship.

## Evidence (2026-12-19, `94b8671`)

In an isolated app worktree, `contract build` failed to open the shared framework's
`target/debug/.cargo-build-lock` with `Operation not permitted`. The launcher clears
`CARGO_TARGET_DIR`, so setting it to a writable directory still tried the shared cache.
Tracing the override took about a minute. Setting `CARGO_BUILD_TARGET_DIR` to a writable
worktree-local directory cleared the lock error and let the full build pass. The launcher
could mention this override when it reports a compiler cache permission error.

The compiler then reported a missing declared framework package and suggested
`bun install --frozen-lockfile`. Cloning the installed packages from the original app
checkout took seconds and let the isolated compiler check pass with zero errors.

The same cache permission error recurred on 2026-12-20 at `94b8671` in another
restricted app worktree. `EXACT2` located the framework, and a worktree-local
`CARGO_BUILD_TARGET_DIR` let the full contract build and type check pass.

## Evidence (2026-12-20, Windows)

`EXACT2` let the launcher find the local framework, while the declared package paths
still pointed outside the isolated worktree. The prebuilt Contract compiler reported
that `@exact/clipboard` was declared and not installed. Copying the framework packages
into the worktree's `node_modules` let Contract build and type generation pass.

## Evidence (2027-01-01, Windows)

The frozen install still resolved local packages against the original relative paths when
`EXACT2` pointed at a valid checkout. A junction at the expected location resolved the
declared packages. During type checking the shared compiler cache attempted to keep
`exact-web-js` without the Windows executable suffix and reported ENOENT. Selecting a
worktree-local copy of `exact-web-js.exe` with its dependency file via `EXACT_WEB_COMPILER`
let the Contract command finish. The package and compiler path adjustments took about
three minutes combined.

A second Windows worktree found the compiler with `EXACT2` and hit the same package
diagnostic. Junctions in the app's local `node_modules` resolved the framework packages
without changing its dependency files. About two minutes.

In another Windows worktree, the app launcher tried to invoke `cargo` despite a usable
local Contract compiler. With Rust outside the shell's path it reported `Executable not
found in $PATH`. Invoking the prebuilt compiler and running the app type check with the
existing web compiler took about two minutes to arrange. Let the launcher accept an
explicit compiler path for both parts of the check.

A later worktree had the same missing declared clipboard package at its first
Contract check. The existing junction and the suggested frozen install resolved
it in about a minute. Reusing the junction let the Contract compile and data
type check pass.

In a separate Windows worktree on the same day, `EXACT2` resolved the framework and
Contract still reported the declared local package as not installed. Junctions inside
the worktree's `node_modules/@exact` pointed directly to the framework packages. The
Contract build and type check then passed without changing the manifest or lockfile.

On 2027-01-01, an isolated Windows checkout had the same missing-package
diagnostic even with a working `EXACT2` checkout. The nearby checkout had a
matching package lockfile. Linking that installation resolved the check in a few
minutes. The launcher could show which package paths still resolve independently.

A separate Windows worktree reproduced the missing-package diagnostic with a valid `EXACT2`.
Linking the declared packages inside that worktree's `node_modules` let the full Contract build
pass without changing the manifest. The diagnostic could say which dependency folder it resolved
and that `EXACT2` leaves declared package paths alone. This cost about two minutes.

A later Windows worktree already had the framework at the path expected by the manifest.
The compiler still required a separate frozen install to resolve the application's local
packages. Its install suggestion worked with the existing checkout and took under a minute.

The same executable-suffix failure also occurred after preparing an independent
framework checkout. The cached Contract compiler produced a plan, and the
prepared checkout's web checker accepted it with `EXACT_WEB_COMPILER` pointing to
a local copy of the Windows executable and dependency receipt. About two minutes.

On another Windows worktree the Contract compiler ran after resolving Cargo
and the declared packages. The TypeScript stage then reported both a missing
web compiler and an unknown app manifest key. Selecting the prepared framework
checkout with matching schema and build products resolved both. About a minute.
