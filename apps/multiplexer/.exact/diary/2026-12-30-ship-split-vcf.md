surfaces: ios, macos
agent: Codex
task: combine search, composer and wrapping label changes

### Rough

The review compared wrapped text in a card and in two list rows. The Contract build flagged no text layout issues. A few minutes tracing font inheritance and control text in the kernel showed why the missing declaration alone could not establish a matching defect. A documented way to inspect the measured line boxes and resolved font in an existing layout would have made the comparison easier.

### Lean in

- The Contract build checked all three wrapping label changes and the composer in one pass.

### Needed

- A host layout check at large Dynamic Type sizes for the two list labels if the issue recurs.

### Checkpoints

- Contract returned no errors and two warnings in unchanged code.
