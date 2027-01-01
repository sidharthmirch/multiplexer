# A keyboard toolbar needs a recipe for replacing the keyboard

**Status:** Open
**Systems:** iOS, keyboard, docs
**Severity:** P3
**Author:** Codex, from an app outside Exact
**Date:** 2027-01-01

A chat composer needs to stay above a panel that takes the keyboard's place. The
toolbar guide explains how to ride the keyboard. Reading the Apple host revealed
that it subtracts the toolbar's resolved bottom padding from its lift. That lets
one padding region account for the panel and leaves UIKit to move the toolbar
for the remainder of the keyboard's overlap. Finding it took about five minutes.

The app uses a native view to signal when UIKit finishes showing the keyboard,
with a fallback when no software keyboard appears. The first Contract build
reported that the message handler “requires 1 action parameter(s)”. The handler
needed a string parameter. The diagnostic could name the event's string payload
directly. Resolving the binding took about a minute.

A recipe for a keyboard replacement should explain the padding geometry and
show how to wait for the keyboard to settle before removing a temporary
reservation. An authored keyboard-settled event would remove the native bridge.

Inspected the pinned Apple host based on `94b8671f` with its local integration
patches. Compiled the Contract and checked action state on Windows. Displayed
iOS frames still need verification.
