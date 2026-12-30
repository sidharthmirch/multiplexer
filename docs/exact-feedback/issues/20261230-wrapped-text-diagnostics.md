# Show how to inspect a wrapped label's resolved font and line boxes

**Status:** Open
**Systems:** Apple host, layout diagnostics
**Severity:** P3
**Author:** Codex, from an app outside Exact
**Date:** 2026-12-30

A chat app compared a wrapped card label with two wrapped labels inside list rows. The Contract build had no text layout diagnostics. Reading the kernel's font inheritance and control text code took a few minutes and established only that an absent `font-size` declaration is insufficient evidence of a measurement error.

Add a layout troubleshooting example for inspecting the resolved font, wrapping width and measured line boxes of one label on the Apple host at a chosen Dynamic Type size.
