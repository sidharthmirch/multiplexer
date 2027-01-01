surfaces: ios, macos
agent: Codex
task: review privately associated conversation endpoints

### Rough

- The image docs showed file paths but no revocable in-memory source. Reading the Apple host and raster tests took a few minutes. The tests show data URLs work, but they put the entire image in view state. I deferred private thumbnails. An opaque, revocable image provider and a short example would have answered the transport question.
- The Contract build reported a missing local package even with `EXACT2` pointing at a working checkout. The manifest still resolves its package paths relative to the worktree. I reused a dependency install from a checkout with a matching lockfile. This took a few minutes. A package-path resolution note beside `EXACT2` would have made the setup clear.

### Lean in

- The grouped-list diagnostic pointed directly to a valid footer placement.

### Needed

- private images: missing (an opaque in-memory source with revocation)

### Checkpoints

- Contract error gate: passed after installing the existing local dependencies.
