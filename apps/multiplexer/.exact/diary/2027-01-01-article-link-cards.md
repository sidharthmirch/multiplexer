surfaces: ios
agent: Codex
task: put article previews ahead of text and render metadata attached to a message

### Rough

- No new framework friction.

### Lean in

- The compiler flagged a fixed-pixel card width that could crowd accessibility text. A rem width capped by the transcript’s existing available width passed the same check.

### Needed

- Kept the existing native module for device previews and attached media.

### Checkpoints

- Contract compilation and synthetic data tests ran on Windows.
- Native layout, image loading and accessibility checks need an Apple host.
