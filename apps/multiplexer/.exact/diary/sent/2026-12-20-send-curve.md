surfaces: ios
agent: Codex (GPT-6.3 Astra)
task: restore the curved path of a sent message

### Rough

- the simulator build went quiet after “launch parts” for over a minute. i checked for active compiler processes before retrying the launch. the final summary showed 140.5 seconds in the arms stage. reporting this stage when it starts would help.
- immediately after a successful build, verify ios reported “the build is older than its sources” for generated out/module.rs. the automatic rebuild cost about 12 seconds. check authored inputs for freshness.

### Lean in

- the frame task lets the horizontal transition start ahead of the vertical spring while the list keeps moving.

### Needed

- independent narrowing and expansion: provided by nested transforms

### Checkpoints

- compared the same short message in earlier and current native recordings.
- measured the left edge moving back 18 points on the simulator, up from 8 points. checked a longer draft and a second focused reply.
- checked dark and light appearances. with reduce motion enabled, the text appeared in its final position.
