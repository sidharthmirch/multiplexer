surfaces: ios
agent: Codex
task: keep saved inbox choices consistent across refreshes and sign-out

### Rough

- A standalone Swift typecheck failed with `cannot find type 'ExactDataKey' in scope`. Finding the generated typed keys and module composition took about two minutes. The host generators supplied both for a device-SDK typecheck. A documented native-module check command would make the generated inputs discoverable.

### Lean in

- Resource pending and failure states keep retained answers available while a separate task waits for a settled result.

### Needed

- Account-scoped refresh state: provided.
- Authoritative membership confirmation: by hand through the app's native module.

### Checkpoints

- Editing the Contract and data source: smooth.
- Compiling the Contract with the pinned local dependencies installed: smooth.
- Checking native Swift against the device SDK: rough (generated inputs, above).
