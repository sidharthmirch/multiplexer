surfaces: contract, ios
agent: Codex
task: Verify the quote strip and missing-original chip in a chat transcript.

### Rough

None from Exact.

### Lean in

The Contract error check ran on Windows and returned an empty diagnostic list.

### Needed

- transcript message layout: provided

### Checkpoints

- Verified that three consecutive synthetic replies get compact chips and that one chip becomes a quote when its original appears.
- Native rendering and gestures remain to be checked on a Mac.
