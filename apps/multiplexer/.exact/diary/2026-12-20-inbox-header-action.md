surfaces: ios, macos
agent: Codex
task: add a phone header action

## Rough

- The contract build stopped at `target/debug/.cargo-build-lock` with `Operation not permitted` in a restricted app worktree. It took about a minute to confirm that the launcher uses the shared compiler cache. A worktree-local `CARGO_BUILD_TARGET_DIR` let the build proceed. The launcher could identify the cache it needs to write and name the override.

## Lean in

- An action prop made the same screen reachable from a second platform's header.

## Needed

- Accessible icon button: provided.

## Checkpoints

- Editing the contract worked with one shared action.
- The contract build passed with a writable cache and the same warning as the baseline.
