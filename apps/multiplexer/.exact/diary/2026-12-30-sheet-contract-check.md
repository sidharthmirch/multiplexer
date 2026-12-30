surfaces: ios, mac
agent: Codex
task: repair a settings sheet and verify it with the prebuilt compiler

### Rough

Two function declarations split a Boolean expression over multiple lines. The
prebuilt compiler said “expected an expression, found end of line” at each
trailing `and`. A neighboring ternary diagnostic showed the outer-parentheses
rule. Reusing that rule for both functions took about a minute. The first two
errors could show the same fix when an operator ends the line.

### Lean in

The prebuilt compiler returned file and column locations in JSON.
Its grouped-list errors showed how to express a footer as one text node, and
the platform warning described how to pair an Apple symbol with a web drawing.

### Needed

- Settings sheet validation: provided by the prebuilt Contract compiler.

### Checkpoints

- Reproduced all three parser errors before editing.
- After those fixes, the compiler exposed the same trailing-operator error in a
  reorder-state derive. The same outer parentheses cleared it.
- The final error check returned an empty diagnostics list. The full diagnostics
  confirmed that the sheet symbols produced no warnings.
