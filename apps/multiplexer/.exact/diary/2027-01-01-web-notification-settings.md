surfaces: ios
agent: Codex
task: Add a Settings entry to pair private notifications.

### Rough

- The Windows Contract command reported `exact-web-js was not kept for other checkouts` and looked for `target/debug/exact-web-js` without `.exe`. Pointing the type check at the cached Windows executable recovered it in about two minutes. The compiler lookup could use the platform suffix.

### Lean in

- A Settings row and confirmation dialog can use the native module without moving the setup text into view state.

### Needed

- Clipboard import with a private native credential: by hand.

### Checkpoints

- Native compilation and iOS verification are pending.
- Contract and data type checks passed with the cached Windows compilers.
