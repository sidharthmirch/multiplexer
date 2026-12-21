surfaces: ios
agent: Codex (GPT-6.2 Sol)
task: show a reset action only when a custom label is set

### Rough

- The launcher worked with `EXACT2` set, but Contract build reported that `@exact/clipboard` was declared and not installed. The generated file dependencies still pointed to the default relative framework path, which was absent in the isolated Windows worktree. About two minutes to locate the local packages and copy them into the worktree's `node_modules`. The launcher could use its framework override for package setup too.

### Lean in

- A boolean prop let the sheet render an entire action section conditionally from the room resource.

### Needed

none

### Checkpoints

- Editing Contract: smooth.
- Contract build and type generation: passed using the local compiler after package setup.
