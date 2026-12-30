surfaces: ios
agent: Codex
task: verify a composer height change in a branch integration

### Rough

No new Exact issue surfaced in the contract gate.

### Lean in

- The contract build checked the layout and regenerated the TypeScript declarations in one command.
- The focused contract test checked the composer height and its accessibility scaling alongside the existing app tests.

### Needed

- text entry: provided.
- background work: by hand, using the platform's background task API.

### Checkpoints

- contract build: smooth, zero errors.
- app unit tests: smooth, including the composer layout check.
