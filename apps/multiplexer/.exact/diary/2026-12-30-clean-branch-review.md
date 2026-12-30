surfaces: ios, macos
agent: Codex
task: verify inbox ordering, archive and deletion marks, and search backfill after login expiry

### Rough

No new Exact issue surfaced.

### Lean in

- The Contract build checked the app against the local framework checkout after the native fixes.

### Needed

- End SDK search work on login expiry through the app's native module.

### Checkpoints

- Contract build passed with no errors. Two warnings refer to unchanged Contract code.
