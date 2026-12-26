# A screenshot drive is silent during native rebuild stages

**Status:** Open
**Systems:** Apple build, simulator drives
**Severity:** P3
**Author:** External app development team (original author unrecorded)
**Date:** 2026-11-12

## What happened

A signed-out screenshot drive announced a native rebuild and its log path, then gave no terminal progress for several minutes. The log showed completed Swift package builds while the command was still pending. Adding a new, not-yet-imported Contract component during that baseline build caused the completed drive to stop with `ios build is stale`. Retrying selected the fast plan path and reached the screen.

The invalidation after an edit is understandable; the missing stage progress made it harder to judge when the build would finish. About three minutes of delay, including a retry. A later comment edit during verification also invalidated the run; that was an authoring mistake and is not a separate defect.

## What would help

Report the current build stage periodically in the command output, and consider refreshing the plan automatically before a drive when only Contract content changed during the native build.

## Evidence

Observed on 2026-11-12 with upstream checkout `8536d208c40f97be3f132ea266d5029e2e3c10ba`. The baseline retry captured the signed-out form and correctly refused a missing help target. No account was used.

## More evidence (2026-11-13)

At `6f4917bda`, a fresh native build seeded the registry cache but still recompiled the framework and module code for several minutes, with long quiet intervals between phase boundaries. Periodic phase progress would distinguish compilation from a stall.

During a native review drive on 2026-11-18, the build log contained only three cache messages for roughly four minutes. The host was compiling the JavaScript bake helper. A start and finish marker in the log for that stage would make the wait diagnosable.

On 2026-12-09, switching the data module from fixture to production made
`verify ios` reject its baked bytecode, plan and module source as newer than
the installed receipt. An explicit `ios` build refreshed the receipt.

On 2026-12-11 with the pinned integration, a fresh simulator fixture reported
82 seconds in Cargo and 74 seconds in the Swift package build, partly overlapping.
After the launch parts message, the build log stayed quiet for over a minute
while the native modules compiled.

On 2026-12-12 a fresh simulator fixture took 103 seconds for the host build before compiling application modules. Reusing the fixture let subsequent view changes skip native compilation.

On 2026-12-12 an iOS archive also stayed quiet for over a minute after Swift
package completion. Active native compiler processes confirmed work continued.

A second simulator build on December 12 also paused after the package completion message. The native compiler was still active, and the final timing attributed 113 seconds to the arms stage.

## Release archive follow-up (2026-12-12)

The optimized Rust build reported 95 seconds and the Swift package reported 116.58 seconds. Compiler processes continued running after both completion messages, with the archive still pending. Showing the active native compilation stage would distinguish progress from a stalled build.

## First drive after a clean install (2026-12-17)

The app was already running on the simulator. The next agent drive printed
only the toolchain selection for over three minutes. The process list showed
a quiet build of the JavaScript bake helper. Announcing this stage on a cold
cache would distinguish compilation from waiting for the simulator.

## Simulator build (2026-12-20)

After the launch parts line, the build produced no output for over a minute
while two Swift compilers were running. The final report attributed 140.5
seconds to the arms stage. Naming that stage at the start would make it clear
that the app still needs to be packaged and installed.

On 2026-12-20 the first contract check took 54 seconds with no progress while
the toolchain compiled. The repeat check took six seconds. A phase indicator
on stderr would make the initial wait easier to distinguish from a hang.

On 2026-12-25 at 79621e7, the initial JSON errors-only check again stayed
silent for over a minute. Its final output was `[]`. Phase names on stderr
would leave stdout available for parsers.
