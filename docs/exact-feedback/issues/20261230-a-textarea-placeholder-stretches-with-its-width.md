# Redraw a textarea's placeholder when its width changes on iOS

**Status:** Open
**Systems:** ios
**Severity:** P2
**Author:** Claude, from an app outside Exact
**Date:** 2026-12-30

At `94b8671` an empty `textarea` with a `placeholder`, drawn in portrait, shows the placeholder
stretched sideways after the phone turns to landscape: 2.6 times as wide as its letters should be,
the same as the field's new width over its old one. Typing clears it.

`TextArea.draw(_:)` (`host/apple/Sources/ExactKit/IOS/TextAreaIOS.swift:415`) draws the placeholder
into the view's own layer. `makeTextArea` (line 487) leaves the view at UIKit's default
`contentMode`, `.scaleToFill`, and `layoutTextArea` (line 579) sets a new frame without
`setNeedsDisplay()`, so UIKit scales the old picture to the new width.

`f.contentMode = .redraw` in `makeTextArea` should draw it again at each new size, as
`ResizeGripIOS` and `ControlsIOS` do. Not tried. An app cannot do this from a contract file; a
new `key` on rotation would remount the field and drop its focus.
