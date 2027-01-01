surfaces: windows, ios, macos
agent: Codex
task: share the status marks between a list and its detail view

### Rough

- The Windows Contract build found the framework through `EXACT2` but stopped at `contract-use-package` with “package ... is declared ... but not installed”. The declared local package paths still resolve relative to the app checkout, outside the worktree. This cost about two minutes to diagnose and set up worktree-local package links. The diagnostic could name the resolved dependency path and explain that `EXACT2` selects the compiler but leaves local package paths as declared.

### Lean in

- Shared Contract functions kept the symbol and scale rules in one place while preserving the inline image in the list.

### Needed

- Accessible status marks: provided by inline images, hidden decorative images and text labels.

### Checkpoints

- Editing the Contract and using the local harness: smooth.
- Contract build on Windows: rough; see the package resolution entry above.
