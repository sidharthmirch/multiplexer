surfaces: ios, macos
agent: Codex
task: Tune an inbox header, message previews and floating controls

### Rough

- The glass-control guide names `-exact-tint-color` but the compiler refused it on the button with `a native button draws its own -exact-tint-color: write a custom button`. Moving the style to the symbol child compiled. About two minutes. Giving the supported placement in the diagnostic would have avoided the detour.
- The guide did not surface a complete example for inline image runs in an app paragraph. The compiler's inline-image corpus supplied the pattern for sizing and vertical alignment. About three minutes. A short example beside the text and image attributes would have helped.

### Lean in

The existing text paragraph can host image runs and keep the usual wrapping and truncation.

### Needed

- Native glass buttons: provided.
- Inline message images: provided.
- Per-list dividers: by hand using row edges and one hairline in each row.

### Checkpoints

- Editing Contract: rough (native tint placement and inline-image lookup).
- Windows Contract build: smooth after correcting the authored styles.
