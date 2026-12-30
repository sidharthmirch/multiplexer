# An app checkout at another depth cannot build: EXACT2 does not cover the Cargo paths

**Status:** Open
**Systems:** exact.mjs, Cargo patches
**Severity:** P3
**Author:** Claude (Opus 5.5), from Rami Maalouf's chat app friction log (an app outside exact2)
**Date:** 2026-11-02

## What happens

An app made with `exact new` names the framework checkout by relative paths in three places:
the workspace's `[patch.crates-io]` in `Cargo.toml`, and the `apple/` and `web/` crates'
dependencies. A second git worktree of the app at another folder depth (a tool made it in its
own folder) cannot build. `exact.mjs` said "no exact2 at <path>: EXACT2 names the checkout",
which was clear, but with `EXACT2` set the build still failed on the workspace's patches, then
on `apple/Cargo.toml`. A symlink at the path the relative paths expect did not pass either: the
patch check compares paths without following symlinks (`outsideWorkspaceProblems` uses
`resolve`, while `pathFrom` uses `realpathSync`), so it printed the same "must name exact2's
vendored ..." refusal. The paths were edited by hand and kept out of git. Cost about 10
minutes and four builds. A worktree next to the first checkout (the same depth) builds.

## What would help

`EXACT2` covering the Cargo paths too (for example written into a generated, ignored file),
or the patch check following symlinks as `pathFrom` does, or the refusal naming the other two
files that need the same change.

## Evidence

Seen on 2026-11-02 at exact2 `ed43ad09a0`.

## Pull request (2026-11-02)

https://github.com/ccheever/exact2/pull/1346 (fixes part of it): the patch check compares paths through symlinks. A checkout at another depth still needs its own Cargo paths: a design question.

## More evidence (2026-11-03)

Seen again in a new worktree of the app: `exact.mjs` stopped at "no exact2 at …", and with
`EXACT2` set the build stopped on the workspace's patches, then on `apple/Cargo.toml`. A symlink at
the expected place passed the patch check but failed later: "compiler input has no captured source
identity: <symlinked path>/packages/child-process/exact.json". The app's `package.json` names the
framework's packages by the same relative path, so `bun install` cannot install them there either.
Absolute paths in the three `Cargo.toml` files, kept out of git, worked. About 10 minutes and
three builds. Seen at exact2 `ed43ad09a0`.

A git worktree made by a desktop tool under `~/.t3/worktrees/<project>/<name>/` (not a sibling
of the main checkout) failed before the Cargo check: `bun install --frozen-lockfile` cannot find
the four `file:../../../exact/exact2/packages/...` packages in `package.json`, so `contract
build` refuses `use … from "@exact/clipboard"` as not installed. `EXACT2` does not change those
paths. A symlink to the framework's parent folder beside the worktrees fixed the install, then
`ios` refused the app: the patch check wants the path from the real folder
(`../../../../../../Documents/code/...`), with `EXACT2` set to the symlinked path too (PR #1346,
open, is not in `ed43ad09a0`). The branch moved to a worktree beside the main checkout and built
there from scratch. About 15 minutes and a cold build. The `package.json` paths are not covered
by PR #1346.

At `ed43ad09a0`, in a second worktree at another depth, `bun exact.mjs update` rewrote the paths
in `Cargo.toml`, `apple/Cargo.toml` and `web/Cargo.toml`, but not `package.json`'s `file:` paths
to the framework's packages: `bun install --frozen-lockfile` then failed with `Could not find
folder "file:../../../exact/exact2/packages/clipboard"`. The paths were edited by hand and kept out
of git (`git update-index --skip-worktree`), with `bun.lock`. About 5 minutes.

## Source-only preparation (2026-11-05)

Preparing a clean framework worktree at `d0d66b1` required checking the supported
path-refresh command before execution. `app-cli.mjs` maps `update` to `new --update`;
`exact.mjs` then calls both `createApp` and `contract fmt --uses`. The latter can require
compiler preparation in a fresh checkout. About three minutes of source lookup; no update
or build was run. This is scheduling/documentation evidence for dependency refresh, not a
new reproduction of the earlier path failure. The command card could name the compiler step.

## Upstream checkout migration (2026-11-09)

Reproduced at `expo/exact` `94b8671f70fe2e25b307a40e7fce66dc27c9f802`: `exact new <app> --update` refreshed the launcher, manifest schema and Rust dependency paths, but seven `package.json` file dependencies still named the previous checkout. Updating those paths and running `bun install` refreshed the lockfile. Contract compilation passed. The updater could refresh or report these package references too.

Additional evidence (2026-11-07, exact2 `f53339adc8`): a new app checkout at the usual depth had its Cargo paths and `exact.mjs` on one framework checkout and its `package.json` packages on another. The first build failed at a package's Swift with an empty "did not compile:" message (finding 153). Pointing `package.json` at the same checkout fixed it. One switch for every framework path would have avoided it.

## More evidence (2026-11-09)

Moving an existing app to another framework checkout with `bun exact.mjs update`: Cargo
paths, `exact.mjs` and the generated AGENTS block pointed at the new checkout, but all
seven `package.json` `file:` dependencies stayed on the previous one. Found by inspecting
the generated diff before the first build; corrected by hand and reinstalled. About two
minutes. Seen at framework `94b8671f7`.


2026-11-12 follow-up: in an isolated worktree, EXACT2 alone did not repair the generated cargo paths. update repaired those paths but left package file dependencies at the original folder depth; installed package copies were needed locally. no generated path changes are intended to ship.

2026-11-14 follow-up at `b46687753f73fbe3473e661d59657592bb5b7572`: the relative
framework path was a symlink to the canonical checkout. A successful Cargo compile then
failed source capture for `packages/child-process/exact.json`. Regenerating integration
paths exposed cached Rust types compiled through the other path (`expected
exact_markdown::style::Styled, found Styled`). Package paths also needed alignment.
Canonical integration/package paths and an isolated Cargo target are the local build
workaround. Investigation and attempted builds cost about five minutes before the clean
build. Canonicalizing dependency identities before compilation would prevent this mismatch.

## 2026-12-07 follow-up

From an isolated git worktree, pointing `EXACT2` at the prepared framework
checkout reached `contract build`. It reported that a declared
`@exact/clipboard` package was not installed and suggested
`bun install --frozen-lockfile`. The app's file dependencies still pointed
below a different worktree root. About one minute to diagnose. Validation
moved to the already provisioned sibling checkout. A shared resolution rule
would let the launcher and package lookup resolve the same framework root.

On 2026-12-09 the pinned compiler rejected the installed clipboard package's
origin declaration. Both used a valid spelling for their own revision. A sibling
worktree with matching packages built. Aliasing the framework into the same
layout first failed source identity capture for the child-process manifest.

## 2026-12-20 follow-up

The missing-package diagnostic in a fresh worktree recommended
`bun install --frozen-lockfile`. System Bun 1.3.12 returned `Unknown lockfile
version`. Running the same install with the launcher’s pinned Bun 1.4.2
resolved it in under a minute. The install hint could name the pinned executable
when the framework has already selected a different Bun.

## 2026-12-30 follow-up

A Contract-only check at `94b8671f7` needed the prebuilt compiler because the
wrapper invokes Cargo even when the executable exists. About two minutes went
into tracing that behavior and staging seven local packages in the directory
layout the frozen lock expected. The pinned Bun completed the install and the
lock stayed byte-for-byte identical. A prebuilt-only option could use the
selected Bun and resolve the local package paths with the framework root.
