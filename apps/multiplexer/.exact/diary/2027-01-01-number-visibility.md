surfaces: iOS, Windows compiler
agent: Codex
task: apply one visibility rule across a chat app

### Rough

- A fresh worktree's Contract build reported that its declared local package was missing. The suggested frozen install then could not find the relative framework packages, even with EXACT2 pointing to a valid checkout. About a minute to diagnose. A scoped junction lets the frozen install find the checkout. Resolving local packages against EXACT2 would avoid it.
- On Windows, Contract's type check reported that the web compiler could not be kept because the path it tried had no `.exe` suffix. The compiler existed and had successfully built. A worktree copy of the executable and dependency file, selected by EXACT_WEB_COMPILER, passed the check. About two minutes. The shared compiler lookup could use the platform's executable suffix.

### Lean in

- The same grouped sheet renders account settings and a selected subset with a native switch. The compiler identified the grouped-list footer placement and suggested a legal form.

### Needed

- grouped settings and switches: provided
- account preferences: by hand in the native module

### Checkpoints

- Compiled the settings routes and type checked the data seam on Windows.
- Exercised the switch, bulk mutation, stale-login refusal and draft preservation with synthetic app tests. Native layout still needs an iPhone Simulator drive.
