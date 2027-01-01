surfaces: ios
agent: Codex
task: share a bottom region between a chat composer, media panel and keyboard

### Rough

The keyboard toolbar guide describes how to place a toolbar above the keyboard,
but I had to trace the Apple host to find that the resolved bottom padding is
subtracted from its keyboard lift. The same trace showed that the keyboard's
animation moves the toolbar separately from the authored layout. That took
about five minutes. A keyboard-toolbar recipe that shows a second surface
sharing the keyboard's space would help.

The first Contract check reported that AddPanel's keyboard event “requires 1
action parameter(s)” even though the action was meant only as a signal. The
native view's message binding passes a string. Accepting the event value and
checking it against the expected signal was the local fix, about a minute.

### Lean in

The Contract check pointed from the native tag's binding to the action prop and
its call site.

### Needed

- keyboard toolbar: provided, rough (see Rough)
- software keyboard completion: by hand (UIKit notification via a native view)

### Checkpoints

- editing app.contract: rough (see Rough)
- Contract error check: smooth after correcting the action binding
