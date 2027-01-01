surfaces: ios
agent: Codex
task: correct the generated name and layout of a direct chat

## Rough

After a native data change, the iOS build again compiled the generated vendor
bindings with 95 copied Swift module files. The previously built host packages
finished quickly. About three minutes passed with no module progress after
`host/apple: the app's Swift modules compile as they are now`. I waited for the
build to finish in 3 min 53 s. Caching the unchanged bindings as a separate module would
shorten this step and give the app's Swift changes their own build time.

A notification-preview follow-up triggered the full native rebuild again before
the first authored iOS test. The runner named its log, and the log went quiet
again while compiling the unchanged vendor bindings.

## Lean in

The Contract error gate completed with zero errors before the native rebuild.

## Needed

- views and data: provided

## Checkpoints

- editing app.contract: smooth
- iOS build: rough, unchanged vendor bindings rebuilt
- authored iOS tests: smooth
