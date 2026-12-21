surfaces: ios, mac
agent: Codex
task: show a retry action when saved messages fail to load

### Rough

None.

### Lean in

- Both routes use the same screen and can refresh the same resource through its existing load action.

### Needed

- The pinned framework checkout for the Contract build and an Apple host for the native check.

### Checkpoints

- Deterministic coverage for the failure, empty and pending states, retry wiring, and rendering the last loaded rows alongside the error.
