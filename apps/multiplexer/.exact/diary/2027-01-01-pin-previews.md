surfaces: ios, macos
agent: Codex
task: Show counts and media previews on pinned chats

### Rough

- In an isolated Windows worktree, `EXACT2` found the framework, but the compiler reported that `@exact/clipboard` was declared and not installed. Its frozen-install suggestion still relies on the old relative paths. Linking the framework packages into the app's local `node_modules` let the gate run. About two minutes. Resolving the framework's own local packages from the override would avoid the setup detour.

### Lean in

The grid can derive its presentation from the existing room summaries.

### Needed

- A package path override for isolated worktrees (existing finding).

### Checkpoints

- The Windows Contract compiler ran. The Apple layout checks are pending.
