surfaces: ios
agent: Codex
task: Add a link that brings an app to the foreground.

### Rough

- Declaring a URL scheme in the manifest also turns arbitrary incoming paths into native route locations. Reading the bundle generator and cold and warm Swift entry points took about four minutes. A manifest option for activation without navigation would remove the local host patch.

### Lean in

- Both iOS URL callbacks already use the same delivery function.

### Needed

- Activation-only links: by hand with the bundled host patch.

### Checkpoints

- iOS delivery still needs an Apple build and a device check.
