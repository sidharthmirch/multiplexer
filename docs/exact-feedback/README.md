# Exact feedback

This folder records each place where building Mux (formerly Multiplexer) with Exact was hard. Its
purpose: Rami and the Exact team can improve the framework. Read this page first.

| What | Where |
|---|---|
| Findings, one file each, in exact2's issue format | [`issues/`](issues/) |
| Raw notes, one file per task, in Exact's diary format | [`apps/multiplexer/.exact/diary/`](../../apps/multiplexer/.exact/diary/); entries already sent are in `sent/` |
| What was sent to the Exact team, and when | "Sent to the Exact team", below |
| The rule that every agent follows | `AGENTS.md`, "Exact feedback: always record it" |

The findings use no app name, server name or account name, so they can go to the
Exact team as they are.

## Findings

This is a dated development archive, not an upstream issue-status dashboard.
"Open" and "fixed" reflect the inspection named in each entry; the framework has
since moved to expo/exact. Preserve the original observations and follow the
current build guide in [CONTRIBUTING.md](../../CONTRIBUTING.md).

Findings 1 to 22 were rechecked against exact2 `cee509ac82` (2026-10-27); 23 to 27 were seen at `1bc4c36cb7` (2026-10-31), where 12 and 15 were seen again (their files have the evidence). On 2026-11-02, 28 was seen at `1bc4c36cb7` 29 at `ed43ad09a0`, and 33 and 34 at `d165f8959f`, with new evidence for 13, 26 and 27; at `ed43ad09a0`, 15 was seen again and 21 is fixed; 30 to 32 and 35 to 41 were seen at `ed43ad09a0`, 17 was seen again, and 13 and 30 have new evidence; 48 to 50 were seen at `ed43ad09a0`, with new evidence for 37; 51 to 56 on 2026-11-03, with new evidence for 13, 26, 27 and 44; 57 to 59 were found while fixing findings in pull requests (first numbered 51 to 53, which were taken); 60 to 63 on 2026-11-03, with new evidence for 4, 41 and 55; 64 to 68 on 2026-11-03, with new evidence for 13, 4, 27, 54 and the virtualized list's strip. 69 to 72 on 2026-11-03, with new evidence for 10 and 26; 73 to 76 on 2026-11-03, with new evidence for 2 and 60; 83 to 85 on 2026-11-03 (77 to 82 are B18 search's, with new evidence for 13 and 26), with new evidence for 61 and the zoom filming finding; 86 on 2026-11-03, with new evidence for the long-press scroll finding. 87 to 89 on 2026-11-03 at `ed43ad09a0`, with new evidence for 13 and 37. 97 to 101 on 2026-11-03 at `574720f370`, while fixing findings in pull requests, with new evidence for 42. 106 and 107 on 2026-11-03 at `ed43ad09a0`, from the transcript's loading line, with new evidence for 29. 108 to 110 on 2026-11-03 at `ed43ad09a0`, from Remind Me. 119 on 2026-11-03 at `ed43ad09a0`, from Merge Chats, with new evidence for 55. 120 on 2026-11-04 at `ed43ad09a0`, from the UI faults, with new evidence for 55 (its cause, and a local fix), 76 and 106. 90 and 91 on 2026-11-03, with new evidence for 26. 93 to 95 on 2026-11-03 (Send Later; 92 is the GIF task's), with new evidence for 26 and 61. 92 on 2026-11-03, with new evidence for 61. On 2026-11-03 (a jump count task), new evidence for 13 and 19. 102 to 105 on 2026-11-03 at `ed43ad09a0` (a camera), with new evidence for 37 and 46. 117 and 118 on 2026-11-03 at `ed43ad09a0` (push on the Simulator), with new evidence for 46.

Later-lane evidence (2026-11-04): communities and Requests, finding 122; New Space, findings 1, 2 and 52; preview checks, finding 40; verification exit status, finding 121.

| # | Finding | Cost | Severity | File |
|---|---|---|---|---|
| 204 | Registered custom URL schemes always go to navigation. | About 4 min | P3 | [activation-only URL schemes](issues/20270101-activation-only-url-schemes.md) |
| 1 | Each Swift edit compiles all of `modules/apple` again, including a vendor's 2 MB of bindings. Simulator builds on 2026-12-20 took 91.5 to 118.1 seconds in the arms stage. Further evidence on 2026-11-04 and 2026-11-12. | 31 to 42 s for each edit; branding rebuild: arms 95.8 s; self-hosted configuration rebuild: modules 79.7 s; 2027-01-01 Simulator build: 3 min 53 s total | P2 | [module-swift-recompiles-vendor-bindings](issues/20261027-module-swift-recompiles-vendor-bindings.md) |
| 2 | An authored test cannot read a secret, so `verify` never reaches the screens behind a sign-in. | A text-size bug that `verify` missed | P2 | [authored-tests-cannot-read-a-secret](issues/20261027-authored-tests-cannot-read-a-secret.md) |
| 3 | A native module can use only real files in `modules/apple`: no links, no local Swift package. | About 20 min, then a copy step after each edit | P3 | [module-swift-only-from-modules-apple](issues/20261027-module-swift-only-from-modules-apple.md) |
| 4 | A native module cannot keep a secret in Exact's store, so its Keychain items outlive a fresh drive. | A test device left signed in on the server | P3 | [native-module-has-no-secret-store](issues/20261027-native-module-has-no-secret-store.md) |
| 5 | The editor cannot resolve native module Swift, so every line shows an error. A standalone iOS SDK typecheck also needs generated host inputs. | No quick feedback while editing, about 2 min to find the generators | P3 | [editor-cannot-resolve-module-swift](issues/20261027-editor-cannot-resolve-module-swift.md) |
| 6 | `state` prints the value that a password field is bound to. | A password can reach the agent's output | P3 | [agent-state-prints-a-password](issues/20261027-agent-state-prints-a-password.md) |
| 7 | A `role="status"` readout holding a `progress` is hidden from the iOS bar, with no warning. Fixed in PR #1358 (open). | About 5 min | P3 | [ios-bar-hides-a-status-readout-with-progress](issues/20261027-ios-bar-hides-a-status-readout-with-progress.md) |
| 8 | An app cannot say that it runs on iOS only. | Web tests fail | P3 | [an-app-cannot-say-it-runs-on-ios-only](issues/20261027-an-app-cannot-say-it-runs-on-ios-only.md) |
| 9 | The native-module recipe leaves out the module's folders, its Swift mode, how `clock data` treats `later`, and how to hand the view a file the module wrote. Additional evidence on native view isolation on 2026-12-20. Partly fixed in PRs #1341 and #1359 (open). | About 20 min | P3 | [native-module-recipe-gaps](issues/20261027-native-module-recipe-gaps.md) |
| 10 | `contract vocab` names a tag or property but not its attributes or values. Partly fixed in PR #1359 (open). | About 5 min | P3 | [vocab-gives-no-attributes-or-values](issues/20261027-vocab-gives-no-attributes-or-values.md) |
| 11 | `prefer root-font-size` enlarges Exact's text but not native fields. Fixed in PR #1342 (open). | About 3 min | P3 | [prefer-root-font-size-leaves-native-text](issues/20261027-prefer-root-font-size-leaves-native-text.md) |
| 12 | The `chat-thread` recipe fails Exact's own checks as written: `overflow-wrap="anywhere"` (`verify ios`), and a composer field under 44 points (`check`). Fixed in PR #1323 (open). | About 7 min | P3 | [chat-thread-recipe-breaks-inside-words](issues/20261027-chat-thread-recipe-breaks-inside-words.md) |
| 13 | Eight agent messages could say what to do next. Partly fixed in PR #1338 (open). | 1 or 2 min each | P3 | [small-agent-drive-messages](issues/20261027-small-agent-drive-messages.md) |
| 14 | Withdrawn: "an app that uses exact2 by path cannot safely follow a rewritten `main`". The cost came from a one-time purge of exact2's git history, not from the framework or from building an app with it. | | | (file removed) |
| 15 | After `update`, `lock` reports "no changes" for a `Cargo.lock` that `update` rewrote. Fixed in PR #1347 (open). | About 2 min | P3 | [update-and-lock-disagree-about-cargo-lock](issues/20261027-update-and-lock-disagree-about-cargo-lock.md) |
| 16 | A drive cannot wait for work that a native module starts by itself or pushes after a mutation, so it needs a fixed real-time wait. | About 6 min, and slow drives | P3 | [a-drive-cannot-wait-for-a](issues/20261027-a-drive-cannot-wait-for-a.md) |
| 17 | `clock until state` and `expect state` take different path forms, and the refusal shows only the grammar. Fixed in PR #1339 (open). | About 3 min and a wasted drive | P3 | [clock-until-state-and-expect-state](issues/20261027-clock-until-state-and-expect-state.md) |
| 18 | A `compare` step empties the store for the whole drive, and nothing says so. Fixed in exact2 at `cee6cccb34`: the drive prints "starts empty, as a drive that compares with a reference does", and `--keep-storage` keeps the store. | About 5 min | P3 | [a-compare-step-empties-the-store](issues/20261027-a-compare-step-empties-the-store.md) |
| 19 | A transcript moved by one row when an update removed its first row above the view (seen once, not isolated). Not reproduced in a minimal app on 2026-11-03, so no PR. | About 10 min to measure | P3 | [a-transcript-moved-by-one-row](issues/20261027-a-transcript-moved-by-one-row.md) |
| 20 | A virtualized list has no place for a row outside its `for`, so a chat cannot show that it is loading older messages, or that it has reached the start. A marker item works for headers and, as checked on 2026-12-16, typing footers; PR #1411 (open) documents it. | About 3 min, and a gap in the chat | P3 | [a-virtualized-list-has-no-place](issues/20261027-a-virtualized-list-has-no-place.md) |
| 21 | Closed: fixed in exact2 (`rem` inside `min()` compiles at `ed43ad09a0`). Was: a size could not both scale with the text and stop at a cap. | About 2 min, and a fixed-size picture | P3 | [rem-cannot-go-inside-min-so](issues/closed/20261027-rem-cannot-go-inside-min-so.md) |
| 22 | `ios --device` does not check the pinned toolchain's iPhone Rust target before building; it fails a minute in. Fixed in PR #1356 (open). | About 3 min | P3 | [ios-device-does-not-check-the](issues/20261028-ios-device-does-not-check-the.md) |
| 23 | `exact update` appends `/.exact/` to `.gitignore` on every run, so an app that keeps its diary in git loses new diary files. Fixed in PR #1344 (open). | About 10 min | P3 | [exact-update-re-adds-a-gitignore](issues/20261031-exact-update-re-adds-a-gitignore.md) |
| 24 | The theme recipe says `contract vocab -exact-label` answers a role; it does not, and no page lists the roles. Partly fixed in PR #1342 (open). | About 10 min | P3 | [the-theme-recipe-says-contract-vocab](issues/20261031-the-theme-recipe-says-contract-vocab.md) |
| 25 | `check` misses the accent fill under a bubble that a sibling paints, so the sample chat app's tailed bubble fails contrast. | About 15 min | P3 | [check-misses-the-accent-fill-under](issues/20261031-check-misses-the-accent-fill-under.md) |
| 26 | A drive cannot fire `swiperight` (rechecked 2026-12-16), and under a real touch a tap on a `link` row misses. | About 10 min | P3 | [a-drive-cannot-fire-swiperight-and](issues/20261031-a-drive-cannot-fire-swiperight-and.md) |
| 27 | A long-press menu has no row of reactions, so a chat app draws its message menu by hand. | About 40 lines | P3 | [a-long-press-menu-has-no](issues/20261031-a-long-press-menu-has-no.md) |
| 28 | Swipe to reply has no recipe: the `transition` gives the spring back (agent-pitfalls says it gives the follow), and `swipeIndicator` and the host's threshold haptic are undocumented. PR #1323 addresses these. Conditional gesture eligibility still needs an example. | A wrong conclusion in one session, about 40 min in the next | P3 | [swipe-to-reply-has-no-recipe](issues/20261102-swipe-to-reply-has-no-recipe.md) |
| 29 | Corrected: `--timing platform` gives UIKit's real timing (the iOS driving recipe), but `screenshot over` refuses under it, so filming a UIKit transition still needs a Simulator recording (known in exact2's `QUEUE.md`). Was: a drive cannot film a navigation's zoom. | About 10 min | P3 | [a-drive-cannot-film-a-navigation](issues/20261102-a-drive-cannot-film-a-navigation.md) |
| 30 | A `target/` folder built at another path (copied from another checkout) fails the build with `no matching rustc unit dep-info`, and the message does not say to delete it. Fixed in PR #1355 (open); 2026-11-12 confirms the improved diagnostic, while cloned targets still require rebuilding. On 2026-12-07 the diagnostic arrived after 52 seconds of compilation. | About 10 min, then a full build | P3 | [a-target-folder-built-at-another](issues/20261102-a-target-folder-built-at-another.md) |
| 31 | A plain list's separator starts at the initials inside a row's round picture, so the lines jump from row to row (known in exact2's `QUEUE.md`; this adds evidence). | About 15 min | P3 | [a-list-row-s-separator-starts](issues/20261102-a-list-row-s-separator-starts.md) |
| 32 | A labelled image inside a `link` row is left out of the row's VoiceOver label, unlike the web. Fixed in PR #1407 (open). | About 10 min | P3 | [a-labelled-image-inside-a-link](issues/20261102-a-labelled-image-inside-a-link.md) |
| 33 | `verify` says "tests: did not compile" when it could not pick a simulator. Fixed in PR #1325 (open). | About 3 min | P3 | [verify-says-the-tests-did-not](issues/20261102-verify-says-the-tests-did-not.md) |
| 34 | `verify`'s largest-text pass keeps no screenshots, so a finding there cannot be seen. Fixed in PR #1348 (open). | About 25 min, not isolated | P3 | [verify-s-largest-text-pass-keeps](issues/20261102-verify-s-largest-text-pass-keeps.md) |
| 35 | A floating bottom bar over a large-title list gets no scroll edge effect, and a route has no bottom toolbar. | About 25 min | P3 | [a-floating-bottom-bar-gets-no-edge-effect](issues/20261102-a-floating-bottom-bar-gets-no-edge-effect.md) |
| 36 | `match` on a string is refused as "expected `some`, found a string". Fixed in PR #1349 (open). | About 3 min | P3 | [match-on-a-string-is-refused](issues/20261102-match-on-a-string-is-refused.md) |
| 37 | A native button's symbol: the hint says "sized by font-size", `font-size` on the button is ignored without a warning, and an image's `font-size` cannot grow to a cap. Partly fixed in PRs #1343 and #1349 (open). Further tint diagnostic evidence on 2027-01-01. | About 16 min initially | P3 | [a-native-buttons-symbol-size](issues/20261102-a-native-buttons-symbol-size.md) |
| 38 | A picked HEIC photo over 256 KB shows as an empty image, with no log line. Fixed in PR #1337 (open). | About 10 min and two drives | P2 | [a-picked-heic-photo-over-256](issues/20261102-a-picked-heic-photo-over-256.md) |
| 39 | The docs do not say that a picked file's copy has another name than `Picked.name`. Fixed in PR #1342 (open). | One wrong send, about 10 min | P3 | [the-docs-do-not-say-that](issues/20261102-the-docs-do-not-say-that.md) |
| 40 | After `check both`, nodes made later in the drive drew in the other color scheme (seen once). | About 8 min and a wrong fix | P3 | [after-check-both-nodes-made-later](issues/20261102-after-check-both-nodes-made-later.md) |
| 41 | `font-size` still refuses `rem` inside `min()`, which `width` now takes (follows closed finding 21). Partly fixed in PR #1349 (open): the refusal names the forms. | About 3 min | P3 | [font-size-still-refuses-rem-inside](issues/20261102-font-size-still-refuses-rem-inside.md) |
| 42 | Running a framework script's tests with a newer Bun fails: `ensureBun` drops the `test` verb. Fixed in PR #1345 (open); seen again on 2026-11-07 before that fix. | About 3 min | P3 | [running-a-framework-script-s-tests](issues/20261102-running-a-framework-script-s-tests.md) |
| 43 | Parallel sessions on one machine share the default Simulator: an `ios --run` replaced another session's app in the middle of its drive. Fixed in PR #1329 (open). | About 15 min | P3 | [parallel-sessions-on-one-machine-share](issues/20261102-parallel-sessions-on-one-machine-share.md) |
| 44 | A virtualized list draws rows past its frame, under the bar that follows it, and refuses `overflow`. | About 25 min | P3 | [a-virtualized-list-draws-rows-past](issues/20261102-a-virtualized-list-draws-rows-past.md) |
| 45 | No keyboard fact: a chat cannot keep a message in view as the keyboard comes up. Further evidence on 2026-11-07: Send and the voice button keep the keyboard's state by hand. | About 15 min | P3 | [no-keyboard-fact-a-chat-cannot](issues/20261102-no-keyboard-fact-a-chat-cannot.md) |
| 46 | An app checkout at another folder depth cannot build: `EXACT2` does not cover the app's Cargo paths. Partly fixed in PR #1346 (open). Selecting the framework also leaves relative package dependencies at their original paths. A worktree-local package junction passed Contract checks on Windows on 2027-01-01. | About 10 min, four builds. Windows follow-up about 2 min. | P3 | [an-app-checkout-at-another-depth](issues/20261102-an-app-checkout-at-another-depth.md) |
| 47 | A real-touch tap at a point does not scroll its target into view, and a tap that opened nothing still says "tapped". Partly fixed in PR #1340 (open). | About 8 min, five drives | P3 | [a-real-touch-tap-at-a](issues/20261102-a-real-touch-tap-at-a.md) |
| 48 | `check` measures a half-height sheet's rows at their drawn size (x0.96) and does not say why. Partly fixed in PR #1368 (open). | About 3 min | P3 | [check-measures-a-half-height-sheet](issues/20261102-check-measures-a-half-height-sheet.md) |
| 49 | A plain list's first row has a top separator that the app cannot hide. | About 6 min | P3 | [a-plain-list-s-first-row](issues/20261102-a-plain-list-s-first-row.md) |
| 50 | `scrollIntoView` cannot open a collapsed large title again. | About 10 min | P3 | [scrollintoview-cannot-open-a-collapsed-large](issues/20261102-scrollintoview-cannot-open-a-collapsed-large.md) |
| 51 | A symbol inside a text with no width or height draws nothing, with no warning. A short sizing example was still hard to find on 2027-01-01. | About 20 min initially | P3 | [a-symbol-inside-a-text-with](issues/20261103-a-symbol-inside-a-text-with.md) |
| 52 | A drive cannot reach a long-press menu row below the fold at the largest text size. | About 6 min | P3 | [a-drive-cannot-reach-a-long](issues/20261103-a-drive-cannot-reach-a-long.md) |
| 53 | A screen with its own top bar has no documented way to clear the status bar (a zero-height box works, checked again on a short phone on 2026-12-16), or to turn off the platform edge effect under it. | About 10 min | P3 | [a-screen-with-its-own-top](issues/20261103-a-screen-with-its-own-top.md) |
| 54 | `check` calls a view covered when the bar over it only lets touches through (`pointer-events: none`). | About 5 min | P3 | [check-calls-a-view-covered-when](issues/20261103-check-calls-a-view-covered-when.md) |
| 55 | `check` flags rows that scroll under an app-drawn floating bar as overlaps. | About 5 min each time | P3 | [check-flags-rows-that-scroll-under](issues/20261103-check-flags-rows-that-scroll-under.md) |
| 56 | A drive cannot start a drag at a point, so it cannot make an edge swipe. It can: `tap <root> drag 320 0 from 2 <y>`; PR #1406 (open) makes the refusal name it. | About 3 min | P3 | [a-drive-cannot-start-a-drag](issues/20261103-a-drive-cannot-start-a-drag.md) |
| 57 | The host tests refuse to run without the Metal toolchain, which a build does without. | About 10 min | P3 | [the-host-tests-refuse-to-run](issues/20261103-the-host-tests-refuse-to-run.md) |
| 58 | The host tests cannot run one test class: `--test` runs all 318 classes. | About 15 min | P3 | [the-host-tests-cannot-run-one](issues/20261103-the-host-tests-cannot-run-one.md) |
| 59 | `caps` counts one more line than `wc -l`. Fixed in PR #1365 (open). | About 3 min | P3 | [caps-counts-one-more-line-than](issues/20261103-caps-counts-one-more-line-than.md) |
| 60 | iOS adds a hyphen inside a link's address under `break-word`, and an inline run's `hyphens` is dropped. | About 15 min | P3 | [ios-hyphenates-a-link-inside-a](issues/20261103-ios-hyphenates-a-link-inside-a.md) |
| 61 | A members file's rules do not say whether it may also hold components, and `contract vocab` does not know `members`. Fixed in PR #1364 (open). | About 5 min | P3 | [a-members-file-s-rules-leave](issues/20261103-a-members-file-s-rules-leave.md) |
| 62 | A drive's view of a video: `state media` is not in the agent's help, AVKit's controls show only under a real touch, and a video under the agent never takes the audio session. Fixed in PR #1366 (open). | About 10 min | P3 | [a-drive-cannot-see-a-video-s](issues/20261103-a-drive-cannot-see-a-video-s.md) |
| 63 | `formatDay` has no style for a chat's day label. | About 5 min | P3 | [formatday-has-no-style-for](issues/20261103-formatday-has-no-style-for.md) |
| 64 | A search field in a sheet's content draws its magnifier over its text at the accessibility sizes. Reproduced in a full-screen list on 2026-12-13. | About 15 min | P3 | [a-search-field-in-a-sheet](issues/20261103-a-search-field-in-a-sheet.md) |
| 65 | A sheet's bar search field hides the bar and its Send while searching, and the search card does not say so. Fixed in PR #1367 (open). | About 10 min | P3 | [a-sheet-s-bar-search-field](issues/20261103-a-sheet-s-bar-search-field.md) |
| 66 | The edit-sheet recipe nests a sheet's header as `lower-header-nested` warns against. Fixed in PR #1361 (open). | About 5 min | P3 | [the-edit-sheet-recipe-nests-a](issues/20261103-the-edit-sheet-recipe-nests-a.md) |
| 67 | The theme recipe shows an SF-only icon token, which the build refuses. Fixed in PR #1362 (open). | About 2 min | P3 | [the-theme-recipe-shows-an-sf](issues/20261103-the-theme-recipe-shows-an-sf.md) |
| 68 | A drag on a virtualized list in a half-height sheet aims under the row after the list. | About 6 min | P3 | [a-drag-on-a-virtualized-list](issues/20261103-a-drag-on-a-virtualized-list.md) |
| 69 | A list of plain numbers warns `lower-key-position` for its only key. | About 12 min | P3 | [a-list-of-plain-numbers-warns](issues/20261103-a-list-of-plain-numbers-warns.md) |
| 70 | `audio-waveform`'s `tint` takes only a hex colour. | About 3 min | P3 | [audio-waveform-s-tint-takes-only](issues/20261103-audio-waveform-s-tint-takes-only.md) |
| 71 | `@exact/recording` cannot write Ogg Opus, the voice note format of chat networks. | About 45 min | P3 | [exact-recording-cannot-write-ogg-opus](issues/20261103-exact-recording-cannot-write-ogg-opus.md) |
| 72 | The permissions recipe does not say that a refused request runs no `then`. Fixed in PR #1363 (open). | About 10 min | P3 | [the-permissions-recipe-does-not-say](issues/20261103-the-permissions-recipe-does-not-say.md) |
| 73 | On iOS a route's title cannot open a menu, and the ways that look like they should fail quietly. | About 30 min | P2 | [a-large-title-cannot-open-a-menu](issues/20261103-a-large-title-cannot-open-a-menu.md) |
| 74 | A disabled menu row with no press is dropped from the iOS menu. | About 5 min | P3 | [a-disabled-menu-row-without-a-press](issues/20261103-a-disabled-menu-row-without-a-press.md) |
| 75 | A test's `reload` on iOS comes back at the first screen, not where `at` opened it. | About 3 min | P3 | [a-test-s-reload-forgets-its](issues/20261103-a-test-s-reload-forgets-its.md) |
| 76 | A large title comes back inline when a route with no bar turns into one with a large title. Fixed in PR #1410 (open). | About 8 min | P3 | [a-large-title-comes-back-inline](issues/20261103-a-large-title-comes-back-inline.md) |
| 77 | A comment line before an if block's first line ends the block. | About 2 min | P3 | [a-comment-line-ends-an-if-block](issues/20261103-a-comment-line-ends-an-if-block.md) |
| 78 | A header search field has no close event, and a drive cannot press it or its close button. | About 20 min | P3 | [a-header-search-field-has-no-close-event](issues/20261103-a-header-search-field-has-no-close-event.md) |
| 79 | A list cell's row brings a gap and padding from its tag, which the list docs do not say. | About 5 min | P3 | [a-list-cells-row-brings-gap-and-padding](issues/20261103-a-list-cells-row-brings-gap-and-padding.md) |
| 80 | A data module answer refused for its 100 ms turn shows as a stale page; only logs name it. | About 10 min | P3 | [a-refused-data-module-answer-shows-stale](issues/20261103-a-refused-data-module-answer-shows-stale.md) |
| 81 | A search field in content gets the web address keyboard. | About 2 min | P3 | [a-search-field-gets-the-web-address-keyboard](issues/20261103-a-search-field-gets-the-web-address-keyboard.md) |
| 82 | `display` on a list turns its cells into a flex row, with no warning. | About 5 min | P3 | [display-on-a-list-turns-its-cells](issues/20261103-display-on-a-list-turns-its-cells.md) |
| 83 | The zoom transition (`navigationSource`) has no doc an app can read. | About 10 min | P3 | [navigation-source-has-no-doc](issues/20261103-navigation-source-has-no-doc.md) |
| 84 | A route cannot say "a bar with buttons and no title" without an empty heading. | About 3 min | P3 | [a-bar-with-buttons-and-no](issues/20261103-a-bar-with-buttons-and-no.md) |
| 85 | `path()` takes only a literal route name, so a choice of two routes needs two pushes. | About 1 min | P3 | [path-needs-a-literal-route-name](issues/20261103-path-needs-a-literal-route-name.md) |
| 86 | A contract `fn` has no unit test, so a rule lives in TypeScript and the contract repeats it. | About 6 min | P3 | [a-contract-fn-has-no-unit](issues/20261103-a-contract-fn-has-no-unit.md) |
| 87 | `press=` cannot take a choice of two actions, so one button that changes its action is two buttons. | About 1 min | P3 | [press-cannot-take-a-choice-of](issues/20261103-press-cannot-take-a-choice-of.md) |
| 88 | An empty list `[]` passed to a source cannot be typed, so an app adds a state that is only an empty list. | About 2 min | P3 | [an-empty-list-passed-to-a](issues/20261103-an-empty-list-passed-to-a.md) |
| 89 | A `resource` declaration cannot wrap onto a second line, and its refusal does not say so (a `derive`'s does). | About 1 min | P3 | [a-resource-declaration-cannot-wrap-onto](issues/20261103-a-resource-declaration-cannot-wrap-onto.md) |
| 90 | A `press` inside a `swiperight` node keeps the touch, so a tappable picture cannot be swiped, and no doc or warning says so. | About 15 min | P3 | [a-press-inside-a-swipe-node](issues/20261103-a-press-inside-a-swipe-node.md) |
| 91 | `contract vocab clipboard` says copying is `copyText` and does not name `@exact/clipboard` for an image. | About 10 min | P3 | [contract-vocab-clipboard-does-not-name](issues/20261103-contract-vocab-clipboard-does-not-name.md) |
| 92 | The data module's turn budget refusal suggests `scheduler.yield()` for a large download, and does not name `fetch(url, {exactBodyTo})`. | About 15 min | P3 | [the-turn-budget-refusal-does-not](issues/20261103-the-turn-budget-refusal-does-not.md) |
| 93 | `contract vocab` does not know an input's `type` values, so `datetime-local` (the date and time picker) reads as missing. | About 4 min | P3 | [contract-vocab-does-not-know-an](issues/20261103-contract-vocab-does-not-know-an.md) |
| 94 | A drive without real touches draws a menu as bare rows, without the system's menu, even in a window screenshot. | About 12 min | P3 | [a-drive-without-real-touches-draws](issues/20261103-a-drive-without-real-touches-draws.md) |
| 95 | A popover menu inside a list section draws as the section's cells, with no warning. | About 5 min | P3 | [a-popover-menu-inside-a-list](issues/20261103-a-popover-menu-inside-a-list.md) |
| 96 | A drive cannot wait on a list item found by its key: `clock until state` takes one path and `==`, so waits by index or count mislead when the list changes. | About 15 min and four drives | P3 | [a-drive-cannot-wait-on-a](issues/20261103-a-drive-cannot-wait-on-a.md) |
| 97 | The host tests print a failing test's name but not its assertion; the message is in one of two result bundles. | About 10 min | P3 | [the-host-tests-print-a-failing](issues/20261103-the-host-tests-print-a-failing.md) |
| 98 | A host test that needs a window scene runs hosted only when it says `missing("scene")`, which no doc says. | About 5 min | P3 | [a-host-test-that-needs-a](issues/20261103-a-host-test-that-needs-a.md) |
| 99 | Exact's own host tests fail on `origin/main` on an iOS 26.5 simulator, and one Mac test on a Canadian English Mac. | About 20 min | P3 | [exact-s-own-host-tests-fail](issues/20261103-exact-s-own-host-tests-fail.md) |
| 100 | An edge swipe that starts over a `pan` handler goes to the pan, not back; a `swiperight` waits for it. | About 5 min | P3 | [an-edge-swipe-that-starts-over](issues/20261103-an-edge-swipe-that-starts-over.md) |
| 101 | The host tests check for the Metal toolchain only after the Rust build. | About 2 min | P3 | [the-host-tests-check-for-the](issues/20261103-the-host-tests-check-for-the.md) |
| 102 | The camera has no recipe (open, view, shutter, stop, a drive's camera), `getPhotoCapabilities` is refused before a track exists, and nothing records a video. | About 15 min | P3 | [the-camera-has-no-recipe-and](issues/20261103-the-camera-has-no-recipe-and.md) |
| 103 | A compiler-supplied shape such as `Picked` cannot be built, and `contract vocab` does not know it. | About 15 min | P3 | [a-compiler-supplied-shape-such-as](issues/20261103-a-compiler-supplied-shape-such-as.md) |
| 104 | An action that sets a mutation to `none` and then sends it sends nothing, with no warning. | About 10 min and three drives | P3 | [clearing-a-mutation-and-sending-it](issues/20261103-clearing-a-mutation-and-sending-it.md) |
| 105 | A `header` in a route forced dark becomes the iOS bar, which draws its title in the light scheme's ink, and `check` does not see it (reproduced 2026-12-12). | About 10 min and four drives | P3 | [a-header-in-a-route-forced](issues/20261103-a-header-in-a-route-forced.md) |
| 106 | Isolated app worktrees need a framework path override and installed local packages. On Windows the app launcher requires Cargo for Contract checks even when a compiler exists, and the shared web compiler lookup can omit the executable suffix during type checking. On 2027-01-01, worktrees also needed local package junctions, a frozen install, or the prepared checkout with matching schema and web compiler. | About 5 min in the original run | P3 | [a-worktree-of-an-app-away](issues/20261103-a-worktree-of-an-app-away.md) |
| 107 | A virtualized list asks `reachstart` once while its top stays in reach, so a request the app held back is never made again; no doc says so. | About 15 min | P3 | [a-virtualized-list-asks-reachstart-once](issues/20261103-a-virtualized-list-asks-reachstart-once.md) |
| 108 | Adding a package to an app has no app verb (`bun exact.mjs add`), and the framework's `add` writes an absolute `file:` path. | About 4 min | P3 | [adding-a-package-to-an-app](issues/20261103-adding-a-package-to-an-app.md) |
| 109 | An action in a members file the component does not name is reported as missing, with no word of the file. | About 2 min | P3 | [an-action-in-a-members-file](issues/20261103-an-action-in-a-members-file.md) |
| 110 | A drive cannot tap a row of an open menu that runs past the screen ("scroll it into view first"). | About 5 min | P3 | [a-drive-cannot-tap-a-row](issues/20261103-a-drive-cannot-tap-a-row.md) |
| 111 | A page opened from a sheet with `go` stays in the sheet, and a chat opened from it opens inside the half-height sheet too, with no warning. | About 5 min | P3 | [a-page-opened-from-a-sheet](issues/20261103-a-page-opened-from-a-sheet.md) |
| 112 | A data source's answer refused for its shape shows only in `logs`; a drive's `state` shows the old value with no word. | About 3 min | P3 | [a-refused-resource-answer-shows-only](issues/20261103-a-refused-resource-answer-shows-only.md) |
| 113 | A large title shows inline over a list with rows and large over an empty state, on the same page (not isolated). | About 3 min | P3 | [a-large-title-shows-inline-over](issues/20261103-a-large-title-shows-inline-over.md) |
| 114 | A plain list button sizes to its content instead of its cell, overflowing at large text sizes. | About 5 min | P3 | [a-plain-list-button-sizes-to](issues/20261103-a-plain-list-button-sizes-to.md) |
| 115 | A members name collision does not name the file declaring the state. | About 3 min | P3 | [a-members-name-collision-does-not](issues/20261103-a-members-name-collision-does-not.md) |
| 116 | The local run log retains a password argument that terminal output masks. Seen again on 2026-11-07 and 2026-11-18. | Found in under a minute | P1 | [the-local-run-log-retains-a](issues/20261103-the-local-run-log-retains-a.md) |
| 117 | Foreground presentation also needs a native delegate adapter (2026-12-20). An app cannot receive remote push: remote taps need a private activation entry and delivered remote cleanup needs a native bridge (2026-11-14); no token callback or source, no `aps-environment` for an app, and the archive check refuses `registerForRemoteNotifications` (also blocks an install-link archive, 2026-11-07; app modules had no development flag to keep it out; local fix `8e547ca606`, 2026-11-07). | About 30 min, a run-time workaround, and no TestFlight | P2 | [an-app-cannot-receive-remote-push](issues/20261103-an-app-cannot-receive-remote-push.md) |
| 118 | An app cannot add its own app extension (a notification service extension) or declare an App Group, a Keychain group or `aps-environment`; on the Simulator the entitlements section has no room to grow. Reconfirmed 2026-11-12: an ordinary rebuild replaces the separately packaged push-capable app; a build/package/install wrapper is needed; preview share also skips extension packaging. | About 90 min, and a script after every build | P2 | [an-app-cannot-add-its-own](issues/20261103-an-app-cannot-add-its-own.md) |
| 119 | Outer parentheses allow a multiline declaration. The compiler explains this for a ternary with a leading operator, while a declaration ending in `and` still reports only an unexpected end of line. | About 2 min | P3 | [a-derive-s-expression-cannot-go](issues/20261104-a-derive-s-expression-cannot-go.md) |
| 120 | Content placed inside a `glassGroup` row took the glass away from its round glass buttons; no doc says what a glass group does with a child that is not glass. | About 5 min | P3 | [content-placed-inside-a-glass-group](issues/20261104-content-placed-inside-a-glass-group.md) |

| 121 | `verify ios` exits zero while its final report says there are problems. | About 3 min | P3 | [verify-ios-exits-zero](issues/20261104-verify-ios-exits-zero-while-its.md) |
| 122 | A drive says "the app hung up (exit code 0)" when the app crashed; the crash report shows only in the next drive's `logs`. | About 10 min and three drives | P3 | [a-drive-says-the-app-hung](issues/20261103-a-drive-says-the-app-hung.md) |

| 123 | A view-local `let` is reported as an unknown tag, followed by unknown-name errors at its uses. | About 2 min | P3 | [view-local-let](issues/20261104-view-local-let-reports-an-unknown.md) |
| 124 | A horizontal drag inside a full-width list link activates it on release, starting a navigation push. | Native controls and isolated host regression investigation | P2 | [horizontal-row-drag-activates-link](issues/20261104-horizontal-row-drag-activates-link.md) |
| 125 | A reactive navigation-root accent updates descendants but leaves a prominent native header blue. | Native visual mismatch and isolated regression investigation | P2 | [reparented-root-window-tint](issues/20261104-reparented-root-window-tint.md) |
| 126 | A physical-device release cannot qualify a target-only Swift package module roster (local fix `71382b8307`, 2026-11-07). | About 282 s failed release plus 183 s development build | P2 | [device-release-roster-rejects-swift-package](issues/20261105-device-release-roster-rejects-swift-package.md) |
| 127 | Which swipe action a full swipe performs (the first id of `swipeTrailing`) is not documented; only the iOS host says it. | About 5 min | P3 | [which-swipe-action-a-full-swipe](issues/20261106-which-swipe-action-a-full-swipe.md) |
| 128 | Under real touches a drive cannot tap a native swipe action by its id, and `drag ... from x y` counts from content that moves while the row is open. | About 10 min | P3 | [a-drive-cannot-tap-a-native](issues/20261106-a-drive-cannot-tap-a-native.md) |
| 129 | A swipe row in a plain list loses the cell's 16-point margin, with no warning: its content needs its own padding. | About 20 min, one regression | P3 | [a-swipe-row-in-a-plain](issues/20261106-a-swipe-row-in-a-plain.md) |
| 130 | A swiped row's line runs from the cell's margin after it closes; fixed locally in the integration checkout (`cc75ef11d0`). | About 15 min | P3 | [a-swiped-row-s-line-runs](issues/20261106-a-swiped-row-s-line-runs.md) |
| 131 | A drive cannot cross the app leaving the foreground and coming back: no Home, app switcher or lock op, and every op fails while the app is away. | About 30 min | P3 | [a-drive-cannot-cross-a-return](issues/20261106-a-drive-cannot-cross-a-return.md) |
| 132 | `verify` leaves the drives' kept session signed out, and says nothing: the next drive meets the sign-in screen. `test ios` does the same (2026-11-07; reproduced 2026-11-12). | About 3 min | P3 | [verify-leaves-the-drives-kept-session](issues/20261106-verify-leaves-the-drives-kept-session.md) |
| 133 | A text that spills its box shows only in `check`, one screen at a time; `layout` ranges and `tap <list> into` give no sign. | About 60 min | P3 | [a-text-that-spills-its-box](issues/20261106-a-text-that-spills-its-box.md) |
| 134 | A tinted glass circle needs `appearance="none"` plus `backgroundMaterial="glass"`; `buttonStyle="glass"` refuses a tint. | About 2 min | P3 | [a-tinted-glass-circle-needs](issues/20261106-a-tinted-glass-circle-needs.md) |
| 135 | Glass is interactive only on a node with its own `press`; the docs do not say so, and the agent cannot show it. | About 15 min | P3 | [glass-is-interactive-only-with](issues/20261106-glass-is-interactive-only-with.md) |
| 136 | A growing textarea comes up a line short on iOS, so its first line scrolls under its top. | About 15 min | P2 | [a-growing-textarea-comes-up](issues/20261106-a-growing-textarea-comes-up.md) |
| 137 | A woken built page keeps the build's `exactViewport` width until a resize, so a width branch never shows its wide side on a desktop. | About 25 min | P2 | [a-woken-built-page-keeps-the](issues/20261107-a-woken-built-page-keeps-the.md) |
| 138 | A radial gradient's explicit size is refused with a message about the stop's colour. | About 5 min | P3 | [a-radial-gradient-s-size-is](issues/20261107-a-radial-gradient-s-size-is.md) |
| 139 | `verify`'s contrast check reads the page under a `background-image` gradient fill, so text on a gradient pill is reported. | About 3 min | P3 | [verify-s-contrast-check-ignores-a](issues/20261107-verify-s-contrast-check-ignores-a.md) |
| 140 | `verify.accept` cannot take a fixed-type finding on a text whose `testId` is a template. | About 5 min | P3 | [verify-accept-cannot-take-a-template](issues/20261107-verify-accept-cannot-take-a-template.md) |
| 141 | A dark-only site cannot set the document's background, so overscroll shows black. | About 5 min | P3 | [a-dark-only-site-cannot-set](issues/20261107-a-dark-only-site-cannot-set.md) |
| 142 | A site with no API must still export `grants`; the recipe does not say so. | About 2 min | P3 | [a-site-with-no-api-must](issues/20261107-a-site-with-no-api-must.md) |
| 143 | An iOS archive cannot be signed with a cloud-managed distribution certificate: the signed path needs a local distribution identity and profile, and the unsigned archive carries the bare bundle id as `application-identifier`. | About 10 min, an Xcode-export workaround | P3 | [an-ios-archive-cannot-be-signed](issues/20261107-an-ios-archive-cannot-be-signed.md) |
| 144 | A short scroller under a keyboard toolbar rises by the whole keyboard, so its newest rows go under the top bar; fixed locally in exact2 `4a187c1bbe`. | About 40 min | P2 | [a-short-scroller-under-a-keyboard](issues/20261107-a-short-scroller-under-a-keyboard.md) |
| 145 | A scroller whose keyboard inset changes without moving its offset sends no `scroll` event, so the app reads a stale port; fixed locally in exact2 `91d7b12620`. | About 25 min | P3 | [a-scroller-whose-keyboard-inset-changes](issues/20261107-a-scroller-whose-keyboard-inset-changes.md) |
| 146 | `layout` shows no scroll state for a windowed list, including a short list above the keyboard (2026-12-17). | About 20 min of logging, then 2 min comparing frames | P3 | [layout-shows-no-scroll-state-for](issues/20261107-layout-shows-no-scroll-state-for.md) |
| 147 | A drive screenshot leaves the keyboard out, so a keyboard bug needs a Simulator recording and a hand-made frame sheet. | About 10 min over two tasks | P3 | [a-drive-screenshot-leaves-the-keyboard](issues/20261107-a-drive-screenshot-leaves-the-keyboard.md) |
| 148 | Smooth end-follow was left disabled after an earlier limitation. Rechecked 2026-11-13: virtualized keyed reveals are independent; the list style resolves the append jump. | Not timed | P3 | [smooth-scrolling-cannot-be-limited-to](issues/closed/20261107-smooth-scrolling-cannot-be-limited-to.md) |
| 149 | A held device request (a microphone permission) shows only on `clock settle`; `clock +N real` passes in silence, and a disabled-control failure does not name it. | About 15 min, two takes | P3 | [a-held-device-request-shows-only](issues/20261107-a-held-device-request-shows-only.md) |
| 150 | `state` does not show a state that a `members` file declares. | About 3 min | P3 | [state-does-not-show-a-state](issues/20261107-state-does-not-show-a-state.md) |
| 151 | Scrolling could freeze after returning from Home. Two installations obscured which host was tested. After updating the affected installation the first drag moved on four returns. | About 15 min reading the phone log | P1 | [flex-pan-blocks-every-drag-after](issues/20261106-flex-pan-blocks-every-drag-after.md) |
| 152 | A native popover action is reachable by its visible label but does not expose its authored test id to an external native drive. | About 2 min | P3 | [native-popover-action-test-id](issues/20261107-a-native-popover-action-does-not.md) |
| 153 | A package's Swift that did not compile shows an empty error: "did not compile:" and nothing after it. | About 3 min and a 2-min build | P3 | [a-package-s-swift-that-did](issues/20261107-a-package-s-swift-that-did.md) |
| 154 | A drive cannot show a component in a given state (props or app state), so `layout` of a short-lived state needs a contract edit for each measurement. | About 8 min, four drives | P3 | [a-drive-cannot-show-a-component](issues/20261107-a-drive-cannot-show-a-component.md) |
| 155 | An entry `animation` on a node mounted with a navigation push holds its first keyframe until a later commit, so a button laid out on time appears late. | About 15 min, two probe recordings | P3 | [an-entry-animation-waits-for-a-later-commit](issues/20261107-an-entry-animation-waits-for-a-later-commit.md) |
| 156 | Fix proposed: Exact [#1604](https://github.com/ccheever/exact2/pull/1604). On macOS a native module's `print` goes to the stream that answers a drive, so the drive reads a log line as its reply ("unreadable reply"). | About 15 min, and a log helper in each module file | P2 | [on-macos-a-native-module-s](issues/20261108-on-macos-a-native-module-s.md) |
| 157 | On macOS 27 the app traps (SIGTRAP) in AppKit's `NSGlassEffectContainerView.layout()` right after a send from a glass composer bar; no crash report, no Exact frame on the stack. | App workaround: omit composer glass group on Mac; underlying fault open | P1 | [on-macos-the-app-traps-in](issues/20261108-on-macos-the-app-traps-in.md) |
| 158 | Docs proposed: Exact [#1603](https://github.com/ccheever/exact2/pull/1603). The Mac commands are missing from start-here, the build verb is `mac` but drives take `macos`, and `verify macos` is refused. Further detail-route/sidebar documentation evidence on 2026-11-08. | About 10 min | P3 | [the-macos-commands-are-missing-from](issues/20261108-the-macos-commands-are-missing-from.md) |

| 159 | A styled macOS toolbar button loses its click handler after refresh; clicks do nothing while keyboard submission works. | About 10 min tracing; Return workaround | P1 | [macos-styled-toolbar-click-loses-handler](issues/20261108-macos-styled-toolbar-click-loses-handler.md) |

| 160 | `glassGroup` cannot be conditionally absent; an optional numeric expression is refused. | About 3 min; slot wrapper required | P3 | [glass-group-cannot-be-conditionally-absent](issues/20261108-glass-group-cannot-be-conditionally-absent.md) |

| 161 | Field appearance requires a literal, so one field with platform-specific chrome needs duplicate declarations. | About 3 min | P3 | [field-appearance-cannot-depend-on-the](issues/20261108-field-appearance-cannot-depend-on-the.md) |
| 162 | `docs svg` opens the theme recipe instead of the symbols recipe (missing topic key). | About 5 min | P3 | [docs-svg-opens-the-theme-recipe](issues/20261109-docs-svg-opens-the-theme-recipe.md) |
| 163 | `go()` pushes a second entry of the same route instead of collapsing it; a stacked second `room` renders the first room's resources. | About 15 min, two drives, hand-collapsed nav | P3 | [go-pushes-a-second-entry](issues/20261109-go-pushes-a-second-entry.md) |
| 164 | An `if` condition cannot continue on the next line (a leading `and`/`or` gives syntax-expected-name + bad-dedent). | Two failed builds | P3 | [an-if-condition-cannot-continue](issues/20261109-an-if-condition-cannot-continue.md) |
| 165 | `clock until state` takes only `==`; `!=` is refused. | Two refused ops | P3 | [clock-until-state-takes-only](issues/20261109-clock-until-state-takes-only.md) |
| 167 | Long identifier wrapping needs a specific remedy when max-width clips and anywhere is rejected. | About 5 min | P3 | [long-identifier-wrapping](issues/20261112-long-identifier-wrapping.md) |
| 168 | A box's `height` refuses a text-style length that its `font-size` takes, and `contract build --json` prints the one refusal once per use site (seven times). | About 2 min | P3 | [a-box-height-refuses-a-text-style](issues/20261114-a-box-height-refuses-a-text-style.md) |
| 169 | `openURL` and the in-app browser cannot open a link only in an installed app that claims it, then fall back; the app module has no log call. | About 12 min | P3 | [openurl-has-no-universal-links-only](issues/20261114-openurl-has-no-universal-links-only.md) |
| 170 | A wrapped row in a list section has a tall gap (about 38 points) between its lines on iOS, and `row-gap` is accepted but ignored. | About 6 min | P3 | [a-wrapped-row-in-a-list-section](issues/20261114-a-wrapped-row-in-a-list-section-has-a-tall-line-gap.md) |
| 166 | Further evidence on 2026-12-20 and 2026-12-25 for the first contract check and on 2026-11-18 and 2026-12-17 for the quiet JavaScript bake stage. A screenshot drive waits silently through a native rebuild, then refuses the completed build if an unused Contract file was added during it. | About 3 min | P3 | [native-drive-build-progress](issues/20261112-native-drive-build-progress.md) |
| 171 | `ios --run` installs on a different simulator than the one named in the app's `.exact/simulator` file, so the next `agent ios` builds and installs again. | About 2 min and one extra install | P3 | [ios-run-ignores-the-app-s-simulator-file](issues/20261118-ios-run-ignores-the-app-s-simulator-file.md) |
| 172 | A clamped text of app data spills past its column without `overflow-wrap`; nothing flags it before a drive, and the sample chat app's reply bar and quote lack it. | One drive | P3 | [a-clamped-text-of-app-data-spills](issues/20261118-a-clamped-text-of-app-data-spills-without-overflow-wrap.md) |
| 173 | The iOS host places a long-press context panel's lifted copy in one frame, so the app cannot animate it; `contextTarget` and `contextMagnify` are in no doc. | About 40 min, three builds and filmed drives | P3 | [the-host-places-a-context-panel](issues/20261118-the-host-places-a-context-panel-in-one-frame.md) |
| 174 | The sample chat app's menu defines an exit keyframe it never uses and appears in one frame; the motion recipe omits a state-chosen `transform-origin` with a literal keyframe. | Part of a 40 min task | P3 | [the-sample-chat-app-s-menu](issues/20261118-the-sample-chat-app-s-menu-has-no-motion.md) |
| 175 | Reproduced on 2026-12-17 in a focused reply list. `scrollIntoView` to a row that the same action's optimistic send adds does nothing and says nothing far from a virtualized list's end; the chat recipe does not say so or point to `scrollend`. | About 20 min, one filmed drive | P3 | [scrollintoview-to-a-row-not-yet](issues/20261118-scrollintoview-to-a-row-not-yet-in-the-list.md) |
| 176 | An `svg` cannot sit in a text paragraph, and the inline alternative, an icon token, needs outlined strokes and is fitted into a square, so a wide glyph shrinks. | About 40 min, four drives | P3 | [an-inline-glyph-in-a-paragraph](issues/20261118-an-inline-glyph-in-a-paragraph-must-be-a-square-icon.md) |
| 177 | Computed `vertical-align` and `-exact-exit-animation` fail only in the web target's check, reported as `typescript-check` at `app.ts` line 0 (2026-12-17). | A few minutes | P3 | [computed properties](issues/20261118-a-computed-vertical-align-fails-only-in-the-web-check.md) |
| 178 | `contract vocab svg` does not say which font an svg's `em` follows; sizes were set by eye. | Several screenshot drives | P3 | [contract-vocab-svg-em](issues/20261118-contract-vocab-svg-does-not-say-what-em-means.md) |
| 179 | A drive's drag on a `pan` node ignores `touch-action` unless `--touch platform` is set, so it showed a defect a finger cannot produce. | About 15 min, four drives | P2 | [drive-drag-ignores-touch-action](issues/20261118-a-drive-drag-on-a-pan-node-ignores-touch-action.md) |
| 180 | The arity error for an event bound through an `action` prop says "requires 2 ... supplies 2 of its 2". | One build | P3 | [arity-error-reads-as-a-match](issues/20261118-the-arity-error-for-an-event-through-an-action-prop.md) |
| 181 | `scale` takes one number; a one-axis scale has no documented form. | One build | P3 | [scale-takes-one-number](issues/20261118-scale-takes-one-number.md) |
| 182 | A drive cannot record sound, and no doc says so. | Two drives | P3 | [drive-cannot-record-sound](issues/20261118-a-drive-cannot-record-sound.md) |
| 183 | A scroll-driven animation cannot address the distance past a list's end (no `calc()` or overscroll range; a `list` refuses `scroll-timeline` at the integration revision). | About 20 min; effect left out | P3 | [no-scroll-range-past-a-lists-end](issues/20261205-no-scroll-range-past-a-lists-end.md) |
| 184 | A native view cannot follow another node's scroll offset; it reads the host's view tree. | About 15 min | P3 | [a-native-view-cannot-follow-a-scroller](issues/20261205-a-native-view-cannot-follow-a-scroller.md) |
| 185 | A native module's `frames` ticket stands still during a drive's held drag, so a drive cannot film native motion. | About 25 min, five drives | P3 | [native-frames-stand-still-in-a-held-drag](issues/20261205-native-frames-stand-still-in-a-held-drag.md) |
| 186 | A parent's opacity leaves a `backgroundMaterial` blur drawn; a covering native view blocks a drive's tap without naming `pointer-events`. | About 10 min | P3 | [opacity-leaves-a-material-drawn](issues/20261205-opacity-leaves-a-material-drawn.md) |
| 187 | An iOS build asks to rename the brand manifest when the launcher resolved the wrong framework revision. | About three minutes of diagnosis and a cold build | P3 | [framework revision mismatch](issues/20261207-a-build-error-asks-for-a.md) |
| 188 | A simulator CLI launch can block the image workers opening capture assets, leaving remote thumbnails blank. | About seven minutes | P2 | [simulator capture asset path](issues/20261207-simulator-capture-asset-path.md) |
| 189 | A windowed iOS list with a fixed header and scrolling pins needs an independently measured header and a synthetic first row. | About ten minutes | P3 | [windowed list header](issues/20261209-windowed-list-header.md) |
| 190 | Observe includes full URLs and route parameters in navigation metrics. | Two exporter filters and a payload regression test | P1 | [private route values](issues/20261209-observe-private-route-values.md) |
| 191 | Generated outputs invalidate development builds. Restoring sources with older timestamps can also leave the previous fixture in verification (2026-12-17). | One repeated iOS verify run, a 40 s drive retry and another 12 s rebuild on 2026-12-20 | P3 | [build freshness](issues/20261209-generated-release-inputs-invalidate-development-verify.md) |
| 192 | A mismatched installed clipboard package produces an origin schema error (reproduced 2026-12-12). | About two minutes | P3 | [package mismatch](issues/20261211-native-package-schema-mismatch.md) |
| 193 | Pressable padding around a focused field needs its own focus retention. | About a minute | P3 | [composer focus](issues/20261212-chat-recipe-omits-focus-retention-on.md) |
| 194 | A migrated controls screen passes the iOS build and launches into a menu error. | About 12 min | P1 | [apple-migration-accepts-menu-controls-that](issues/20261212-apple-migration-accepts-menu-controls-that.md) |
| 195 | A fullscreen transition does not make the image zoomable. A native pinch needs a separate test driver. | About two minutes of lookup and a native view | P3 | [fullscreen photo](issues/20261212-a-fullscreen-photo-needs-a-native.md) |
| 196 | The context preview example omits how to stop watching data on dismissal. | About a minute reading the popover reference and iOS host | P3 | [context preview dismissal](issues/20261213-the-context-preview-example-omits-dismissal.md) |
| 197 | The motion recipe omits when an in-page shared element scrolls its destination into view. | About a minute reading the iOS host | P3 | [shared element scrolling](issues/20261216-shared-element-scroll.md) |
| 198 | Two overlapping Contract builds exited 1 without diagnostics in JSON errors-only mode. | About ten seconds plus diagnosis | P3 | [silent contract checks](issues/20261220-contract-build-can-exit-without-a.md) |
| 199 | An offline iOS build with an incomplete crate cache gives no fetch command. | About one minute | P3 | [offline iOS dependencies](issues/20261225-offline-ios-dependencies.md) |
| 200 | An empty iOS textarea's placeholder stretches sideways when the phone turns. | About ten minutes reading the iOS host | P2 | [stretched placeholder](issues/20261230-a-textarea-placeholder-stretches-with-its-width.md) |
| 201 | The layout troubleshooting docs could show how to inspect the resolved font and line boxes of wrapped text. | A few minutes reading the kernel | P3 | [wrapped text diagnostics](issues/20261230-wrapped-text-diagnostics.md) |
| 202 | A shape field default gets an assignment diagnostic. | One compiler pass | P3 | [shape field default diagnostic](issues/20261230-shape-default-diagnostic.md) |
| 203 | The Apple live waveform advances one whole bar per meter window. | About 10 minutes tracing the renderer and capture tap | P3 | [live waveform timing](issues/20270101-live-waveform-steps-between-meter-windows.md) |
| 204 | A private thumbnail needs a revocable in-memory image source. | A few minutes reading the raster loader and tests | P3 | [revocable memory images](issues/20270101-revocable-memory-images.md) |
| 205 | Keyboard replacement in a toolbar needs documented padding and a keyboard-settled event. | About 6 min | P3 | [keyboard replacement](issues/20270101-keyboard-toolbar-replacement.md) |

2026-12-12 added interrupted-drag evidence to 151 and a copied build directory reproduction to 30.

## What worked well

- Compiler errors name the fix (`lower-grouped-list`, `lower-empty-state-in-list`, symbol aliases).
- `clock data` waits for slow native replies, so tests and drives need no waits.
- Drives mask password fields in terminal output, and the command log keeps no arguments. The separate local run log needs the same masking (finding 116).
- A `list` with no `appearance` looks like the Messages app with no extra code.
- `formatDay(…, "list")` and `"day-time"` give a chat list's and a transcript's times.
- `modules/apple/*.xcframework` links a vendor's static library with no linker flags.
- `verify ios` rebuilds on its own after exact2 moves.

## What counts as a finding

Only Exact: its compiler, runtime, hosts, tools (`exact.mjs`, the agent, `verify`), docs
and recipes, and the process of building an app with them. The test: the cost came from
Exact, and a change to Exact would remove it.

Not a finding: a cost that came from somewhere else, such as Xcode, the Simulator, a
third-party library, a server, the network, git or the editor, even when it slowed the
task down. Record that in the task's notes (`tasks/todo.md`), not here.

## How to add a finding

1. When Exact costs you time, write it in the task's diary entry at once:
   `apps/multiplexer/.exact/diary/<YYYY-MM-DD>-<topic>.md` (format: `<exact2>/docs/diary.md`).
2. At the end of the task, search exact2's `issues/`, `issues/closed/` and `QUEUE.md`
   for the same problem. Also search the files here.
3. For a new problem, add an issue file here. Run this from this folder:
   `bun <exact2>/scripts/issue.mjs new "<title>" --systems "<a, b>" --severity P3 --author "Claude (Opus 5.5), from Rami Maalouf's chat app friction log (an app outside exact2)"`.
   Then write what happened, what would help, and where you saw it (the exact2 commit).
   For a known problem, add your evidence to its file.
4. Run `bun <exact2>/scripts/issue.mjs check` from this folder.
5. Add a row to the table above.
6. Keep each file generic: no app name, product purpose, server name, account name or secret.

If a new diary file does not show in `git status`, check `apps/multiplexer/.gitignore`:
it must keep `!/.exact/diary/`.

## Validation resumption findings

| Finding | Cost | Severity | Evidence |
|---|---|---|---|
| saved native test run loses its bundles | about 2 min plus rebuilding | P3 | [native replay](issues/20261107-native-test-replay-loses-bundles.md) |
| affected hides an unavailable cargo executable | about 1 min | P3 | [affected lookup](issues/20261107-affected-hides-missing-cargo.md) |

## Send animation findings (2026-11-13)

| Finding | Cost | Severity | Evidence |
|---|---|---|---|
| frame omits the keyboard toolbar lift, including when bounding a reply list (2026-12-17) | about 45 min | P3 | [keyboard geometry](issues/20261113-frame-omits-keyboard-toolbar-lift.md) |
| framework symlink fails source identity capture (also reproduced 2026-12-07, 2026-12-13 and 2026-12-16) | about 5 min and rebuilding | P3 | [build paths](issues/20261113-symlink-framework-source-identity.md) |
| a row found by the test is still under the keyboard after scrolling to its end (2026-12-13) | about 6 min | P3 | [keyboard toolbar](issues/20261118-scrollintoview-to-a-row-not-yet-in-the-list.md) |
| chat recipe omits the template send handoff | about 20 min | P3 | [send recipe](issues/20261113-chat-send-motion-recipe.md) |

## Send coordination findings (2026-11-13)

| Finding | Cost | Severity | Evidence |
|---|---|---|---|
| data entry tests need native package mocks and type declarations (2026-12-16) | about 2 min | P3 | [data tests](issues/20261113-native-package-data-tests.md) |
| bottom-anchored flights need displayed geometry calibration | recording and iteration | P3 | [keyboard geometry](issues/20261113-frame-omits-keyboard-toolbar-lift.md) |
| native build stages remain quiet during simulator and archive builds (2026-12-20) | several minutes, including 140.5 seconds in the latest simulator build's arms stage | P3 | [build progress](issues/20261112-native-drive-build-progress.md) |
| members resource cannot name root shape | about 1 min | P3 | [shape ownership](issues/20261103-a-members-file-s-rules-leave.md) |

## Send field width findings (2026-11-13)

| Finding | Cost | Severity | Evidence |
|---|---|---|---|
| a layout transition does not resize a glass or blur material; fixed in [expo/exact#544](https://github.com/expo/exact/pull/544) (open) | about 40 min | P2 | [glass resize](issues/closed/20261113-layout-transition-skips-glass.md) |
| a framework path change leaves a stale duplicate crate | about 15 min | P3 | [build paths](issues/20261113-symlink-framework-source-identity.md) |

## Send velocity findings (2026-11-13)

| Finding | Cost | Severity | Evidence |
|---|---|---|---|
| stable destinations, receipt changes and end-follow in a short keyboard-toolbar list (new evidence 2026-12-17) | about five minutes for the short list | P3 | [send recipe](issues/20261113-chat-send-motion-recipe.md) |
| a temporary native trace rebuilds vendor bindings | several minutes | P2 | [native rebuild](issues/20261027-module-swift-recompiles-vendor-bindings.md) |

## Sent to the Exact team

Storage release, 2026-12-25. Expo returned receipt `994755ca-9b28-4405-a5fb-598d032483e1` for the [release diary](../../apps/multiplexer/.exact/diary/sent/2026-12-25-storage-release.md). The isolated request contained one approved diary, zero commands and zero attachments. Hashes of the other 22 pending diaries, command log and cursor matched afterward.

Local media storage, 2026-12-20. Expo confirmed receipt `34dbec78-6f4c-4ea0-8349-2fa402ac6846` for the [approved diary](../../apps/multiplexer/.exact/diary/sent/2026-12-20-storage.md) alone. The request contained zero commands and zero attachments. The hashes of the other 22 pending diaries, command log and cursor matched afterward.

Conversation notifications and curved sends, 2026-12-20. Receipt `051df8cf-895b-46f4-ba95-80cb06f5328e` covers the approved [notification diary](../../apps/multiplexer/.exact/diary/sent/2026-12-20-notification-delivery.md) and [send animation diary](../../apps/multiplexer/.exact/diary/sent/2026-12-20-send-curve.md). The isolated submission contained zero logged commands and zero attachments. The other 22 diaries stayed local.

Send and receipt motion, 2026-12-17. Receipt `dadad053-6e28-4d53-82c5-abd85cddc5bf` covers only the [approved diary](../../apps/multiplexer/.exact/diary/sent/2026-12-17-receipt-motion.md). The isolated request contained zero commands and zero attachments. Hashes of the other 22 diaries, command log and command cursor matched afterward.

Focused replies, 2026-12-17. Receipt `1b473962-4189-4a7d-b714-faba4ac39b41` covers only the [approved diary](../../apps/multiplexer/.exact/diary/sent/2026-12-16-reply-threads.md). The isolated submission included zero commands and zero attachments. Hashes of the remaining 22 diaries and the command log matched afterward.

Message motion, 2026-12-16. Receipt `aceba915-35ec-49f2-8eeb-f18610d5dd55` covers only the [approved diary](../../apps/multiplexer/.exact/diary/sent/2026-12-16-message-motion.md). The isolated preview matched the diary with no attachments. The other 22 diaries, all seven command entries and the command cursor stayed unchanged.

Simplicity and performance audit, 2026-12-13. Receipt `54797b3f-82ba-42d4-a0ae-ce2e0a51892a` covers only the [context menu diary](../../apps/multiplexer/.exact/diary/sent/2026-12-13-resource-review.md). The other 22 diaries, four command log entries and all attachments stayed local.

Welcome and sample inbox, 2026-12-13. Receipt `bf33e12f-e1f7-4771-be0b-dcf90eb22c02` covers only the [approved diary](../../apps/multiplexer/.exact/diary/sent/2026-12-13-welcome-sample.md). The other 22 diaries, four command logs and all screenshots stayed local.

Media viewer, 2026-12-12. Receipt `8f99c803-2314-4229-8314-280b5f96322b` covers only the [approved diary](../../apps/multiplexer/.exact/diary/sent/2026-12-12-media-viewer.md), with no command logs or attachments.

Resume dispatch, 2026-12-12. Receipt `29bdce5a-b998-42f4-929f-0c50ff56ceee` covers only the [approved diary](../../apps/multiplexer/.exact/diary/sent/2026-12-12-resume-dispatch.md), with no command logs or attachments.

Home swipe, 2026-12-12. Receipt `f32db6ce-f9e9-43e2-bf08-5e2ef0f7f4c2` covers only the [approved diary](../../apps/multiplexer/.exact/diary/sent/2026-12-12-home-swipe.md), with no command logs or attachments.

Build 14 packaging, 2026-12-12. Receipt `12447116-947b-4a9d-931b-14a705e3dc8d` covers only the [approved diary](../../apps/multiplexer/.exact/diary/sent/2026-12-12-scroll-preview.md), with no command logs or attachments.

Scroll return and Exact 3 migration, 2026-12-12. Receipt `c27fe9e3-01af-4a50-83ca-c3895b044494` covers only the [approved diary](../../apps/multiplexer/.exact/diary/sent/2026-12-12-scroll-return-and-exact3.md), with no command logs or attachments.

Sent symbol size, 2026-12-12. Receipt `52205d5c-6016-49b4-9237-b682dc6c7132` covers one [approved diary](../../apps/multiplexer/.exact/diary/sent/2026-12-12-sent-symbol-size.md), zero command logs and zero attachments.

iPhone release, 2026-12-12. Receipt `07efac6c-8410-4637-ba32-b24bbe967c8c` covers only the [approved diary](../../apps/multiplexer/.exact/diary/sent/2026-12-12-iphone-release.md), with no command logs or attachments.

Composer focus, 2026-12-12. Receipt `7ed2ff94-36c4-49e9-9cdc-9a3dea09ef2c` covers only the [approved diary](../../apps/multiplexer/.exact/diary/sent/2026-12-12-composer-focus.md), with no command logs or attachments.

Profile pictures, 2026-12-12. Receipt `0c52ea74-6f53-4824-b522-eecd6a0ee0c3` covers only the [approved diary](../../apps/multiplexer/.exact/diary/sent/2026-12-11-profile-pictures.md), with no command logs or attachments.

Conversation position, 2026-12-11. Receipt `0206d506-8c7a-4b1d-933c-142a1e2a845f` covers only the approved diary, with no command logs or attachments.

Preview verification, 2026-12-11. Rami approved only the [release verification diary](../../apps/multiplexer/.exact/diary/sent/2026-12-11-preview-verification.md). Receipt `bd92e066-4a57-4656-9812-5b249ce8292a` covers one diary, zero command logs and no attachments.

Warm launch, 2026-12-11. Rami approved only the [warm-launch diary](../../apps/multiplexer/.exact/diary/sent/2026-12-11-warm-launch.md). Receipt `c91446a8-77db-403f-8e92-efc13f3fb4f2` covers one diary, zero command logs and no attachments.

Send coordination, 2026-11-13: receipt `1fd77ab5-6f7b-4405-a4cb-7c2e74ce999d`, explicit approval for this one diary; zero command logs or attachments. Comparison diary remains local.

Send-list motion follow-up, 2026-11-13: receipt `06db05a9-355a-474a-8e44-807ea1d18f0f`, explicit approval for this one diary; zero command logs or attachments.

Send animation, 2026-11-13: receipt `2f4ff629-9277-4a43-a9c6-c6dbba6af9a6`, with explicit approval for one diary only; zero command logs or attachments. The comparison diary remains local.

Validation continuation, 2026-11-07: receipt `ac9481f6-814f-49b1-bbc1-33193c87b718`,
one diary, zero logged commands, sent with Rami's prior authorization. Findings:
saved native-test replay and the missing-cargo diagnostic above.

Findings go to the team through Exact's private feedback tool. Run it from
`apps/multiplexer/`: `bun exact.mjs feedback preview` shows what would go, and
`bun exact.mjs feedback send` sends it. The tool sends only the entries at the top of
`.exact/diary/` and the new command-log lines. It then moves those entries into
`.exact/diary/sent/`, so commit that move.

| Date | Receipt | What | Sent by |
|---|---|---|---|
| 2026-12-09 | `ca87e8d0-0ebe-4246-9707-5dcd5070e901` | Interactive back navigation. One diary, zero logged commands and zero attachments. | Codex, with Rami’s approval |
| 2026-12-07 | `3bf1ff75-37ae-455a-85b5-ccbd037f8fe2` | Receipt symbol diary. One diary, zero command logs and zero attachments. | Codex, with Rami's approval |
| 2026-12-07 | `2747df97-8191-4e3c-8cf7-c4177f3ea49e` | Shared iPhone updates diary. One diary, zero command logs and zero attachments. | Codex, with Rami's approval |
| 2026-12-07 | `fdba864e-a642-45c0-8e77-6bf4da4ff881` | GIF build-setting diary, including the simulator launcher finding. One diary, zero command logs and zero attachments. | Codex, with Rami's approval |
| 2026-11-14 | `bd01a39d-7eeb-49af-8aaa-4da06a4a6d4e` | One notification-cleanup diary: delivered-notification selection and worktree compiler identities. Zero command logs or attachments; other pending diaries preserved. | Codex, with Rami's yes |
| 2026-11-14 | `4e9f3d31-c7cb-4c50-9219-6399bebe6dcf` | One notification-tap diary: private activation metadata and runtime module naming. Zero command logs or attachments; other pending diaries preserved. | Codex, with Rami's yes |
| 2026-11-07 | `be9ec5d7-b554-4bc1-8762-38bedae7bf5a` | 1 diary (member/composer/group fixes: finding 155, new evidence for 42 and 116) and 21 command-log lines | Codex, with Rami's prior yes |
| 2026-11-06 | `a83c1989-e345-4828-8cb5-60c983aeb0df` | One branding diary, isolated from the backlog: native rebuild cost and manifest icon packaging. Zero command-log entries or attachments. | Codex, with Rami's yes |
| 2026-10-27 | `4c8a0a07-60a8-466e-ae9a-bef9a0b29f82` | 4 diary entries (findings 1 to 15, in their Rough sections) and 77 command-log lines | Rami |
| 2026-10-27 | `ac63ff5c-08e3-461b-ae7f-5f1598b2125b` | Findings 1 to 15 as issue files, rechecked at exact2 `cee509ac82`, in the entry `2026-10-27-findings-for-the-team.md` | Claude, at Rami's request |
| 2026-10-27 | `cea3ed9a-11b2-4359-9849-7cab26e44f59` | 2 diary entries (findings 16 to 19, and new evidence for finding 4) and 20 command-log lines | Claude, with Rami's yes |
| 2026-10-27 | `a3326479-5a74-4d5f-8ac3-1351e418d588` | 3 diary entries (finding 20, and new evidence for findings 9, 12 and 16) and 39 command-log lines | Claude, with Rami's yes |
| 2026-11-02 | `f63c011a-dedb-4c1e-ae6b-4bee50181ae4` | 7 diary entries (findings 21 to 29, 33 and 34, and new evidence for findings 13 and 15; from the B1 and inbox entries, findings 30 to 32 and 35 to 37, and new evidence for findings 13 and 17) and 287 command-log lines | Claude, with Rami's yes |
| 2026-11-03 | `623dd86e-723a-4d6d-a5e1-d671e965d0d9` | 17 diary entries (the tasks of 2026-11-02 and 2026-11-03, B19 included; the app's README not attached) and 63 command-log lines | Claude, with Rami's yes |
| 2026-11-03 | `c0048b5e-44e2-40f5-aae3-63299084a8f0` | 2 diary entries (swipe to reply on media and Copy for a photo; Send Later: findings 90, 91 and 93 to 95) and 1 command-log line | Claude, with Rami's yes |
| 2026-11-07 | `77e85bbe-29ca-49f0-9931-aac5ff2eb9d4` | 6 diary entries (the landing site of 2026-11-06; the TestFlight build, keyboard, Send, spinner and demo bug tasks of 2026-11-07: findings 143 to 150, 153 and 154, and new evidence for 45, 46, 116, 132 and 149) and 34 command-log lines | Claude, with Rami's yes |
| 2026-11-03 | `1a0285c9-b1bf-4f21-a7f9-69a05a6cfc20` | 1 diary entry (GIFs: finding 92, new evidence for 61) and 18 command-log lines | Claude, with Rami's yes |

The first two sends include finding 14, which was withdrawn after they were sent.

To take a send back: `bun exact.mjs feedback delete <receipt>`.

To send a new finding: write it as an issue file here and in the task's diary entry, add
its row above, then send. Each send needs Rami's yes.

Login-help feedback sent on 2026-11-12 with Rami's explicit approval: receipt
`8fbdbfd5-a50f-42b6-8faf-6a0277eaa0ed`; one generic diary and 13 task command-log lines.
Other unsent diaries and repository documents were excluded.

Release diary sent on 2026-11-12 with Rami's explicit approval: receipt
`dc85afe6-72cc-4298-a4bf-635dc4e3d139`; one generic diary, zero command logs and no
attachments. Other pending diaries and the command-log cursor were preserved.

## Pull requests to exact2

Rami prefers a pull request to sending feedback (2026-11-02): when a finding is a problem
in Exact's docs or recipes that we can fix, fix it in a pull request to exact2
(`ccheever/exact2`; `ccheever/exact47` redirects there). Send feedback only for problems
that are hard to fix ourselves or need the Exact team's view first. Rami's GitHub account
can only read exact2, so a pull request comes from the fork `rami-maalouf/exact2`. Work in
a separate exact2 worktree at `origin/main`, never in the checkout the app uses. exact2's
own rules bind there (`AGENTS.md`, `rules/RULES.md`): its "Writing" section, the six checks,
and a 3,072-byte cap on each recipe (`bun scripts/caps.mjs`).

| Date | Pull request | Findings | State |
|---|---|---|---|
| 2026-11-02 | [#1323](https://github.com/ccheever/exact2/pull/1323): the chat-thread recipe passes `check`, and swipe to reply has a section in `contract-for-agents.md` | 12, 28 | Open |
| 2026-11-02 | [#1325](https://github.com/ccheever/exact2/pull/1325): `verify` says the tests could not run, not that they did not compile | 33 | Open |
| 2026-11-02 | [#1326](https://github.com/ccheever/exact2/pull/1326): a git worktree of an app can take another worktree's simulator (a pitfall) | 43 | Open |
| 2026-11-02 | [#1327](https://github.com/ccheever/exact2/pull/1327): a bar under a virtualized list needs a background, or rows show through it (a pitfall) | 44 | Open |
| 2026-11-02 | [#1329](https://github.com/ccheever/exact2/pull/1329): `exact.mjs ios` waits for a drive of the app on its simulator | 43 | Open |
| 2026-11-02 | [#1337](https://github.com/ccheever/exact2/pull/1337): a HEIC larger than 256 KiB is sized from its `meta` box, not shown empty | 38 | Open |
| 2026-11-02 | [#1338](https://github.com/ccheever/exact2/pull/1338): five agent refusals name the step to write | 13 | Open |
| 2026-11-02 | [#1339](https://github.com/ccheever/exact2/pull/1339): `clock until state` takes the path `expect state` takes | 17 | Open |
| 2026-11-02 | [#1340](https://github.com/ccheever/exact2/pull/1340): a tap at a point scrolls its view in before it refuses the point | 47 | Open |
| 2026-11-02 | [#1341](https://github.com/ccheever/exact2/pull/1341): the native-module recipe names a module's folders, its secrets and its Swift mode | 9 | Open |
| 2026-11-02 | [#1342](https://github.com/ccheever/exact2/pull/1342): three guide lines that sent an agent the wrong way | 11, 24, 39 | Open |
| 2026-11-02 | [#1343](https://github.com/ccheever/exact2/pull/1343): `verify` names a role with a cap for a text size that cannot grow | 37 | Open |
| 2026-11-02 | [#1344](https://github.com/ccheever/exact2/pull/1344): `exact update` keeps an app's `/.exact/*` diary rule | 23 | Open |
| 2026-11-02 | [#1345](https://github.com/ccheever/exact2/pull/1345): `ensureBun` names the pinned Bun for a test file | 42 | Open |
| 2026-11-02 | [#1346](https://github.com/ccheever/exact2/pull/1346): the patch check compares an app's paths through symlinks | 46 | Open |
| 2026-11-02 | [#1347](https://github.com/ccheever/exact2/pull/1347): `lock` names a dependency a package gained or lost | 15 | Open |
| 2026-11-02 | [#1348](https://github.com/ccheever/exact2/pull/1348): `verify` keeps a screenshot of each page its largest-text pass reads | 34 | Open |
| 2026-11-02 | [#1349](https://github.com/ccheever/exact2/pull/1349): three compiler refusals name the form to write | 36, 37, 41 | Open |
| 2026-11-03 | [#1355](https://github.com/ccheever/exact2/pull/1355): a `target/` folder copied from another checkout names where it was built | 30 | Open |
| 2026-11-03 | [#1356](https://github.com/ccheever/exact2/pull/1356): `ios --device` checks the iPhone Rust target before it builds | 22 | Open |
| 2026-11-03 | [#1358](https://github.com/ccheever/exact2/pull/1358): warn when a header readout holds nothing the iOS bar draws | 7 | Open |
| 2026-11-03 | [#1359](https://github.com/ccheever/exact2/pull/1359): `contract vocab` names a tag's attributes, the list styles, and an image's sources | 9, 10 | Open |
| 2026-11-03 | [#1361](https://github.com/ccheever/exact2/pull/1361): the edit-sheet recipe's header is its sheet's bar on iOS | 66 | Open |
| 2026-11-03 | [#1362](https://github.com/ccheever/exact2/pull/1362): the theme recipe's icon token has the `svg` source the web needs | 67 | Open |
| 2026-11-03 | [#1363](https://github.com/ccheever/exact2/pull/1363): the permissions recipe says a refused request runs no `then` | 72 | Open |
| 2026-11-03 | [#1364](https://github.com/ccheever/exact2/pull/1364): `contract vocab` answers `members`, and the grammar says what a members file may declare | 61 | Open |
| 2026-11-03 | [#1365](https://github.com/ccheever/exact2/pull/1365): `caps` counts a file's lines as `wc -l` does | 59 | Open |
| 2026-11-03 | [#1366](https://github.com/ccheever/exact2/pull/1366): the agent's help and the guide name `state media` and what a drive cannot show of a video | 62 | Open |
| 2026-11-03 | [#1367](https://github.com/ccheever/exact2/pull/1367): the search card says the bar hides while the person searches | 65 | Open |
| 2026-11-03 | [#1368](https://github.com/ccheever/exact2/pull/1368): `check` names the scale of a sheet iOS draws scaled under a target finding | 48 | Open |
| 2026-11-03 | [#1406](https://github.com/ccheever/exact2/pull/1406): a press at a point followed by `drag` names the drag's own start point, `from` | 56 | Open |
| 2026-11-03 | [#1407](https://github.com/ccheever/exact2/pull/1407): a link's spoken name counts a labelled image inside it, as on the web | 32 | Open |
| 2026-11-03 | [#1410](https://github.com/ccheever/exact2/pull/1410): a large title opens when a route with no bar turns into one with a large title | 76 | Open |
| 2026-11-03 | [#1411](https://github.com/ccheever/exact2/pull/1411): the reference says how a virtualized list shows a row that is not an item | 20 | Open |

Contacts task, 2026-11-12: added evidence to findings 1 (native binding rebuilds) and 9 (permission discovery). With Rami's explicit approval, sent only `2026-11-12-phone-contacts.md`: receipt `402f5667-525f-4a76-afca-aaf3e107a941`. Zero command logs or attachments; other unsent diaries stayed local.

Migration evidence (2026-11-09): at upstream `94b8671f70fe2e25b307a40e7fce66dc27c9f802`, the updater still leaves JavaScript package file paths on the former checkout. See [checkout-depth finding](issues/20261102-an-app-checkout-at-another-depth.md#upstream-checkout-migration-2026-11-09). Feedback remains local.

2026-11-12: with explicit approval, sent only the push-reliability diary (one diary,
zero logged commands, no attachments). Receipt:
`236a21c9-38ae-4cc3-b8e0-2bb6b11fd3e5`. Other unsent diaries remain local.

Avatar task, 2026-11-12: with Rami's explicit approval, sent only `2026-11-12-bridge-avatars.md`, receipt `594fc919-b6ac-4b88-8a0d-52c99bc57f93`. Zero command logs or attachments; other diaries stayed local.

Group profile diary sent with explicit approval: receipt `e584da31-3ea8-456b-bbc4-d3fda3238d90`.
Only `2026-11-12-member-profiles.md`: one diary, zero logged commands, no attachments.
Other diaries and the command-log cursor were preserved.

Contacts integration, 2026-11-12: with Rami's explicit approval, sent only
`2026-11-12-contacts-integration.md`, receipt `8266a8d3-8d4c-4dbc-8932-0cfbef0edc0e`.
One generic diary, zero command logs and no attachments. Other unsent diaries and the
command cursor were preserved.
