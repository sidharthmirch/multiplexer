# Give the cache recovery command when the iOS build runs offline

**Status:** Open
**Systems:** cli, ios
**Severity:** P3
**Author:** Codex, from an app outside Exact
**Date:** 2026-12-25

At `79621e7` an iOS simulator build ran Cargo with `--locked --offline`.
The cache lacked a required crate. Cargo printed “failed to download
`base16ct v0.2.0`” and “attempting to make an HTTP request, but --offline
was specified”. The CLI repeated the failing compile invocation.

Running `cargo +1.97.0 fetch --locked --target aarch64-apple-ios-sim --target aarch64-apple-ios`
from the app directory populated both caches without changing the lockfile.
When a crate is missing, suggest the fetch command for the pinned toolchain
and selected target. Keep offline builds offline.

The upstream 20260928 fix covers missing sources during locked metadata.
This failure came later, during the offline static library compile.
