# Release outputs invalidate development verification

**Status:** Open
**Systems:** Apple build freshness
**Severity:** P3
**Author:** External app development team (original author unrecorded)
**Date:** 2026-12-09

Start iOS verification against a current development app. Build the release version for the same simulator during the tests. The authored tests pass, but check and relaunch refuse the development bundle because `target/aarch64-apple-ios-sim/release/build/.../out/schema.rs`, `format.rs` and `baked.rs` changed. Product sources stayed identical across those two builds.

A development receipt should track inputs that contributed to its binary and exclude generated outputs for other build profiles.

On 2026-12-11 the same freshness check stopped all native tests after a development-only rebuild. Switching from synthetic to ordinary sources, the verifier built successfully and then treated generated `out/app.hbc`, `out/app.plan` and `out/module.rs` as stale inputs. This also happens without running a release build.

A second 2026-12-11 reproduction on a fresh checkout took 210 seconds for the first simulator build. Before any other build in that checkout, the verifier rejected generated `schema.rs`, `format.rs` and `baked.rs`. Repeating with unchanged sources reached native tests.

### Agent drive on 2026-12-16

On `79621e7ce` changing a fixture made `agent ios` rebuild, then refuse the fresh development app with "out/app.plan changed since ... receipt.json was built". A second drive without edits rebuilt and launched successfully. No release build was involved.

## After an installed simulator drive (2026-12-17)

Switching from an installed test fixture to a longer conversation in agent ios
gave "ios build is stale" for out/app.hbc, out/app.plan and out/module.rs.
The same command with the same fixture worked on retry. About twenty seconds.

Restoring ordinary source files with their original modification times exposed
the opposite problem. Verification ran the old fixture for 192 seconds. Eleven
tests failed, including a missing welcome screen, and the host logged 131
refusals for signed-out resources. The fixture was absent from the source files.
Updating the modification times on the restored files and rebuilding brought
back the welcome screen in both the installed app and the agent. Checking the
content of authored inputs would catch a restore to an older timestamp.

A second session on 2026-12-17 reproduced the first-drive failure on `79621e7ce` after recording an installed development build. The first light-appearance drive rejected generated `out/app.hbc` and its companion outputs as stale. Repeating the same drive without editing sources worked. This cost about forty seconds.

On 2026-12-20, the first verification after a successful simulator build with
`--no-install` reported “the build is older than its sources” for a generated
`out/module.rs`. The automatic rebuild took about twelve seconds and reused
the compiled modules.
