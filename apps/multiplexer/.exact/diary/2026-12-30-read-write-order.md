surfaces: ios, macos
agent: Codex
task: let a native module order opposing choices

### Rough

None.

### Lean in

- A newest-reply mutation lets a native module accept the next choice while the previous reply is pending.

### Needed

- Per-item write ordering and cancellation: by hand in the native module.

### Checkpoints

- Editing the Contract and data source: smooth.
- Contract build with the local packages installed: smooth.
- The review follow-up kept the existing mutation callback. The native module acknowledges bulk read and unread choices once queued.
