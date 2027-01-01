surfaces: ios, macos
agent: Codex
task: Size a native button symbol and share a cached picture layout across lists

### Rough

- The Contract build could find the framework through its checkout override, then stopped at a `file:` package import with “package … is declared … but not installed.” The frozen install succeeded using existing local package paths. About one minute to identify the checkout and run the install. The compiler's suggested install command worked.

### Lean in

The native button's symbol can be sized separately from its control. The same clipped image component compiles in a pin, a virtualized row and a search result.

### Needed

- Native glass button with separate symbol sizing: provided.
- Clipped circular image layout: provided.

### Checkpoints

- Contract compilation on Windows: smooth after the declared packages were installed.
