# Identify the offscreen ancestor when tapping a modal route on web

**Status:** Open
**Systems:** Web test driver, navigation
**Severity:** P3
**Author:** Codex, from an app outside Exact
**Date:** 2026-12-19

At `94b8671f7`, opening a modal form directly with `at` and waiting for data lets a test type into the field. Tapping Cancel reports “its middle is outside the viewport”. The reported midpoint moves from y=1758 at height 900 to y=4758 at height 2400. A picker row on another modal route also lands below the viewport.

Include the enclosing navigation layer and scroll container in the diagnostic so the author can tell whether scrolling the content would reach the control.
