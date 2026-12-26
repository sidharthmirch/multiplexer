surfaces: ios
agent: Codex gpt-6.3-astra
task: package and verify a storage settings update

### Rough

- The first contract check stayed quiet for over a minute before returning an empty list. I checked the process separately. A phase indicator on stderr would help.
- The iOS build stopped at "failed to download `base16ct v0.2.0`" because the native build used offline mode. Fetching the locked dependencies for both iOS targets and retrying took about a minute. Print the matching fetch command when the cache is incomplete.

### Lean in

- The JSON errors-only result was easy to check once it arrived.

### Needed

- Show the current build phase and a recovery command for missing offline dependencies.

### Checkpoints

- Checked the contract before building the native app.
