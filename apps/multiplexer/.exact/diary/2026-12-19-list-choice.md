surfaces: web
agent: Codex
task: keep a list in sync with its picker

### Rough

The web driver found modal controls but reported "its middle is outside the viewport" on tap. Increasing the height moved the controls farther down (about a minute testing). I kept the data and source checks. A diagnostic naming the offscreen ancestor would help.

### Lean in

A derived comparison of the resource answer and current choice lets the view reuse its loading state and keep matching rows during refresh.

### Needed

None.

### Checkpoints

- editing app.contract: smooth
- contract build: smooth
- web drive: rough (modal taps above)
