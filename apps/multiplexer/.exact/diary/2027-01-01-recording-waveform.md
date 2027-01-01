surfaces: ios, macos
agent: Codex (GPT-6)
task: Smooth the live recording waveform.

### Rough

- The recording component exposes a live waveform but offers no display timing control. Reading the Apple renderer and capture tap took about 10 minutes. The renderer redraws on a display link, but bar positions change only when a whole meter window arrives. It also reads levels without their capture times. Fractional motion needs a time-aware renderer with the input tap's clock.

### Lean in

- The live waveform already owns a separate meter and draws without updating Contract state.

### Needed

- audio: provided, rough for smooth live metering (see Rough)

### Checkpoints

- Inspect the pinned recording component: rough (see Rough).
- Check the reconstructed source tree: smooth after using Git's LF inputs.
