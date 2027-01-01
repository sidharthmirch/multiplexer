surfaces: ios
agent: Codex
task: Keep a draft when dismissing a focused composer.

### Rough

- In an isolated Windows worktree, the Contract check first could not find Cargo, then reported a declared local package as uninstalled. The same command resolved after putting the installed Cargo on the session PATH and linking the existing package folders. This took about two minutes. A preflight that resolves the paths together would help.
- The TypeScript stage reported that the compiler binary “was not kept for other checkouts” and rejected an app manifest key. Selecting the prepared framework checkout with the matching schema and build products fixed both in about a minute.

### Lean in

- The prepared checkout ran the Contract and TypeScript checks from the same command.

### Needed

- Focused composer dismissal: provided.

### Checkpoints

- Editing the Contract: smooth.
- Contract and TypeScript checks: passed after correcting the framework and dependency paths.
