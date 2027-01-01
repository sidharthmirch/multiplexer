surfaces: ios, macos
agent: Codex
task: group message actions and polish composer controls

### Rough

- Verified the swipe gate by reading the Apple host's gesture delegate. The existing view uses `touch-action="auto"` to disarm a bound swipe, but the recipe does not explain how that value and `pan-y` affect the native recognizer. About two minutes. Document the mapping alongside the swipe example.
- The app's Contract command stopped on Windows with `cargo: Executable not found in $PATH` despite a working local compiler binary. About two minutes. Used the prebuilt compiler directly after installing the declared packages. A command option for an existing compiler could avoid that detour.

### Lean in

- The existing focus, motion and appearance bindings let the same controls retain their actions.

### Needed

- Haptics: provided.
- Context previews: provided.

### Checkpoints

- Contract build and app type check: passed on Windows after selecting the existing binaries.
- Editing and focused harness tests: smooth.
