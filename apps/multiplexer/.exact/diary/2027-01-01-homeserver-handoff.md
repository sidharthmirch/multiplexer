surfaces: ios, macos
agent: Codex (GPT-6)
task: Check the contract after a native account change.

### Rough

- In a Windows worktree at a different depth, `EXACT2` found the compiler, but `contract build` reported `package @exact/clipboard is declared … but not installed`. Resolving the package links took about two minutes. A junction from the worktree's `node_modules/@exact` to the selected checkout's packages let the contract pass. The package resolver could use the same `EXACT2` path as the launcher.

### Lean in

- The focused Contract build returned an empty diagnostics list once the packages resolved.

### Needed

- none

### Checkpoints

- Contract diagnostics in a Windows worktree: rough (see Rough).
