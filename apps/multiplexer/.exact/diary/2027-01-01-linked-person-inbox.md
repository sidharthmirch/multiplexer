surfaces: ios, macos, Windows compiler
agent: Codex
task: use one inbox row for explicitly linked chats

### Rough

- The Contract compiler found the framework checkout via `EXACT2` but reported a missing declared local package in a fresh worktree. The local package paths needed the framework at their expected relative path before the frozen install. Checking those paths in the diagnostic would save about a minute.

### Lean in

- The existing inbox row and room tabs already accept a grouped chat.

### Needed

- Use the existing native module for device-local grouping and room actions.

### Checkpoints

- Windows Contract compile and type check: smooth after the frozen install.
