surfaces: ios
agent: Codex
task: keep membership controls usable while a list refreshes

### Rough

- From an isolated app worktree, `contract build` stopped at `failed to open: …/target/debug/.cargo-build-lock` with `Operation not permitted`. `CARGO_TARGET_DIR` gave the same error because the Exact launcher discards it for compiler builds. About a minute to trace where the lock path came from. `CARGO_BUILD_TARGET_DIR` directed Cargo to a worktree-local cache and the full check passed. Documenting that override would help.
- The compiler reported a declared framework package as missing and prescribed `bun install --frozen-lockfile`. The manifest's `file:` paths are relative to the original checkout. Cloning the installed packages into the isolated worktree took seconds and resolved the error. Resolving the framework's local packages through the selected checkout would help.

### Lean in

- The compiler ran directly against the app contract and returned a JSON diagnostics array.

### Needed

none

### Checkpoints

- editing action and picker contracts: smooth
- contract build: rough (shared compiler cache and local package resolution)
