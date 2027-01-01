# Pinned Exact integration

`mux-integration.patch` is the source difference from public upstream commit
`94b8671f70fe2e25b307a40e7fce66dc27c9f802` to the validated local integration
`8536d208c40f97be3f132ea266d5029e2e3c10ba`. It preserves scroll return, keyboard
toolbar, navigation tint, recording levels, archive packaging and Mac toolbar
behavior. Its Apple live recording waveform uses the audio and display clocks to
move rounded bars between meter windows. It includes the existing focused
framework tests and a standalone waveform timing test in
`packages/recording/test/waveform.swift`.

`mux-observe.patch` adds the upstream feedback command from `b5e3ba3b8` to the pinned compiler and Apple and web runtimes. It adds privacy filtering before storage and includes the native and web exporter tests.

`mux-scroll-return.patch` follows the touched scroll view through a drag, including in presented sheets. It records the first stalled vertical drag on each scroller after a foreground return, even after the first eight ordinary samples, and checks active gestures again after dispatch. It leaves UIKit gesture state alone.

`mux-home-indicator.patch` keeps an iPhone touch that begins in the bottom 22 points of the Home indicator safe area at the window. This prevents an outgoing Home gesture from starting row and scroll recognizers underneath it. The strip shrinks with the actual bottom inset and disappears on phones without that inset. Other touches, accessibility hit tests and iPad behavior are unchanged.

Prepare a fresh source checkout with `bun scripts/setup-exact.ts <new-directory>`.
The command checks the patched Git tree against
`fbc11b0a30dbc8a6157ce74fb348cc3e6b450e8e`, so it does not depend on the local
integration commit being published upstream. It refuses an existing destination.
The integration remains an uncommitted patch for inspection; the shared maintainer
checkout is not modified. Run Exact's setup in the resulting directory afterward.

The framework-derived patch is distributed with Exact's MIT license in `LICENSE`.
The application source retains its repository license.
