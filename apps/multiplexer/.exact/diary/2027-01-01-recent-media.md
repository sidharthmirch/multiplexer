surfaces: ios, windows (contract check)
agent: Codex
task: add an opt-in recent media strip to a chat composer

### Rough

A Contract build in an isolated checkout found the framework via its override
but refused a local package as “declared … but not installed”. In this checkout
the frozen lockfile's relative package paths still pointed beside the original
checkout. The contract check needed local package links to the same pinned
framework checkout. It took a few minutes to find the two path mechanisms.
The missing-package diagnostic could explain that the package paths are
independent of the framework override.

### Lean in

The native-view recipe documents the string message and props boundary and the
guarded Photos grant supplies the iOS usage string.

### Needed

- photo and video thumbnails and cancelable original copies: by hand (PhotoKit)
- permission purpose and a separate system picker: provided

### Checkpoints

- Contract check on Windows: rough (see Rough)
