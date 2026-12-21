# Contract build can exit without a JSON diagnostic

**Status:** Open
**Systems:** contract, cli
**Severity:** P3
**Author:** Codex, from an app outside Exact
**Date:** 2026-12-20

At `79621e7`, run `bun exact.mjs contract build app.contract --json --errors-only`
while another build is active in the same checkout. Two invocations exited 1
without printing anything after 8.3 and 0.8 seconds. Both overlapped a longer
build. The overlap is an observation. Its role in the failure is unknown.

The ordinary command passed with a warning, then the same JSON command returned
`[]` in 14 seconds. A nonzero exit should always identify the failing stage,
even when the compiler has no diagnostics. An unsuccessful JSON check with
empty stdout and stderr gives a caller no way to decide what to fix.
