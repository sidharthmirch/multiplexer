surfaces: ios
agent: Codex
task: Keep the newest confirmed row when a chat app relaunches.

## Rough

The Contract build found the framework through `EXACT2`, then reported that a declared local package was not installed. The fresh worktree sits at a different depth, so its package paths still point relative to the original layout. Resolving the same local packages in this worktree took about a minute. A setup command that uses the selected framework checkout for package resolution would remove that step.

## Lean in

The data test exercised a fresh JavaScript realm and a separate native visit state against the same synthetic disk snapshot.

## Needed

None.

## Checkpoints

The relaunch regression first lost the newest confirmed row and then passed with the snapshot fix. The Contract build and type check passed on Windows.
