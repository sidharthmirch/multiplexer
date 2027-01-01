surfaces: ios, macos
agent: Codex
task: add an optional read-only screen

### Rough

- The first Windows Contract check could not find `cargo` even though rustup was installed in the user profile. Adding its bin directory to the task's PATH took less than a minute. The error named the missing executable. A hint about the standard Windows install directory would have helped.
- The first virtualized collection check rejected an outer `match` with “a `for` in a virtualized list needs exactly one element flow root.” Wrapping the match in a column took under a minute. The diagnostic supplied the fix. An example showing one root around a conditional row would make the rule easier to find before editing.
- The Windows type gate tried to stat `target/debug/exact-web-js` after Cargo built `exact-web-js.exe`. Pointing `EXACT_WEB_COMPILER` to the existing Windows binary let the combined check pass. The initial build and correction took roughly two minutes. Resolving the platform-specific executable would remove the extra setup step.

### Lean in

- The existing navigation stack and persistent switch support a separate read-only screen.

### Needed

- native read-only data: by hand (a Swift module method)

### Checkpoints

- install / first build: rough (Windows PATH, above)
- editing app.contract / app.ts: rough (conditional collection root and Windows type gate, above)
