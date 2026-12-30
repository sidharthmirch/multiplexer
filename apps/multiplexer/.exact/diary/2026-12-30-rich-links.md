surfaces: iOS, macOS
agent: Codex
task: Preserve formatted link labels and show a confirmation for deceptive destinations.

### Rough

- The first prebuilt Contract check rejected a shape default with “expected end of line, found `=`; `==` compares, and only a statement assigns.” It took one compile cycle to move the default into the data projection. A diagnostic explaining that shape fields cannot declare defaults would point to the fix.
- The same check rejected a multiline derive with “expected `{`, found end of line.” The match body needs braces even in a multiline derive. Existing examples showed the braced form.

### Lean in

- The prebuilt compiler reported both syntax errors in one JSON response before any host build.

### Needed

- Dialog and clipboard: provided.

### Checkpoints

- Editing app.contract and app.ts: rough (shape default and match syntax above).
