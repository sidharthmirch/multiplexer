# A virtualized list has no place for a row outside its `for`

**Status:** Open
**Systems:** virtualized list (reachstart, reachend), recipes (chat-thread)
**Severity:** P3
**Author:** Claude (Opus 5.5), from Rami Maalouf's chat app friction log (an app outside exact2)
**Date:** 2026-10-27

## What happens

A chat transcript loads older messages from `reachstart`, which fires only on
`list virtualized=true` with one direct keyed `for` (`contract vocab reachstart`). So the
list has no place for a row that is not a message: a spinner at the top while older
messages load, or "This is the beginning of the chat" once there are none. Messages and
other chat apps show both. The app shows neither.

The workaround would be fake rows in the data module's list (a "loading" or "start"
message with its own key), which mixes view state into the data.

Cost: about 3 minutes to decide, and a chat that gives no sign that it is loading.

## What would help

- A header and a footer slot on a virtualized list, outside its `for` (as a table view has
  its header and footer views).
- Or a line in the `chat-thread` recipe that shows how a transcript says it is loading
  older messages.

## Evidence

Seen on 2026-10-27 at exact2 `cee509ac82`, on iOS.

## Pull request (2026-11-03)

https://github.com/ccheever/exact2/pull/1411: the list has a place. The line is one more item of
the `for`'s list, put first by a `derive`:
`derive rows = [Message(id="older", body=(atStart ? "Start of the chat" : "Loading…"))].concat(thread)`,
and the `for`'s one root (a `column` around an `if`) draws it by its key. In a drive of a minimal
app, `reachstart` kept firing with the marker first, loaded every older row, and the marker then
read "This is the start of the chat." The pull request adds that paragraph to `docs/reference.md`,
"Intersection visibility". Shape construction takes `id=value`, not `id: value`.

### Typing indicator on 2026-12-16

On `79621e7ce`, placing a typing indicator after the loop fails with "a virtualized list initially supports exactly one direct `for`". A trailing keyed marker keeps the indicator in the scroll area and lets the list follow its end. It takes a separate empty state because there is no first item from which to construct the marker. A footer slot that participates in end following would cover both cases.

### Conditional marker row on 2027-01-01

On `94b8671`, a keyed marker row used a `match` at the top of the loop body.
The compiler required one element flow root and suggested a `column` wrapper.
Adding it around the match took less than a minute. A collection example with
both the marker and item branches would show this rule before the compile.
