surfaces: ios, contract
agent: Codex
task: show a chat app's outgoing text immediately

### Rough

- The Contract wrapper invokes Cargo even when a compiler executable is present. With native builds out of scope, I ran the prebuilt compiler directly and staged the seven local packages at their locked relative paths. The shell's Bun reported “Unknown lockfile version.” The framework-pinned Bun installed them with the lock frozen. Finding the wrapper behavior and staging the packages added about two minutes. A prebuilt-only check that names the pinned Bun and resolves local dependencies would make this repeatable.

### Lean in

- A keyed transcript row and the existing instant scroll command let the pending message render directly in its final layout.

### Needed

- The first displayed frame, keyboard retention and the feel of the short settle still need an iPhone check.

### Checkpoints

- The Bun fixtures cover the first render's styles, the send and draft lifecycle, and the routes that use the existing flight. The prebuilt compiler checks the Contract.
