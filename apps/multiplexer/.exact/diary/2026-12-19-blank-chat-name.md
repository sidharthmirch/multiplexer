surfaces: ios, macos
agent: Codex
task: show a fallback for a chat title made of invisible characters

### Rough
- No framework friction during this task.

### Lean in
- No framework features were used for this change.

### Needed
- Display-name fallback from room metadata already held by the app, implemented in Swift.

### Checkpoints
- A standalone Swift harness passed the blank Unicode, visible Unicode, and phone fallback cases.
