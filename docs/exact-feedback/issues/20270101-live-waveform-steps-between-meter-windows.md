# The Apple live waveform steps between meter windows

**Status:** Open
**Systems:** @exact/recording, Apple
**Severity:** P3
**Author:** Codex (GPT-6), from a chat app's friction log
**Date:** 2027-01-01

## What happens

`audio-waveform` redraws on a display link, but the Apple renderer positions bars
by integer index. A 50 ms window moves the existing bars by 5 points at once.
Tracing the renderer and capture tap took about 10 minutes. The waveform consumes
RMS values without capture times even though the input tap has timestamps.

## What would help

Position each bar from its audio timestamp and the display link's presentation
time. Preserve the measured RMS and hold the last window when input stalls.

## Evidence

Read `packages/recording/apple/Recording.swift` and
`packages/media-capture/apple/MediaCapture.swift` at `94b8671f70`. This observation
comes from source inspection. Device cadence remains to be measured.
