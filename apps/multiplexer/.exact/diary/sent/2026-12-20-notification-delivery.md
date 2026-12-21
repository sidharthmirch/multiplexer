surfaces: ios
agent: Codex GPT-6
task: clear delivered alerts when viewing a conversation and keep history quiet

### Rough

- Checking the host notification delegate took about two minutes. Its foreground callback requests a banner and list entry even for a visible conversation. There is no foreground presentation filter. A native delegate adapter can forward taps and unrelated requests. A per-session willPresent filter would remove that adapter.
- Two overlapping contract checks exited 1 with no output in JSON errors-only mode. They cost about ten seconds plus diagnosis. Running the ordinary check and then repeating the JSON check succeeded. A nonzero exit should identify what failed even if there are no compiler diagnostics.

### Lean in

- A resource can watch app activation separately from the chat timeline. It can repeat cleanup without waiting for a new message or a read receipt.

### Needed

- notifications: by hand, including push registration and a service extension

### Checkpoints

- editing app.contract and app.ts: rough, two silent exits before the clean check
- notification delivery: the native host fixture distinguishes taps, late foreground arrivals and alerts for a different conversation
- iOS verification: 20 tests passed, with no findings in light and dark appearances or overflow across 22 screens at the largest text size
