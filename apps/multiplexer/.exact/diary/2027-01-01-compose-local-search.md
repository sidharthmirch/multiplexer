surfaces: iOS, macOS, Windows compiler
agent: Codex
task: reuse local search in a recipient picker

### Rough

- The first Contract check in an isolated worktree reported a missing declared clipboard package. The existing package-path junction plus a frozen install resolved it in about a minute. The compiler could distinguish missing installed packages from the relative framework paths needed to install them.

### Lean in

- Separate resources let the recipient list render while the directory is still in flight.

### Needed

- Contact authorization and account-scoped recipient lookup: by hand in the native module.

### Checkpoints

- Baseline Windows Contract compile and data type check passed after the frozen install.
- Contract compile and the synthetic resource and navigation tests passed on Windows. iOS and macOS builds and drives are pending.
