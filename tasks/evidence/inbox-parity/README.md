# INB-03a verification

The Windows baseline was `7ccc1b88`. The fixture extends the fictional sample inbox and uses the regular inbox layout, including its virtual list, pin grid and remembered shortcut. It has a group collage, a muted photo update, a long sender preview, a bare WhatsApp sent mark, a long name with emoji, missing photos, a merged chat, a manually unread chat and an archived row.

## Matched iPhone captures

From the candidate checkout, stage the same fixture into two disposable worktrees. Use the same linked Exact Apple revision for both builds. The staging command writes temporary changes to the target app and supplies a synthetic session without the Matrix module. Keep both staging worktrees out of release builds.

```sh
bun tasks/evidence/inbox-parity/fixture.ts /path/to/baseline-worktree 2 12
bun tasks/evidence/inbox-parity/fixture.ts /path/to/candidate-worktree 2 12
```

Use fresh simulator storage, a fixed clock at `2026-12-20T14:30:00Z`, UTC, dark appearance, English, the Inbox shortcut selected and the keyboard hidden. Record both build SHAs, the Exact revision, simulator model and OS, safe area, point dimensions, image scale and Dynamic Type. Run the comparison at 393 pt for Medium and Large, repeat with three pins, and check the line at the top of the list with zero pins. Use a fresh staging worktree for each variant. At 320 pt compare the four-item bar and repeat with an empty shortcut. Check light mode, accessibility text, Reduce Transparency and VoiceOver on the candidate.

Measure title and compose alignment, 80 pt row pitch, 46 pt avatars, the first six dividers, wrap after inline prefixes and the bottom controls. The 393 pt bar targets a 253 × 48 pt capsule with 8 pt side gaps. The 320 pt bar targets a 208 × 48 pt capsule with 6 pt side gaps. Confirm the final row can scroll clear and the list shows no divider between pins and row one. Check the preview on macOS because the row component is shared.

Stage both revisions with `2 180` for scroll comparisons. Use the same simulator, builds and gesture timing, and compare slow drags, fast flicks, pull and return, and the first drag after a search return or compose dismissal. Record runs per revision, frame pacing and late frames. Verify no regression relative to baseline before calling the native check complete.

## Pin status and balloons (INB-03b)

Stage with six pins to see both rows, two media balloons, a muted count, an overflowing mention count and the manual unread dot beside a long name. Use zero through six pins to check centering and the transition to the second row. At 320 pt and accessibility sizes, check that the complete name and exact counts are spoken and the visible caption and badge fit their cell. Check selection, tap, long press, unpin and reorder using the synthetic inbox or test accounts. Compare balloon placement, lifetime and dismissal with the moving reference before claiming parity.

## Compose and group pictures (INB-03c)

Stage the three-pin fixture for the 80 pt, four-person Studio crew pin. Search for “Studio crew” and compare the same faces in the 46 pt result. Stage with zero pins to see Studio crew, the three-person table group and the two-person hikes group in the list. Check the lower-right badges, initials for an unpictured direct chat, fixed avatar dimensions, and VoiceOver labels. In the matched 393 pt stills, measure the compose symbol against the 20 pt visible-ink target and hit-test the edge of the 44 pt circle.

Use the 180-row fixture for the matched scroll runs above. With a synthetic Matrix fixture that has pre-cached thumbnails, verify that a real room photo takes precedence and that removing or changing a joined member's picture updates the collage in an open Search. Check the initials fallback with one cached face and after hiding a WhatsApp line. Reopen offline and check that the warm inbox has initials until a live projection validates membership and visibility. Inspect network activity for member or thumbnail requests during these checks.
