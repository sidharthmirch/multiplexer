surfaces: ios, mac
agent: Codex
task: show a read-only footer when chat permission is denied

### Rough

- No new framework friction.

### Lean in

- The composer component can swap its slot for a status label while reusing the existing transcript and reply views.

### Needed

- Room send permissions: by hand through the existing native client module.

### Checkpoints

- Contract compilation and synthetic composer tests ran on Windows.
- Native appearance and permission-change checks need an Apple host.
