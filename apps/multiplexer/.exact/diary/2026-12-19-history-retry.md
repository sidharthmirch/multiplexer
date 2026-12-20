# History retry and preview timing

## Rough
No new framework issues.

## Lean in
A scheduler stub can deliver a preview between row batches and reproduce a stale card.

## Needed
No framework changes.

## Checkpoints
The contract compiled. Tests covered explicit retry, cancellation and a 40-row limit per turn.
