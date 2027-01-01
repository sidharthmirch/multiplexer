surfaces: ios
agent: Codex
task: Show a waiting state for a queued message in a chat app.

### Rough

None in Exact. The Windows checkout needed the declared packages installed before the Contract check.

### Lean in

- The same Contract condition identifies waiting rows in both message views.
- The Contract error check ran on Windows.

### Needed

- Background sending and persistent queue recovery by hand through the native module.

### Checkpoints

- Editing the view and native state mapping worked smoothly.
- Contract error check passed on Windows. Native checks are pending.
