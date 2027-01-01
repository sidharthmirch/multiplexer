# Mux: tasks

## Inbox and reply parity (2027-01-01)

- [x] Preserve typed focused replies when dismissing the view or jumping to the original.
  The standard composer still offers explicit cancellation.
- [x] Use the raw server time for a newest send echo confirmed in the live timeline.
  The SDK's ID-free preview still needs the usual lookup before the live echo is available.
- [x] Count distinct sync arrivals during an optimistic read, excluding edits and own sends.
  Sliding sync now requests ten events per room. Arrivals outside that window still depend on SDK counts.
- [ ] On a Mac, run `InboxLoadTests` and `ReadClearTests`. Measure fresh and warm inbox loads
  with the larger sync window. On iOS, check rapid sends, deletion and relaunch, burst badges,
  and closing, reopening, cancelling and sending a reply draft.

## Fork-only web notification pairing (2027-01-01)

- [x] Add explicit paste and confirmation, a retryable registration, and an
  independent remove operation. A failed removal stays visible in Settings.
  If removing the pusher and signing out both fail, show the companion's
  immediate revocation option. The existing pending logout retries on the server.
- [x] On Windows, the Contract and data type checks passed with cached compilers.
  The focused suite passed 17 tests with two Apple-only cases skipped. The changed
  Swift sources parsed with the Swift grammar on Windows.
- [ ] On a Mac, run `scripts/setup-matrix-sdk.sh`, compile against the pinned
  bindings, and run `bun test scripts/web-push-pairing.test.ts scripts/push-registration.test.ts`
  followed by the authored iOS suite.
- [ ] Use disposable local Synapse and synthetic accounts. Keep its gateway
  traffic local. Confirm the exact event-only registration and disable body
  via the local server. Test an old Keychain session, a declined paste,
  malformed text, cancellation, confirmation, clipboard replacement,
  restart, offline retry, disable, sign-out, and a subsequent second account.
  Verify native push entries and push rules are preserved.
- [ ] Run the account and storage checks from the testing standard and obtain
  review before recommending an iPhone build.

## Fork-only app activation (APP-LINK, 2027-01-01)

- [x] Declare the iOS activation scheme through the local host patch. Exact's
  stock host does not claim it. This commit stays in the fork.
- [x] On Windows, prepared the patched host from a fresh checkout, passed three
  packaging and ingress checks, and compiled the Contract with the pinned host's
  cached compiler (`[]`). The Swift batch fixture was skipped on Windows.
- [ ] On a Mac, prepare a separate Exact checkout with `bun scripts/setup-exact.ts <new-directory>`.
  Use that same checkout for the app build and `EXACT2=<new-directory> bun test scripts/app-activation-link.test.ts`.
  Check the final signed app's plist for `muxsid` in both its registered URL types and
  its activation-only list.
- [ ] Open `muxsid://open` from Safari after terminating the app, while a signed-in
  chat or Settings is already open, and while signed out. Compare to normal launch
  or return to the foreground. Repeat with the crafted URLs in the test on a
  disposable account. Verify no chat, sign-in, sign-out, send, or web page is opened
  by the URL. Tap a test notification as a control.

## New Conversation search (2027-01-01)

- [x] Show saved matches during directory loading and failure. Keep separate login choices and open existing rooms directly, including explicit search for a hidden-number chat.
- [x] Windows Contract build and focused Bun tests. Seven new regression cases fail on `4babc98f` and pass with the fix. The Matrix ID and member Message compatibility case passes on both.
- The broader `info.test.ts` check stops at its source fixture lookup on both `4babc98f` and this branch.
- [ ] On a Mac, refresh the copied SDK sources, run MatrixCore's synthetic `ConversationsTests` and `PeopleSearchTests`, and build iPhone and Mac. Drive iPhone compose, Mac compose and Command-N from an open room, and Inbox People hand-off. With synthetic contacts, change permissions (including a limited selection), select among two bridge logins, and check a merge with a hidden number. Verify existing rooms open without a create request, and check directory failure and retry, full Matrix IDs, and member Message.

## Homeserver handoff (NET-01, 2027-01-01)

- [x] Discover through the account domain over HTTPS at signed-in restore and after five minutes away. Send `whoami` credentials only to the advertised candidate or the saved fallback. Require exact user and device IDs and refuse redirects in both discovery and verification.
- [x] Pause the original SDK client and reopen the same store with sends held. Publish the new address and prior address in the app and extension's Keychain item. Reject an intervening session refresh and stale extension writes. A failed move leaves the prior route available.
- [x] Windows verified the Contract build (`[]`), 61 login and send Bun tests using LF sources, Swift syntax parsing, and the two-address loopback TLS fixture. The native notification, session and handoff tests require Apple tools.
- [ ] On a Mac, run `scripts/setup-matrix-sdk.sh`, `scripts/test-matrix-core-macos.sh --filter HomeserverMoveTests`, the native notification and session script tests, and the iOS and Contract gates. Use the disposable local backend below for the signed-in checks.
- [ ] On iOS, sign in through the old address and upgrade in place. Keep the same device, keys, encrypted history, drafts and Spaces. Check cold launch and a return after five minutes away with delayed discovery. Leave the old address serving while enabling the new one and verify app sync and notification decryption use the committed route.
- [ ] Exercise wrong user, wrong or omitted device, invalid TLS, both redirect stages, and offline discovery. Assert the redirect trap receives no request and the old record remains in use. Cut only the new route after publication and confirm rollback. Cut both routes and confirm the saved route survives.
- [ ] Hold the SDK send response and test text, reply, photo and voice across the move, including an already queued send, a new send waiting at publication, rapid sends, refusal, offline recovery and termination mid-send. Verify each message arrives once in its original destination. Pause the main app immediately before and after `publishHomeserver`, terminate it in each case and relaunch. Check the notification extension across both boundaries. Run the applicable pre-release soak because this changes login, storage and sending.
- [ ] Security review covers authority and path parsing, TLS and token placement, the pinned SDK's request handling after publication, cross-process token refresh and Keychain publication under suspension, and replay of queued transaction IDs across the two addresses.

Use `scripts/homeserver-move-fixture.py --upstream-port <local Synapse port> --cert <local chain> --key <local key> --control <temporary JSON>` with a disposable Synapse whose server name is `localhost:9443`. Both TLS addresses forward to that single test backend. Use a local CA trusted by the disposable Simulator and SDK, with `localhost` and `127.0.0.1` in the certificate's SANs. Supply separate `--candidate-cert` and `--candidate-key` files from an untrusted CA to test only the candidate's TLS failure. Keep fixture certificates and accounts local. Start with `{}`. Atomically replace the control file with `{"moved":true}` to advertise the candidate while the old route remains up. Set `candidate` to `wrong-user`, `wrong-device`, `redirect` or `offline` for the corresponding failure. Set `discovery_redirect` to `true` to exercise the discovery redirect. Use `"old":"offline"` to close the old route. `discovery_delay` and `send_delay` hold the corresponding responses for the given number of seconds. The fixture reports route and send status without logging credentials.

## Chat relaunch (OPEN-01, 2027-01-01)

- [x] Keep a newer confirmed event from a filling live page in the room snapshot. Cover overlapping events with equal timestamps, a newer page without overlap, an older partial answer, and an immediate disk-first open after relaunch.
- [x] Run the focused Windows Bun tests, Contract build and type check. The initial shell needed Cargo on PATH and the isolated checkout needed the local Exact packages linked into its ignored dependency directory.
- [ ] On sudu, run the native iOS chat checks. Record at least 15 matched synthetic cold opens per build for buildC, buildF and the candidate. Seed a known confirmed send and include a room opened before history finishes filling. Count opens showing an older page and record its visible duration. Report median and p90 from tap to first transcript content and to the newest confirmed row, plus the frequency of misses and visible jumps. Check the candidate still opens from disk when offline.

## WhatsApp number visibility (2027-01-01)

- [x] Apply confirmed WhatsApp DM number rules before inbox, pins, aggregate reads, reminders and merge projection. Keep individual hidden chats available through Manage Numbers and search.
- [x] Offer one account-scoped bulk write with counts, Include pinned off, independent notification rules and retry after a failure. Validate selection handles against the signed-in store and current receiver evidence.
- [x] Reject old inbox snapshots without number eligibility and prevent a projection from before a successful local visibility write from re-saving the inbox snapshot.
- [x] Run the Contract build and type check, the Windows Bun app suite and the platform-independent number-name sheet check.
- [ ] On a Mac, run SDK setup, the focused MatrixCore tests (including AccountDataChange, RoomKinds, ScopeSettings, Merges and ReadClear), the Swift-backed chat-numbers script and the native iOS suite. Drive the switcher and sheet on synthetic iPhone data. Check both pin choices, the all-hidden merge, open drafts and explicit hidden-chat navigation, badges and offline relaunch.
- [ ] Group receiver evidence remains unresolved. Validate trusted identifiers for real bridge metadata with a non-private test fixture before expanding coverage.

## Group replies (TH-01 and TH-02, 2027-01-01)

- [x] Confirm `46dcb3ec`, `b33fc106` and the group quote and count refinements are on `origin/main` at `4babc98f`.
- [x] Cover three consecutive unresolved group replies with synthetic messages. Each shows a Reply chip. Loading one original replaces its own chip with a quote while its neighbors keep theirs.
- [x] Pass 707 Windows Bun tests, with one existing skip, and the Contract error check. Windows Git converted the checkout to CRLF, which the existing Bun harness rejected. The tests passed with LF sources.
- [ ] On a Mac, run native iOS tests and drive a synthetic group and direct chat at 375 points in light and dark at default and largest text sizes. Check quote and count targets, scroll restoration, swipe and long-press near the pill, and group send-flight alignment. Check quote navigation in the Mac app.

## Live recording waveform (VOICE-02, 2027-01-01)

- [x] Reconstruct the pinned Exact baseline in a separate checkout and carry the renderer and timing tests in the Mux integration patch. Windows Git's CRLF conversion blocked patch application on the first attempt. Verify using LF patch inputs and disable conversion in the fresh Exact checkout.
- [x] On Windows, verify the complete patched tree, parse the changed Swift sources with Tree-sitter, and verify the recorder, writer and public RMS read against the patched baseline. Run the Exact setup argument test with Bun.
- [ ] On a Mac, run `packages/recording/test/waveform.swift` as described in its header, then build for iOS and macOS with the patched checkout. Drive record, stop, cancel, restart and draft in Mux. Measure actual 60 Hz and 120 Hz cadence and check a long recording, width changes, stalls and background resume.
- [ ] Compare baseline and candidate using identical input PCM, including decoded frame count, sample values for lossless audio and codec priming for lossy audio. Record the Exact revision, patched tree and recorder blob with the candidate artifact hash. The signed baseline's build-time Exact source is still unverified.

## iPhone inbox layout (2027-01-01, INB-03a)

- [x] Establish a two- and three-pin synthetic fixture, with a 180-chat variant for scroll measurements.
- [x] Adjust the title inset and compose glass, names, dividers, inline prefixes and bottom capsule. Windows passed the Contract build and 698 Bun checks with LF Contract sources. The test harness treats CRLF as syntax.
- [ ] Capture matched before/after iPhone stills and confirm that scrolling and return gestures are no slower. Run native tests and review previews on macOS. Use the [fixture steps](evidence/inbox-parity/README.md).

## iPhone pin status (2027-01-01, INB-03b)

- [x] Show unread counts, mentions, mute state and manual unread in the pin caption, with the full name and count for VoiceOver.
- [x] Show generic incoming media labels on eligible live pins. Cover hidden direct numbers, a visible merge with a hidden route, stale cached pins, simultaneous updates and dismissal on read in the Windows Bun tests. Compile Contract on Windows. The Bun harness requires LF sources.
- [ ] Run focused MatrixCore merge visibility tests and native iOS and Mac gates on a Mac. Capture and drive the [synthetic pin states](evidence/inbox-parity/README.md#pin-status-and-balloons-inb-03b) to verify layout, gesture handling, VoiceOver and balloon lifetime.

## Read-only chat footer (2027-01-01)

- CHN-01 uses the signed-in member’s Matrix power levels for the applicable plaintext or encrypted event type. Failed lookups and pending state leave the composer available. Confirmed denial replaces composition controls in the active room with a footer.
- The open room observes changes to relevant Matrix state. A denial preserves saved and in-progress drafts, stops an ongoing recording into a draft, and keeps existing replies readable.
- Windows integration passed the Contract error gate and 238 targeted Bun checks. One Swift-backed fixture was skipped. Synthetic tests cover permission changes, room switches, stale accounts, writable discussions and draft recovery with a hidden merge default.
- Mac verification remains to copy the pinned SDK and MatrixCore, run Swift fixtures and native tests, and check a power-level change in an open synthetic channel alongside a writable discussion, including large text, the keyboard and recording.

## iPhone compose and group pictures (2027-01-01, INB-03c)

- [x] Set the iPhone compose symbol to 16 pt in the existing 44 pt button. Share the two-, three- and four-picture treatment between pins, rows and search. Use current joined memberships and photos already in the media cache. Strip collage references from warm snapshots.
- [x] Suppress collages for hidden scopes, hidden numbers and unresolved WhatsApp groups while any line is hidden. Cover live projection, scope changes, warm launch and synthetic layouts. Windows passed Contract, 712 Bun tests with one skip, and Swift syntax parsing.
- [ ] Ask Sid about adding a preview privacy setting before showing two-line pin text. The existing live media balloon conditions govern generic media labels.
- [ ] On a Mac, run SDK setup again, compile MatrixCore and run the focused scope and avatar tests. Run the iOS and macOS gates and the [synthetic layout and scroll checks](evidence/inbox-parity/README.md#compose-and-group-pictures-inb-03c).

## Article link cards (2027-01-01)

- LNK-02 retains authored links, destination warnings and the original copy and open actions. Matching attachment metadata precedes the existing device lookup. Article media remains tied to the originating Matrix event. Matrix notices and older snapshots keep the previous text-first layout until the message type is known.
- Windows evidence: 698 app tests and the targeted chat-order script check passed, with 1 app test skipped. Contract compilation passed with the existing warnings. The root script suite encountered macOS and POSIX tool dependencies on Windows.
- Mac verification remains to sync the pinned SDK and MatrixCore copies, run Swift tests and iOS verification, then check default and accessibility text sizes using synthetic events, including encrypted media and failed fetches. Measure the reference width and check scroll position when the image arrives.
- ADS-01 remains open. SSH host-key verification blocked inspection of the deployed bridge. Upstream’s structured notice alone does not establish that the required Telegram placement, media, reporting and view handling can be preserved.

## Message menu and composer (2027-01-01)

- [x] Confirm the base already uses tap haptics for inbox actions, a 48 pt Send target with a dimmed disabled icon, reply eligibility guards and a reaction bar that fits at 375 pt.
- [x] Group visible actions and include both dividers in menu placement. Mark the account's quick reactions and reuse the existing lift on media, voice, files and large emoji. Match the scheduled bar to replies, gate the hold haptic, use the search icon for GIFs and give voice Play a 44 pt target.
- [x] Windows passed 57 focused Bun checks using LF Contract sources, the prebuilt Contract compiler with zero errors and five existing warnings, and the app TypeScript check.
- [ ] On a Mac, run the native gates and drive a synthetic direct chat, group and encrypted chat at 375 pt, with light, dark, largest text and Reduce Motion. Check an own, received and failed message menu, selected reactions and VoiceOver, lifted media, scheduled bar with an active reply, Play beside the scrubber and the existing Send flows. Check gesture and hold haptics on an iPhone.
- [ ] Optional menu geometry awaits approval. Film the `+` panel and keyboard handoff before changing its timing.

## Private contact links PEOPLE-01 (2027-01-01)

- [x] Match existing verified direct endpoints to a unique authorized card using exact international numbers or exact email. Suppress shared identifiers, conflicting evidence and uncertain endpoints.
- [x] Review suggestions from New Conversation or Chat Info. Support manual links, dismissal and undo, Link & Merge, and unlink. Keep local writes account-scoped and reconcile merge retries with the existing serialized server-side operation.
- [x] Match verified iMessage email in local search. Preserve explicit chat titles and keep contact photos deferred pending a revocable in-memory image source.
- [x] Rebase onto HIDE-01 and apply its number visibility to suggestions and saves. On Windows, the Contract error gate returned zero errors and Bun passed 704 app tests with one existing skip. Bun ran from an LF-normalized scratch copy because the Contract harness parses fixed newline patterns.
- [x] On the Build G base, the Windows Contract error gate and 170 targeted Bun checks passed with one Swift-backed fixture skipped. The picker regression covers hidden numbers in manual merges, private contact reviews and existing links.
- [ ] On Mac, run the offline Swift fixtures and the focused MatrixCore suite. Compile the refreshed SDK copy and verify native iOS and macOS flows with synthetic contacts, including permission narrowing, account-switch rejection, relaunch, merge failure/retry, Unmerge, and largest text size.
- [ ] Upgrade in place from the previous signed build with a synthetic account. Check login, drafts, Spaces and existing manual merges. Confirm link and dismissal persistence across relaunch, isolation across accounts and sign-out, atomic recovery after a failed write, and the protected, backup-excluded local store. Inspect persisted records for raw contact data and run the storage soak, memory comparison and 15-run timings before recommending the build.

## Legacy iMessage direct chats (2027-01-01)

- [x] Trace portal state and the baseline title, room count and counterpart paths. Confirm the legacy bridge does not publish functional members or the modern DM type for the affected chats.
- [x] Verify the bridge bot by its Matrix ID and direct portal state. Keep explicit room names and use the remaining participant for generated titles and search.
- [x] Use the existing address-book lookup for numeric iMessage IDs and show a decoded number or email when the bridge profile supplies no name. Email matching and contact photos require extending the native contact payload and its consumers.
- [x] Pass 22 focused MatrixCore simulator tests, three offline checks, the Contract error gate and all 22 authored iOS tests. The auth tests use loopback fixtures.
- [x] Verify that both unnamed DM fixtures show their contact and iMessage badge in the inbox. Capture the legacy DM in search, chat and chat info. Both the iMessage and Matrix group controls keep their group headers and sender bylines.
- [x] Use the verified bridge bot in notification previews. The SDK loopback probe checks the DM title, recipient count and network with and without functional members. Both group controls retain group context. The follow-up passed 26 focused MatrixCore tests including the loopback probe, a separate rerun of all eight iMessage tests, the notification service and communication intent checks, Contract, and all 22 authored iOS tests.

## Spaces slice 2 review fixes (2026-12-30)

- [x] Compile the sheet conditions and grouped-list footers. Use portable symbols for visibility, reorder controls and the Hidden disclosure.
- [x] Open private and shared chat management through separate actions. Match the analytics allowlist to the authored route templates.
- [x] Scope network and shared-space rules to the current account. The regression fails when the old bindings read another account’s overrides.
- [x] Update Bun coverage for the private-to-shared creation path, delete confirmation, selectable hidden rows and the settings sections. App tests passed 662. Scripts passed 37 with seven archive or distribution checks skipped. One app case and 30 script cases require native builds or Simulator and were excluded.
- [x] Run the prebuilt Contract error gate with seven frozen Exact packages. Exit 0, no errors or symbol warnings, and the lockfile checksum matched. Full diagnostics list five warnings about list layout or traversal, action reads and platform accent color.

## Rich link labels (2026-12-30)

- [x] Carry anchor boundaries from MatrixCore to the timeline. Keep plain text for previews, quotes, notifications and search. Allow HTTP and HTTPS with a host, mailto and tel. Keep rejected labels inert.
- [x] Disclose mismatched and obscured destinations, confirm deceptive addresses, preserve prose above its first web preview, and offer Copy Link in the message menu.
- [x] Keep Matrix mentions inert, fall back from empty span arrays, preserve surviving anchor indexes, keep display joiners and use the visible held emoji label for accessibility.
- [x] Pass 664 app checks and 35 script checks, with seven release-artifact checks skipped. The prebuilt Contract compiler returned zero errors and the seven frozen package installs preserved `bun.lock`.
- [ ] Run the seven added `FormattedTextTests` and verify the dialog on the Apple host in a later native validation run. This branch was checked with Bun and the prebuilt compiler.

## Incoming mentions (MNT-01, 2027-01-01)

- [x] Reuse the existing rich-link spans. Resolve Matrix user pills by room member ID, keep them inert, and emphasize actual personal and room mentions. Preserve the visible name in quotes and copied text. The inbox and push use already stored members and fall back to the received label.
- [x] Windows Contract error gate, synthetic Bun suite and Swift syntax parsing. Swift type checking and XCTest require the Mac. Run SDK setup, `FormattedTextTests` and native iOS verification. Check mention rendering and VoiceOver in the transcript, link cards, focused replies and notifications.
- [ ] Confirm the repeated-edit wire payload on the Mac. In the pinned SDK, remote timeline edits compare mentions against the original event, so a user first added in an edit can be notified by a subsequent edit that retains the mention. Keep sending and autocomplete pending until the edit path preserves all current mentions in `m.new_content` and pings only additions to the previous version. [Pinned SDK edit implementation](https://github.com/matrix-org/matrix-rust-sdk/blob/14a0ada4fcb3a93f47248b6abefbd04ceaf71e5d/crates/matrix-sdk/src/room/edit.rs#L155-L165).
- [ ] Verify the composer caret on Apple hosts and safe serialization for tab changes, retries, replies, edits and captions. Telegram suggestions require a verified username source. Sid's approval is required for each dedicated bridge test group before proving delivery.

## iPhone media panel (MEDIA-01A, 2027-01-01)

- [x] Put the panel in the keyboard toolbar's reserved region with a 10 pt gap, 46 pt minimum rows, flexible body labels and bounded vertical scrolling. Retain the reservation until the returning keyboard settles.
- [x] Pass the Contract error check, 62 focused Bun checks and Tree-sitter Swift syntax parsing on Windows. The synthetic cases cover a multiline reply draft with an attachment, focus return, reopened panels and navigation. The Bun action harness needs LF Contract inputs, so the checks ran in a temporary LF copy.
- [ ] On a Mac, compile and run the iOS native gate, and smoke-test the macOS attachment UI. With a synthetic iPhone chat and camera roll, capture standard and accessibility stills and record opening, scrolling and dismissal on a real iPhone. Measure the gap and inspect every transition for overlap, a dropped composer or a moved scroll anchor. Check keyboard up and down, repeated toggles, Back, multiline and reply drafts with a staged file, narrow and rotated screens, reduced motion and transparency, unavailable camera, and no library permission. Verify Send is triggered only by an explicit press.

## Search, composer and file label candidate (2026-12-30)

- [x] Combine the search, list settling, preview, background send and composer changes with `w43/vcf-01` on `c9bd7ba5`. Keep the running-backfill cancellation and its fake SDK test from `46978e12`. Leave the provisional send ordering and timestamp correction out.
- [x] Review the two wrapping contact labels from the VCF review. They use list row layout with 3–4 point gaps and default wrapping. The file label uses explicit word breaking with a 1 point gap. Leave the contact labels as written pending evidence of the same sizing defect.
- [x] Pass the existing script ordering check, four macOS `ChatOrderTests`, `ArchiveMarksTests` and the offline `testListAndMarkRules` on both revisions. Run identical temporary macOS fixtures with a fake SDK and homeserver. The cross-device same-sender lookup failure, relaunch with a `.local` latest event, and distinct message at 120 all pass on both. Both show `[140, 200]` instead of `[200]` when A was deleted at 100 and returns at 140 alongside reply B at 200.
- [x] Run SDK setup, Contract (0 errors, 2 existing warnings), app tests (638 pass), scripts tests (64 pass, 9 skip) and macOS MatrixCore (246 pass, 1 auth skip, 1 existing SDK revision-length mismatch). The running-backfill cancellation test passes. The baseline macOS run has 224 pass with the same skip and SDK mismatch.
- [x] Stop preview-name requests on login expiry. The fake SDK test started four requests before expiry on both revisions. On `ec8c3240` it reached 12 and started one fresh request. With the fix, expiry cancelled the four active requests and started zero queued or fresh requests.
- [ ] Run the iOS Simulator upgrade over `c9bd7ba5` once the disk decision permits it.

## Inbox slot review fixes (2026-12-30)

- [x] Cover a missing community row with confirmed membership, a server-confirmed departure, and a deleted legacy label. Hold pending, failed and cached answers out of slot removal. Keep a newer selection made while a label deletion is pending.
- [x] Cover scope taps during successful and failed sign-out, and space creation requested or answered while the session is ending.
- [x] Cover another account's persisted network, community and label choices with full inbox rows on first display. Keep adoption of ownerless slots from older builds.

## iPhone build 20 (2026-12-25)

- [x] Check build 19 on both destinations. It lacked Storage. Bring the Storage changes alone onto main, preserve the earlier notification fixes and leave the toolchain migration on its own branch.
- [x] Pass the contract check and 151 Bun tests. Seven tests require release artifacts. The first iOS verification caught a 20-point Storage target and a missing cross-platform icon fallback. Add a 44-point minimum and a portable drawing, inspect the Settings and empty Storage screens, then repeat verification on iPhone 17. All 21 tests passed, light and dark checks and relaunch were clean, and all 23 screens fit at maximum text size. The optional Lean tooling was unavailable.
- [x] Restore missing locked Cargo dependencies and regenerate stale SDK stat caches. Under heavy machine load, packaging the preview exceeded the 30-second test limit twice. With a three-minute limit the same assertions passed in 69 seconds. All 13 applicable archive checks passed. The separate App Store export check was skipped.
- [x] Publish main at `0844987` to the [existing AppDrop](https://appdrop.app/d/nb2nfrv68c). Recheck the source bundle, recipient signing, build 20 and revision 18. No access changes.
- [x] Export the same archive with the matching development profiles after automatic signing selected a wildcard profile. Verify signatures, shared groups, notification entitlements, matching executable UUIDs for the app, notification extension and three frameworks, and Storage in both modules. CoreDevice confirmed the in-place update from 0.1.0 build 19 to 20. No app launch, chat access or deletion on the paired phone.
- [x] Send the approved release diary alone. [Receipt and scope](../docs/exact-feedback/README.md#sent-to-the-exact-team) exclude the 22 other pending diaries, commands and attachments.

## Local media storage (2026-12-20)

- [x] Add Settings > Storage to the shared app sources, with a size chart, cache categories, chat totals, sent and received filters, a review sheet, automatic downloads and an oldest-first size limit. Count hard-linked share copies once. Clean up the recorder and encoder inputs after successful voice enqueue.
- [x] Exercise the native screen on a dedicated iPhone 17 simulator with a temporary Settings start route and synthetic files. 763.9 MB became 681.4 MB after clearing only 82.5 MB of sent audio. Setting a 500 MB limit left 482.3 MB. Removing 57.5 MB of received audio by chat left 424.8 MB, then Clear Media Cache left 0 B. Checked cancellation, persisted switches, light and dark appearance, an unreadable folder and Try Again. No real account used.
- [x] Add offline checks for hard links, symlink exclusions, file replacement during review, older file attribution, the size threshold and automatic requests with a fake account. Normalize the Mac's equivalent /var and /private/var paths before checking the removal boundary.
- [x] The contract check, 113 Bun tests and all 21 native iOS tests passed. The final simulator build cleared the full 763.9 MB fixture and showed an empty folder on disk. Rechecked the chart and stacked rows at the largest system text setting. Restored the normal startup route before the full suite.
- [ ] Verify playback after redownloading encrypted media, send-queue recovery and cellular behavior on a physical test phone. The chart measures app download files. It excludes the SDK store, temporary working files and system-managed caches.

## Chat notifications and curved sends (2026-12-20)

- [x] Reproduce a late push with the pinned host presenter. After the initial cleanup it requested both a banner and a list entry. Verify that the open conversation filters matching pushes while at the newest message, forwards taps and other alerts, and restores the host delegate when leaving. Refresh cleanup on activation and when the cached transcript becomes live. See [notification handling](../docs/notification-taps.md).
- [x] Reproduce a raw fallback missing any account scope and a stale push acquiring another account's destination. Register a marker derived from the random per-sign-in store identifier. Check scoped and unscoped fallbacks, other accounts, other rooms, expiration, sender photos and malformed destinations. Existing raw alerts without an owner cannot safely be selected.
- [x] Reproduce a LinkedIn conversation with a bot invitation, 50 old messages and one fresh message using the pinned Synapse HTTP pusher and an offline gateway. Without the module the gateway received 52 requests. With it only the fresh message arrived. All ten [offline tests](../server/test_mux_push.py) passed, including sandbox, bot warnings, retries and unsupported versions. Check the Ansible module paths and digest locally. The one-minute grace period protects messages triggering room creation but can admit recent imports or miss an unusually delayed first message.
- [x] Restore the outgoing text bubble's horizontal lead, contraction and leftward expansion while keeping the list and receipts coordinated. A short text on a 402-point-wide iPhone simulator narrowed to 48 points and settled at 66. The preceding build narrowed to 58 and the earlier curve to 50. Inspect short, multiline and focused sends using fictional data.
- [x] Check dark and light appearances and Reduce Motion. The normal-speed recording stays in this checkout with the other ignored captures.
- [x] Pass 149 Bun checks across the app and scripts, including the simulator communication intent test. Seven archive and distribution checks require release artifacts and were skipped. Compile the notification extension against the iPhone SDK and run the Contract JSON check. Check the Exact issue format with the local Exact 2 issue tool.
- [x] Rebuild after correcting the activation observer's Swift capture warning. Verify the installed app and module match the new binaries. All 20 native iOS tests passed. Light and dark screens and relaunch had no findings. All 22 screens fit at the largest text size. The optional Lean check was unavailable. Shut down the simulator.
- [x] Deploy the [server change](../server/README.md#suppressing-bridge-setup-and-imported-history) from the configured MacBook after rerunning the ten offline tests. Synapse 1.164.0 restarted successfully. The playbook reported four changes and zero failures. Self-check reported 36 OK and zero failures. The deployed file and configuration matched the local SHA-256 `59b8b862a2a9c87cee27b428dfb372ce850236a40361da76f20de28ac284c090`. Module import passed. Matrix returned 200 and Sygnal rejected GET with the expected 405. Docker logging was disabled, so startup warnings could not be checked.
- [x] Publish `fbc4b3a` from main to the [existing AppDrop](https://appdrop.app/d/nb2nfrv68c). Independent readback confirmed build 19, revision 17, the original bundle ID and recipient signing. All 13 archive checks passed. The separate distribution export check was skipped. Confirm the foreground handler in the release module and the shared scope source in the matching extension symbols.
- [x] Send the two approved Exact diaries in isolation. [Receipt and scope](../docs/exact-feedback/README.md#sent-to-the-exact-team) exclude other diaries, commands and attachments.
- [x] Export the published build 19 archive for direct installation. Verify both signatures, profiles, shared access, development push and matching executable UUIDs for the app, notification extension and three frameworks. Update the paired iPhone 16 Pro in place. CoreDevice reported a single Mux installation under the original bundle ID, changing from 0.1.0 build 18 to build 19. The app stayed closed.
- [ ] Check physical delivery, cleanup and live bridge imports with approved test accounts. No real account access or test messages during installation.

## iPhone build 18 (2026-12-17)

- [x] Push `bae7612` on main. Verify the pinned Exact Apple host at `79621e7ce`, matching MatrixCore source copies and 15 passing publishing, installation and configuration tests.
- [x] Update the [existing AppDrop](https://appdrop.app/d/nb2nfrv68c) from build 17, revision 15 to build 18, revision 16. Confirm the original bundle and recipient signing with an independent readback. The archive passed 13 checks, including GIF configuration, production push, sender photos and matching symbols. The remaining test requires a separate App Store distribution export.
- [x] Export that same archive for the original direct installation. Verify executable UUIDs for the app, extension and three frameworks, both signatures, device profiles, shared access and development push. Install in place on the paired iPhone 16 Pro. Device metadata showed Mux 0.1.0 changing from build 17 to 18, the same identifier and no new icon. Mux 3 remained on build 1. Neither app was launched. Frame pacing on a signed-in phone remains unverified.
- [x] Use the installed CoreDevice tools for version checks and installation. Xcode's newer device and simulator wrappers stalled in first-launch setup. Ending only those setup subprocesses let the wrappers run the installed tools and the release build complete. No system configuration was changed.

## Send and receipt motion (2026-12-17)

- [x] Send only the [approved diary](../apps/multiplexer/.exact/diary/sent/2026-12-17-receipt-motion.md). Verify the [receipt](../docs/exact-feedback/README.md#sent-to-the-exact-team), empty attachment and command lists, and unchanged hashes for all 22 remaining diaries, the log and the cursor.
- [x] Run native iOS verification on the restored build. All 20 tests passed. Light, dark and relaunch checks had no findings and all 22 screens fit at the largest text size. These checks cover the signed-out and sample routes. The optional Lean check requires Lake, which was unavailable.
- [x] Reproduce the jump in the installed iPhone simulator build with fictional data. Earlier messages in a short focused list moved about 78 points in one frame. Grow the new row over 320 ms and follow the bottom as it fills the space above the keyboard. Measure where the bubble lands, including the controls below a voice note.
- [x] Check the [main chat](evidence/iphone-receipts-20261217/main.png) and [focused exchange](evidence/iphone-receipts-20261217/focus-gap.png). Reduce the clear space between Read and the next outgoing bubble from about 35 to 16 points at standard text size. Move Delivered down as a new send lands and replace it with Read when a receipt arrives. Keep the previous Read marker when the new message is still unread.
- [x] Reproduce a second send waiting over 1,020 ms after a multiline reply. A stale scroll event said the list was away from the end while all replies fit above the keyboard. Use the measured height too. Verify [movement at 120 ms](evidence/iphone-receipts-20261217/double-after-mid.png) and the [settled message](evidence/iphone-receipts-20261217/double-after.png) with an empty composer.
- [x] Check that a [voice note](evidence/iphone-receipts-20261217/voice-gap.png) keeps its final position as Show in Chat appears. Open the original above 28 additional replies and [send from the top](evidence/iphone-receipts-20261217/end.png). The exchange scrolls to the new message and stays open. Check light and dark appearances and a second send with Reduce Motion.
- [x] Inspect a normal-speed iPhone 17 simulator recording from the installed build, including the incoming message after typing. Export all 898 frames of the chat segment at their original timestamps. At 402 points wide, the last row of Read text and the first row of blue left 16 clear rows in all three captures, including voice. The recording stays local.
- [x] Run 108 Bun tests, including separate receipt selection for direct exchanges, grouped readers and pending replies. Strict TypeScript passed with temporary declarations for the Exact host packages. The full contract build passed after separating the Reduce Motion rendering path from the literal exit animation.
- [x] Remove the fixture and compare all 162 app sources with the project. Confirm the signed-out welcome screen on the installed app and the native test host. Check the feedback index and evidence links. The issue format check passed using Exact's historical checker at `c4dcc6349d` after correcting the header of the existing shared-element finding.
- [ ] Check physical frame pacing and network receipt timing with authorized test devices. The simulator used fictional events. No live account or shared preview was changed.

## Focused replies and read receipts (2026-12-17)

- [x] Send only the [approved reply diary](../apps/multiplexer/.exact/diary/sent/2026-12-16-reply-threads.md) in isolation. Record the [receipt](../docs/exact-feedback/README.md#sent-to-the-exact-team) and verify all other pending diaries and the log remained unchanged.
- [x] Inspect the two focused-reply clips and both receipt screenshots. Reproduce the old direct jump, repeated sender names and disappearing read marker with fictional messages on the native iPhone host.
- [x] Replace the stripe with a [compact reference on the original author’s side](evidence/iphone-replies-20261217/inline.png). Skip repeated text for adjacent originals. Keep the author in groups. Show the loaded descendant count for separated replies.
- [x] Open the [focused exchange](evidence/iphone-replies-20261217/focused.png) from a quote, a count or Reply. Preserve unsent text on close. Tapping the original [centers it in the full chat](evidence/iphone-replies-20261217/jump.png). Verify [voice and multiline messages](evidence/iphone-replies-20261217/long-voice.png), the [small phone keyboard](evidence/iphone-replies-20261217/keyboard-se.png), and [retry for an unavailable original](evidence/iphone-replies-20261217/unavailable.png).
- [x] Separate the last read outgoing message from a new delivery. The initial 35-point gap was tightened in the [following pass](#send-and-receipt-motion-2026-12-17). Check [a second reply with Reduce Motion](evidence/iphone-replies-20261217/reduced-motion.png). Never infer a quiet delivery or silenced notifications.
- [x] Open a reference at the end of 28 additional replies. Verify the [original is visible](evidence/iphone-replies-20261217/long-start.png) on entry and the [new send is visible](evidence/iphone-replies-20261217/long-end.png) above the keyboard after scrolling. Align [same-side replies and their receipts](evidence/iphone-replies-20261217/same-side.png). Inspect the installed simulator recording at normal speed and in individual frames.
- [x] Check nested and pending replies, native id replacement, deleted and encrypted messages, duplicate and cyclic links, and receipt changes. All 106 Bun tests passed. Strict TypeScript passed with temporary host-package declarations. Six offline Swift tests passed, including three new jump cases. The iOS typecheck used the pinned SDK.
- [x] Compare all 162 staged contract, TypeScript and Swift sources with the project after removing the fictional conversation. Rebuild after restoring the original file dates and check the signed-out welcome screen in both the installed app and the test host.
- [x] Run iOS verification again after the [stale fixture](../docs/exact-feedback/issues/20261209-generated-release-inputs-invalidate-development-verify.md) was removed from the installed build. All 20 native tests passed. Light, dark and relaunch checks had no findings. All 22 screens fit at the largest text size. The suite covers the signed-out and sample routes. The optional Lean check requires Lake, which was unavailable.
- [ ] Confirm with two authorized live test devices, including an older original across a pagination boundary, and check interactive swipes on hardware. Simulator drives used the production screen with fictional data on an isolated build. No live account was used.

## iPhone message motion (2026-12-16)

- [x] Send only the [approved diary](../apps/multiplexer/.exact/diary/sent/2026-12-16-message-motion.md) to the Exact team. Record the [receipt](../docs/exact-feedback/README.md#sent-to-the-exact-team) and verify the other 22 diaries and seven command entries stayed local.
- [x] Inspect three supplied recordings frame by frame. The text narrows before the rise finishes. The old receipt fades as the new one grows below the sent bubble. The typing indicator overlaps the incoming message during the fade. Keep the recordings private.
- [x] Coordinate the composer, scrolling, waveform and receipt. Keep message identity through local echo and server acknowledgement. Delay the transient pending label for 1.3 seconds, expose failures immediately and retain the last confirmed outgoing receipt when an incoming message arrives.
- [x] Use one cancellable typing subscription in the visible room. Exclude self and service accounts. No new typing notices are sent. Keep the focused reply on its original side and preserve draft text on dismissal. Desktop and restored drafts retain the compact quote bar.
- [x] Replay the real thread with fictional data in an isolated build on the pinned Exact host `79621e7ce`. Inspect short, multiline and taller-than-field sends, quick and delayed delivery, a failed send, a voice note, arrivals with and without dots, both reply sides, a sent reply and cancellation. Check [the previous receipt](evidence/iphone-message-motion-20261216/send.png), [typing after a voice note](evidence/iphone-message-motion-20261216/typing.png), [reply focus](evidence/iphone-message-motion-20261216/reply.png) and [the posted quote](evidence/iphone-message-motion-20261216/quote.png) on iPhone 17. The fixture and user clips are outside the tracked build.
- [x] Reproduce a title intercepting the first conversation and a composer below the screen edge on iPhone SE. Verify the [first row](evidence/iphone-message-motion-20261216/inbox-se.png), [composer](evidence/iphone-message-motion-20261216/chat-se.png), keyboard, backdrop dismissal and Reduce Motion. Use the same inset origin for header and list. Keep the controls inside the screen on short phones.
- [x] Run 90 app tests, three offline send identity tests and an offline typing callback and cancellation check. Typecheck the iOS core and focused Swift tests, rebuild the SDK copy and compile the contract without the fixture. The changed TypeScript passed strict checking with temporary test declarations for the two Exact packages.
- [x] Verify the ordinary iPhone 17 build after removing synthetic data. All 20 native tests passed. Light, dark and relaunch checks had no findings. All 22 maximum-text screens fit. These tests cover the signed-out and sample routes. Exact's optional Lean check did not run because Lake was unavailable.
- [ ] Confirm the physical swipe, haptic and frame pacing on an iPhone. This Mac's installed CoreSimulator 1174.21 could run the app but Xcode required 1215.3 for XCTest touch injection. The menu and gesture share the tested reply action. Live voice upload, typing, incoming events and bridge receipts still need a designated test account. Test credentials were unavailable. No shared build was published.

## Simplicity and performance audit (2026-12-13)

- [x] Send only the [approved diary](../apps/multiplexer/.exact/diary/sent/2026-12-13-resource-review.md) to the Exact team. Verify that 22 other diaries and four command log entries remain unchanged and unsent.
- [x] Review the Exact app, native module, MatrixCore, CLI, website and SDK build paths. Record [prioritized findings and checks](../docs/reviews/2026-12-13-simplicity-and-performance.md) separately from implementation work.
- [x] Isolate retry after a first-sync timeout, buffered history, link preview requests, ordered media sends, phone matching and website animation updates with synthetic inputs. No account or device was used.
- [x] Run 83 app, 39 script and 21 demo tests. Nine checks require a simulator or distribution artifacts. The adjacent Exact checkout lacked the pinned notification receiver. Setting `EXACT2` to the verified build 17 integration resolved that test failure.

## Welcome and sample inbox (2026-12-13)

- [x] Start with the build 16 sign-in screen and the Mux 3 welcome and sample conversations. Use the pinned Exact 2 Apple host at `79621e7ce`. Keep the app's sign-in, help and signed-in inbox paths.
- [x] Give the sample its own routes, local drafts, read state, pins, mute choices and replies. Search names, networks and messages. Test opening a different chat, clearing search, changing a pin, updating a preview, leaving and reentering, and cancelling sign-in.
- [x] Reproduce the hidden reply with the software keyboard up, the cut-off composer on an iPhone SE and the search icon over large text. Check the fixes using simulator screenshots and fictional data. The sample source test fails if it touches either store or the native account.
- [x] Verify the [welcome screen](evidence/iphone-welcome-20261213/welcome.png), [inbox](evidence/iphone-welcome-20261213/inbox.png), [reply with the keyboard up](evidence/iphone-welcome-20261213/reply.png) and [dark chat](evidence/iphone-welcome-20261213/chat-dark.png). On an iPhone 17 Pro simulator, all 20 native tests passed. Light, dark, relaunch and 22 maximum-text screens passed after correcting the button contrast, title tap area, icon scaling and space for the large-text bars.
- [x] Run 83 app tests and 41 script tests before packaging. Seven additional checks require store or distribution artifacts. No account was connected.
- [x] Publish `590375b` to the [shared iPhone preview](https://appdrop.app/d/nb2nfrv68c). Verify build 17, revision 15 and recipient signing. The archive passed 13 checks. The remaining check requires an App Store distribution export.
- [x] Export the same archive for the original iPhone installation. Verify app and notification extension signatures, executable UUIDs, identifiers, shared groups, device coverage and onboarding routes. Update in place and confirm build 16 changed to 17. Mux 3 stayed on build 1. Neither app was opened.
- [x] On the iPhone SE simulator, confirm both welcome actions fit at [maximum text size](evidence/iphone-welcome-20261213/welcome-large.png) and a [new group reply](evidence/iphone-welcome-20261213/reply-large.png) is visible with the keyboard open. On both simulators the final reply at the default size cleared the text field by 36 points.

## iPhone media viewer (2026-12-12)

- [x] Release build 16 from `ad51d6a6` on the existing [shared AppDrop](https://appdrop.app/d/nb2nfrv68c). Read back build 16, revision 14 and recipient signing. Export that same archive locally with the direct installation's profiles, verify app and extension identifiers, UUIDs, signature and app group, then update in place. iOS reported build 15 before and 16 after. Neither signed-in app was launched.
- [x] Verify the production sources on the pinned Apple host. All 16 native tests passed. Light, dark and largest type checks passed across 18 screens. The local and published archives each passed 13 checks, including the notification extension. Both native viewer classes were in each archive's symbols. The App Store distribution export check is inapplicable to this preview. Pinch and pan were tested on the simulator with synthetic media, not on signed-in messages.

- [x] Reproduce on an isolated iPhone simulator with synthetic message data. From the chat, the plain image kept the same visible crop under a two-finger pinch, a pan and a double tap.
- [x] Let a native scroll view zoom and pan message and profile photos. Fit imagery on black with light status text, retain the caption, toggle controls with a tap, and share the downloaded file. Keep the existing thread, profile, media grid, downloads and system video playback.
- [x] Exercise a delayed original, a failed photo and video followed by successful retries, a profile photo, the system share sheet, dark appearance and the largest text size. The first iteration left white safe-area strips. Setting the background on the route fixed them. Compare the crop before and after a Home swipe, check that a pan still moves it and return to the same scroll position. The automated UIKit test also checks portrait and landscape sizing and accessible adjustment.
- [x] Run the matching checkout's 80 app tests and 41 script tests including the simulator zoom check. Seven checks required separate distribution artifacts. The root workspace has installed packages from a different Exact revision. Checked the app source in a separate matching checkout, excluding diary files.
- [x] Send only the approved [media viewer diary](../docs/exact-feedback/README.md#sent-to-the-exact-team).

## Scroll return on the original installation (2026-12-12)

- [x] Correct the build attribution. The original bundle was still build 13. The other Mux installation reported build 15. The shared drop was revision 13, build 15. The prior traces from the original bundle cannot establish that builds 14 or 15 failed. iOS could not retrieve the other installation’s log.
- [x] Exercise a synthetic inbox through the actual simulator Home icon. Eleven measured returns moved on the first drag. An additional attempt missed the lifecycle timing check and was excluded. The simulator did not reproduce a permanent freeze. The plain UIKit control was inconclusive. An isolated copy with generated data and no messaging SDK, shared storage or session worked on the phone, including manual returns to the inbox and conversation. Removed only the three temporary test apps with approval.
- [x] Export the published archive locally for the original device identifier. Verify the signature, executable UUIDs, build numbers, app group and extension identity. Update the original installation in place with approval and check the installed build changed from 13 to 15. Neither signed-in installation was opened by automation.
- [x] R03 confirmed by the user. The new launch in the approved log had four background and return cycles on two lists. Every first drag moved within 1.3 seconds of return. All six recorded post-return drags moved. No single recognizer was proved responsible. The affected copy received both changes together.
- [x] Check installation identity before reading the log. The collector refuses an absent or ambiguous match. 40 script tests passed, 7 distribution checks skipped without their archive or export inputs. Sent only the approved [diagnostic diary](../docs/exact-feedback/README.md#sent-to-the-exact-team).

## Home swipe and build 15 (2026-12-12)

- [x] Inspect only the approved numeric scroll log. A trace first attributed to build 14, later identified as build 13, showed an upward swipe from 16 points above the bottom reaching a swipe row. iOS took the touch for Home. The enabled pan stayed failed through background, return and the next resignation. The observer missed the following attempted drags. No glass pan was active in that sequence.
- [x] Exercise Home on a dedicated iPhone simulator with synthetic rooms. Standard coordinate swipes from the bottom only moved the list. A simulator edge contact reached the actual Home Screen and generated the same initial cancellation in the inbox and chat. The simulator reset the pan on its own, so it did not reproduce the persistent phone failure.
- [x] Route touches that start within the last 22 points of the iPhone bottom safe area to the window before content hit testing. Leave ordinary taps, accessibility queries and devices without a bottom inset alone. Two isolated UIKit tests passed. Replay all four patches against the upstream revision and match the new source tree.
- [x] With the change, the same process resumed through 20 Home swipes. The first drag moved the inbox 7 times, conversation 6 times including the keyboard case, Settings 4 times and sheet 3 times. Taps near the lower edges of Search and the composer worked. Tapping next to Send kept focus.
- [x] Check the regular app on the pinned host. All 16 native tests passed, with clean light, dark and largest text checks on 18 screens. The release checkout passed 80 app and 37 script tests. The local build 15 archive passed 13 checks. The separate signed App Store export check does not apply to an AppDrop preview.
- [x] Repeat 10 Home transitions on the final code. All 10 first drags moved rows and the same process resumed. A coordinate tap while the inbox was decelerating stopped it. Waited for settling and selected the visible row by accessibility reference for the chat test. The original fixture had seven cancelled drags in 24 returns. No cancelled drag reached the content observer in 30 returns with the change.
- [x] Publish build 15 from `b487af06` and confirm revision 13 on the same [shared AppDrop](https://appdrop.app/d/nb2nfrv68c) with recipient signing. The published archive passed the 13 checks again and its debug symbols include the Home indicator code. Restored the verified development build and shut down the dedicated simulator.
- [x] Send only the approved Home swipe diary and record the [receipt](../docs/exact-feedback/README.md#sent-to-the-exact-team).
- [x] R03 subsequently verified on the original installation above.

## iPhone build 14 (2026-12-12)

- [x] Publish main at `d9fdd44` with the validated Apple host tree. All 162 tracked app inputs outside the feedback directory matched the simulator verification checkout. The release checkout passed 80 app tests and 36 script tests.
- [x] Run the archive suite on build 14. All 13 applicable tests passed. The separate distribution export check does not apply to the recipient-signed preview.
- [x] Confirm the original [shared AppDrop](https://appdrop.app/d/nb2nfrv68c) updated from build 13, revision 11 to build 14, revision 12 with recipient signing. The phone was untouched. R03 still needs physical confirmation.
- [x] Send only the approved build 14 packaging diary and verify the [receipt](../docs/exact-feedback/README.md#sent-to-the-exact-team).

## Scroll return and Exact 3 (2026-12-12)

- [x] Send only the approved diary and record the [receipt](../docs/exact-feedback/README.md#sent-to-the-exact-team). All other pending feedback stayed local.
- [x] Read only the approved scroll log on the paired iPhone. A stationary drag at an interior offset had scrolling enabled and no correction, animation or pin. The eight detailed samples were already exhausted. This does not identify the recognizer or establish that every reported freeze shares a cause.
- [x] Compare the same 180 synthetic rooms, 40 messages and 12 networks on iOS 27.2. Interrupt Search, list scrolling, sideways swipes and holds with Settings at three timings. All 12 baseline returns and all 12 modified returns could scroll. The changed Search control avoided the active window flex pan seen on interruption. Filter's native menu still owns gestures while open. It dismissed, filtered and allowed the next scroll. Checked search, close, selected filter and chat navigation visually.
- [x] Interrupt five sheet drags, then repeat twice with the modal observer. The network rows moved on the next swipe. Also drove chat, back, inbox and sheet through six further switches in one process. The observer now records sheet drags separately. A temporary window recognizer deliberately blocked a ninth swipe after eight successful drags. The first row stayed at 7, the log named the recognizer and found none active after dispatch. The next unblocked swipe reached 13. No injected recognizer or synthetic account is in the app.
- [x] Replay the three pinned patches from the upstream revision and verify the tree. The unmodified-data app passed 80 Bun tests and 16 native tests. Light, dark and largest text checks passed on 18 screens. The script suite passed 37 tests with seven distribution checks skipped. Fixed the missing portrait route template. Matched the installed simulator executable and module binary to the production-source development build, inspected launch and shut down the simulator.
- [x] Build the Exact 3 tools, migrate 56 files in isolation, and run both iOS checks. Four interrupted drags worked on a reduced comparison screen after UI substitutions. See [Exact 3](../docs/exact3.md) for the 14 remaining import errors, native bridge differences and repeatable command.
- [x] R03 was later verified on build 15 as recorded above. The simulator never reproduced the spontaneous persistent freeze. No signed-in phone interaction or distribution was authorized for this task. The test credentials were unavailable in this Mac's Keychain, so this run did not exercise live account traffic.
- [ ] Keep the complete Exact 3 cutover gated on the full native integration and feature tests. The reduced screen cannot validate chat delivery or replace the Mac host.

## WhatsApp sent checkmark (2026-12-12)

- [x] Measure the bare check on an iPhone simulator at 3x. Its bounds went from 33 to 27 pixels square in the [inbox](evidence/whatsapp-sent-size-20261212/inbox.png) and from 29 to 23 in the [thread](evidence/whatsapp-sent-size-20261212/thread.png). The adjacent text and the other receipt samples matched the previous screenshots.
- [x] Run 16 native tests, 80 app tests and four publisher tests on the release source. The resulting archive passed 13 checks. The separate App Store export check was skipped.
- [x] Update the existing AppDrop to build 13, revision 11. Export the same archive with device signing, update the original app in place, and read back build 13 from the connected phone.
- [x] Send the approved symbol-size diary and record its receipt in the [feedback log](../docs/exact-feedback/README.md#sent-to-the-exact-team).

## iPhone build 12 (2026-12-12)

- [x] Push main at `8e4db52` and match application sources against the simulator run with 16 native passes. All 80 app tests and four publisher tests passed in the release checkout.
- [x] Pass 13 archive checks on both the preview and published archives. The distribution profile export check does not apply to AppDrop.
- [x] Confirm build 12, revision 10 and recipient signing on the existing shared link. Device installation was outside this release check.
- [x] Send only the approved release diary and record its receipt.

## Composer focus (2026-12-12)

- [x] Record a synthetic iPhone chat with the keyboard open. Taps just left of and above Send moved the composer down about 84 points before it returned. Checking only the final focus would miss the bug.
- [x] Repeat on all four sides, 20 to 21 points from the 32-point button's center. The button stayed within 0.3 points over 231 frames. Continue typing in the same draft, tap the transcript to dismiss and tap the field padding to reopen. No live account or delivery test.
- [x] Send only the approved composer focus diary and verify the remaining logs and diaries were untouched.

## Mobile UX review (2026-12-12)

- [x] Send only the approved profile picture diary and verify the remaining diaries and command logs stayed local.

- [x] Pass 80 app tests, 16 native iOS tests and the feedback format check. Verify light and dark appearance and check 18 screens at the largest text size.

- [x] Reproduce a profile picture tap doing nothing. Verify single-tap opening from a direct chat and a group member in the iPhone simulator, dismissal to the same profile, noninteractive initials, dark and light contrast and large text. The synthetic fixture uses a local image. A live Matrix image download and physical iPhone remain unverified.
- [x] Make the phone number and username rows copy their displayed value. Check the simulator clipboard against a synthetic phone number and observe the temporary checkmark.
- [x] Reproduce a failed media request stuck on Loading. Retry the same request and confirm a successful empty answer displays the empty message.
- [ ] Search, both global and in-chat. The results views receive pending and matching-query flags but no failure state. Reproduce a failed search and let the reader retry without retyping or losing the selected filter.
- [ ] Settings. Offer a copy action for the Matrix ID using the original value. The displayed ID includes invisible breaks after punctuation.
- [ ] Media. Evaluate pinch and double-tap zoom in one shared viewer for chat photos and profile pictures. Preserve the visible point when a sharper image arrives.

## iPhone build 11 (2026-12-11)

- [x] Send only the approved conversation position diary and [record the receipt](../docs/exact-feedback/README.md#sent-to-the-exact-team).

- [x] Reproduce the delayed scroll with synthetic messages in the iPhone simulator. Three seconds after cached message 39 appeared, the live unread marker centered message 21.
- [x] Keep message 39 pinned on refresh. Verify a manual scroll against a no-divider control, a short unread range, and a dark-mode cold open at 21 followed by a cached reopen at 39. No real account was used.
- [x] Pass 78 app tests, 36 script checks and 16 native tests. Light and dark mode checks found no issues and 18 screens fit at the largest text size.
- [x] Push `61c8e7e` and publish [build 11](https://appdrop.app/d/nb2nfrv68c). Verify revision 9 and recipient signing. Both archives passed 13 packaging tests. The distribution export test does not apply to AppDrop. Installation on the phone remains unconfirmed.

## iPhone build 10 (2026-12-11)

- [x] Reproduce the preview gateway test failure. Supply the required Observe fixture and matching app metadata so only the wrong or missing gateway triggers the refusal.
- [x] Test committed sources with the pinned Exact tree. All 78 app tests and 36 script checks passed including the simulator communication intent fixture. A repeat verification after stale generated outputs passed 16 native tests, light and dark checks and 18 largest-text screens.
- [x] Verify the compiled snapshot method and the two names it constructs. Confirm the preview and published archives contain identical native modules. Both passed 13 packaging tests. The separate distribution-profile test does not apply to this AppDrop release.
- [x] Update the existing drop from build 9 revision 7 to build 10 revision 8. Read back recipient signing and send the existing link to Safari on the paired phone. A public revision alone does not confirm device installation.

## Returning to a chat (2026-12-11)

- [x] Send only the approved warm-launch diary. The [feedback log](../docs/exact-feedback/README.md#sent-to-the-exact-team) records the receipt.

- [x] Reproduce sign-in followed by a spinning inbox on an isolated iPhone 17 simulator. With 180 synthetic rooms and a three-second pause before live answers, a cold chat showed progress and a previously saved chat could already reopen without waiting.
- [x] Distinguish unresolved, signed-out and signed-in sessions. Restore a matching inbox and individual recent timelines from protected, backup-excluded files. Keep live refreshes, notification reconciliation and read receipts separate from the saved presentation. The initial visit after upgrading needs live data to populate the new format.
- [x] Inspect relaunch frames and light/dark inbox and conversation screenshots. In dark mode, backdate the two files by six hours and show both before the delayed answers. The fixture substitutes session discovery, the session directory and live Matrix replies. The draft request has no connected account and reports an error in this fixture.
- [x] Pass 78 Bun app tests, the native storage test and ten focused MatrixCore simulator tests. Xcode stalled fetching the SDK binary, so the focused suite used an isolated copy with the matching local 26.10.27 archive verified by SHA-256.
- [x] Verify the ordinary app against pinned Exact 3b1ec00f3 after rebuilding the stale receipt. All 16 iOS tests passed. No findings in light or dark mode or at largest text on 18 screens. Shut down the dedicated simulator.
- [ ] Confirm on a signed-in phone with a large bridged inbox and normal network changes. No test credentials were available here. The recording measures a development simulator with synthetic data, not physical cold launch or live sync time.

## Expo Observe (2026-12-09)

- [x] Enable the launch module for the existing Mux project and mark the inbox and conversation loading indicators for time to interactive. Emit fixed event names for user actions across authentication, inbox, messaging, media, search, organization, notifications, settings and recovery.
- [x] Port upstream `observeFeedback` to the pinned integration, provide a voluntary binary Settings rating, and include the Apple privacy manifest. Both rating values were observed in the iOS queue with the intended 0 to 1 scale.
- [x] Test private URL parameters, dynamic trace values, unknown paths and error stacks against the actual Apple and web exporters. All eight exporter tests and five compiler tests passed. A fresh framework setup reproduced the pinned tree.
- [x] Run 75 Bun app tests, two telemetry policy tests, five preview/setup checks and 16 native tests each on iOS and Mac. A development simulator recorded one fatal SIGTRAP after relaunch. Runtime tests used synthetic data and the signed-out UI.
- [x] Confirm EAS received startup timings and `auth.help.opened` after tapping Getting Started in a production-mode simulator. The pinned simulator packager uses build 1, so the simulator copy used the archive’s build 9 metadata. The separately packaged device IPA contains the release Observe service, project configuration, privacy manifest and signed notification extension.
- [x] Run the final iOS verifier against the rebuilt development host. All 16 tests passed, 18 screens fit at the largest text size, and light, dark and relaunch checks passed. Inspected the Settings rating controls in both appearances.
- [x] Published 0.1.0 build 9 from the Mac mini with Observe and the interactive back-swipe change. The existing [Mux AppDrop](https://appdrop.app/d/nb2nfrv68c) returned build 9, revision 7, 63,480,413 bytes and recipient signing. A physical iPhone install remains unverified.

## Interactive conversation back swipe (2026-12-09)

- [x] Reproduce on the shipped Exact integration with an iPhone 18 Pro simulator
  running iOS 27.2, 180 synthetic inbox rows and 40 messages per chat. Drag from
  (3, 440) by 275 points over 640 ms with the keyboard closed. The outgoing
  conversation stood still through 116 points of travel on each of three runs.
  Main-thread sampling caught UIKit attaching the destination's offscreen views
  and Exact updating accessibility as the transition started.
- [x] Window the inbox's keyed rows. The first item reserves the phone header's
  measured height and contains any pins. A keyed scroll can return to it after
  it unmounts. The header stays above the rows at normal and accessibility text sizes.
- [x] Repeat the same three gestures and compare a UIKit table/navigation control.
  On a display-link callback, sample the touch's last received location and the
  outgoing controller's presentation-layer origin in window coordinates. The
  first sample with more than 1 point of route movement is the onset. The median
  longest interval between callbacks fell from 152 to 54 ms. These are simulator
  samples with a shared probe, not physical touch-to-photon timings.
  [Individual runs](evidence/interactive-back-20261209.csv)
- [x] Complete an edge and a content swipe, cancel a short swipe, open a room at a
  scrolled position and return to the same rows, jump to the inbox top, reveal
  Archive and Mute, open a pinned chat, select a room and exit selection. Inspect
  the normal light and largest-text dark layouts.
- [x] The 75 Bun app tests passed. The iOS native suite passed all 14 cases. The
  first full report also flagged six fixed-size icons in the desktop inbox toolbar.
  They now use a scalable platform text style capped at 24 points for the 34-point controls.
  The final iOS verification was clean across light, dark and 16 largest-text screens.
- [x] Build the matching Mac SDK. The Mac build exposed two references to
  `CNAuthorizationStatus.limited`, which is unavailable on macOS. The permission
  predicate now checks that case only on iOS 18 or later. All 14 Mac tests passed.
- [ ] Confirm the feel on a physical iPhone.

## Paste a photo or file into the composer (2026-12-08)

Rami: "I cannot paste images. I can do that on Beeper." Branch `fix/composer-paste`, not merged.

- [x] Cause: neither composer `textarea` had a `paste` listener. Exact offers Paste for an image
  or file only at a field whose node or ancestor hears `paste` (its `FieldClipboardIOSTests`
  asserts Paste is refused for an "unheard image").
- [x] `composerPaste` on both composer fields (iPhone and Mac): a paste with files copies them
  into the app's folder and adds them to the tray through the path a Mac file drop uses
  (`importFiles`, shared with `desktopDrop`). A paste of text alone stays the field's own. A
  paste during an edit or a recording adds nothing.
- [x] `contract build` clean; `bun test` 75 passed.
- [ ] Not reproduced or verified in a signed-in chat. The Mac mini's Keychain has no test
  account, and the server refused the value entered for `@test1` (403 `M_FORBIDDEN`). With a
  valid password: on the unfixed plan `type composer paste --image <png>` must leave the tray
  empty, and on the fixed plan it must add `image.png`, which Send posts as a photo. Check a
  text paste still inserts text, and check the Mac build.
- [ ] Physical iPhone: copy a photo in Photos and a picture in Safari, hold the field, tap Paste.
- [ ] The Mac mini's main checkout does not compile: its Exact clone is upstream `main`
  (2026-12-04, wants `app.forma`), with no `local/mux-integration` branch. This lane used a copy
  of the `mux-overscroll` worktree's Exact (2026-11-09 with the integration patches).

## Outgoing receipt circles (2026-12-07)

- [x] Reproduce the double ticks, then verify the bare, dotted and filled checks on a locally
  staged iPhone inbox in [light](evidence/receipt-circles-20261207/inbox-light.png) and
  [dark](evidence/receipt-circles-20261207/inbox-dark.png) appearances. Check the conversation
  status line and accessible receipt text for WhatsApp and Signal.
- [x] Allow the archive packaging test enough time to package a real IPA during a native build.
- [x] 14 native iPhone tests passed. The Bun run passed 113 checks with two fixture-dependent
  skips; the separate build 8 archive run passed 13 checks with one distribution-export skip.
- [x] Installed the original bundle on the maintainer's iPhone and read back build 8, previously 7.
  The authenticated publishing Mac verified the IPA SHA-256 and updated the existing main drop.
  Public readback confirmed version 0.1.0, build 8, revision 6, recipient signing.
  Source IPA SHA-256: `65c5edc3e23a073f5666eca18491170dff8e053bddd1a24c6d03140e6588fce2`.

## Shared iPhone updates (2026-12-07)

- [x] Read both installed identifiers on the iPhone and verify the original updated from 1 to 7.
- [x] Pin shared publication to the existing main link and check its signing mode before upload.
- [x] Keep recipient signing, verify the live preflight and keep one URL for all testers.
- [ ] At the next app release, verify the build changes in place on a tester's existing
  recipient-signed copy, including access to their existing chats.

## KLIPY release configuration (2026-12-07)

- [x] Reproduce the empty-key error in the native picker and confirm the December 5 distribution
  receipt used the empty default. Recover the project's test key and restore the build checkout.
- [x] Refuse an Apple release with an empty compiled key. Run the same archive command with a
  working key and verify the key in the packaged IPA without printing it.
- [x] Verify trending and `cats` against live KLIPY, inspect the visible grid, select Dancing Cats
  and see it in the composer. The Matrix room was a local fixture. No message was sent.
- [x] Publish build 7 to the existing main preview. AppDrop confirmed revision 5 and no upload
  warnings. The source IPA SHA-256 was `3905e1218597cdcc7bf0f983c430129102a48b140e6661bf3fb36dcf672e37a1`.

## Quoted reply from the unread inbox (2026-12-07)

- [x] Give both agents the same original build and matching synthetic timelines on separate Expo iPhone 17 sessions.
- [x] Reproduce the missing send status, then verify pending, acknowledgment, and the exact quoted event on the UX-only build. The flow used five actions with zero backtracks or re-entry.
- [x] Replace fixed timeline settle polling and compare repeat timings in Swift and on the independent performance-only build. Five measured warm runs and five fresh rooms per build. The remote Time Profiler did not flush, so the Swift probe isolates the timing mechanism. The recorded whole-flow timings include tool and typing time.
- [x] Replay the combined build, verify receiver relation and visible receipt, and run the contract gate, 75 Bun tests, and 14 native iOS tests with 16 largest-text screens.
- [x] Stop the Expo sessions and local Matrix fixtures. Link [recordings, method and raw data](evidence/quoted-reply-20261207/README.md).

## Overscroll lights (2026-12-05, branch `feat/overscroll-lights`)

- [x] A pull past the top or bottom of the chat list opens a drifting mesh of soft clouds in the
  logo's colors behind the rows (Flint's approved effect, same math). Native view
  `overscroll-lights` (`OverscrollLights.swift`) follows the list's own scroll; drift only while
  pulled, still under Reduce Motion. Simulator evidence with sample chats, light and dark, both edges.
- [ ] Rami: try it on the phone with a real inbox (the Simulator showed sample chats only: no
  test-account password on this Mac).
- [ ] Rows spreading apart and a glowing accent control: blocked on Exact (finding 183); the inbox
  has no accent-filled button, its bar buttons are Liquid Glass.

## Stack review (2026-11-18)

- [x] Exercise delivery-store concurrency, account-scoped push cleanup, notification routing
  with server ports, and 411-room inbox projection with out-of-order responses.
- [x] Avoid rebuilding an open timeline for a single preview and repeating an inbox
  refresh for every read receipt in one poll.
- [ ] Measure first usable inbox on the physical phone after these review changes.
- [ ] Verify background WhatsApp delivery and notification grouping on the physical phone.

## Daily-use fixes stack (2026-11-18)

- [x] Reply bar and quote keep a long link inside a card; a tap on a quote goes to the quoted
  message. Drives: reply bar, quote light/dark, largest text, jump to the room's first message.
  Live test `testAReplyQuotesItsMessageAndReactionsCount` passes with the quote's event id.
- [x] Message menu opens and closes with motion (filmed frames, incoming and own, Reduce Motion).
- [x] A send from three screens up scrolls to the end, then flies; a send at the end and a
  Reduce Motion send from higher up also pass (filmed).
- [x] Ticks for sent, delivered and seen in the chat and the inbox; `DeliveriesTests` 8 of 8,
  `send-test-message.sh --delivered-last` for drives; a bridge's bot never counts as a reader.
- [x] Old messages a bridge fills in show as one quiet notification per chat; unit tests for the
  rule, the service fixture and the live push test (message time) pass; the push-capable build
  with the extension compiles and installs on the Simulator.
- [x] A tap or a drag on a voice message's waveform moves through it (a playhead, the bars and
  the time follow the finger; the sound moves on the lift). Real-touch drives: tap, drag, drag
  past the start, vertical scroll from the waveform, reply swipe beside it, long press.
  Not driven: the recorded draft's waveform (a drive cannot record), VoiceOver.
- [ ] Rami: connect the iPhone, then install the stack's build and check on the phone: a tap on
  a notification opens its chat (app open, in the background, closed), opening a chat removes
  its notifications, and a new bridged chat's old messages arrive quiet.
- [x] `matrix.message_status_events` is on for the WhatsApp bridge (Rami's ok 2026-11-18;
  `server/notes/install.md`). Still to see: two ticks on a real WhatsApp message on the phone.
- [ ] The Instagram bridge's pinned image is gone from the registry, so the full playbook
  install fails at its pull. Pin a tag that exists, then run the full install and the self-check.
- [ ] Later, if wanted: read delivery reports for chats that are not open (the SDK gives them only
  through a per-room subscription), and animate the held bubble's own move in the menu (needs
  an Exact change).
- [ ] Not from the framework: the Mac's disk had 3 to 9 GiB free during this work. Deleted stale
  build caches only. `/private/tmp/talks` (20 GiB of video work) and 19 Simulator devices
  (61 GiB) were left for Rami to decide.
- [ ] A normal push through real APNs was not run again after the extension change (the news
  path is unchanged code); run it with the phone check above.


## Links open in any installed app (2026-11-14, branch `fix/open-links-in-installed-apps`)

- [x] Rami: not only Instagram; Google Maps, Google Photos, anything with an app. The site list
  is gone: iOS opens a link only if an installed app claims it (`universalLinksOnly`,
  `modules/apple/AppLinks.swift`); otherwise the in-app browser opens, as before.
- [x] Mail and phone links go to the system (the in-app browser cannot show them).
- [x] Drive: under the agent no app takes a link, and the in-app browser opens after the answer.
  14 authored iOS tests, 61 bun tests pass.
- [ ] Physical iPhone: Instagram, Google Maps and Google Photos links open their apps.

## Network links and member profiles in the network's app (2026-11-14, branch `fix/open-in-network-apps`)

- [x] Reproduce: an Instagram reel link in a test chat opened the in-app browser (drive journal).
- [x] Links to network sites (Instagram, Facebook, WhatsApp, LinkedIn, X, TikTok, YouTube, ...)
  go to iOS `openURL`, which gives a universal link to the installed app (else Safari). Other
  links still open in the in-app browser. Drive journals prove both.
- [x] Member page: "Open in <network>" beside Message. URL from the bridge's
  `com.beeper.bridge.identifiers` profile field (MatrixCore `networkIdentifiers`), else from the
  Matrix id: WhatsApp phone ghosts -> wa.me, LinkedIn member ids -> linkedin.com/in. Light/dark
  screenshots inspected; labels now line up across symbols. 10 new bun tests, 1 live MatrixCore test.
- [x] Live Instagram reels already arrive as `m.video` (36 in November) and play full screen in
  the app; checked with a reel-shaped test video.
- [x] Server: `matrix.ghost_extra_profile_info: true` on all three bridges (Rami's ok, "all
  platforms", 2026-11-14; `config.yml`, playbook `ok=272 changed=3 failed=0`, bridges restarted
  08:06 UTC). A person gets the field at the bridge's next update of their info. 20 min later:
  LinkedIn 21 profiles; WhatsApp and Instagram 0.
- [x] Instagram usernames (Rami: "make a patch and make a PR", 2026-11-14). The running
  Instagram connector already sends `instagram:<username>`, but bridgev2 stores identifiers only
  while `ghost_extra_profile_info` is on, so 992 of 997 ghosts had none. Patch on
  `rami-maalouf/meta` (`ig-identifiers-deploy`, 4a7ebd9 + 1 commit): after the first login
  connects, ghosts with a stored username and no identifiers get them. Built on the server
  (`localhost/mautrix/meta:ig-1a9cb2f2...-arm64`, playbook `ok=274 failed=0`). After: 979 of 979
  stored usernames published (965 valid; 14 contain a space, which the app ignores).
- [x] WhatsApp and LinkedIn `bridge.phone_numbers_in_profile: true` (Rami's ok, 2026-11-14;
  playbook `ok=272 failed=0`). `tel:` identifiers now publish at each person's next update.
- [x] Read-only drive on the real account (no receipts, no new chat): an Instagram group's member
  page shows "Open in Instagram" (`https://www.instagram.com/<username>/`; the Simulator has no
  Instagram app, so the in-app browser opens it). Message on a member with a chat lands in that
  chat (the `m.direct` room); on one without, "You have no chat with this person yet." Signed out.
- [ ] Physical iPhone: "Open in Instagram" opens the Instagram app; Message creates a new chat.
- [x] Upstream declined mautrix/meta#593 (closed 2026-11-14): "extra profile stuff will already
  sync when the ghost info is updated". The backlog was one-time, so the server is back on the
  published image (4a7ebd9, playbook `ok=272 failed=0`); all 979 identifiers stayed.
- [x] Member page: Message (in Mux), Profile and "<network> Chat" in the network's app
  (Instagram `ig.me/m/<name>`, WhatsApp `wa.me/<number>`), and Username and Phone rows. The 1:1
  info page has the same rows, without Message. `memberLinks` in network-profiles.ts, 9 tests.
  Read-only drive on the real account: an Instagram member shows all three buttons and
  `@username`; Message lands in the DM in about 0.3 s (3 of 3); the DM's info page shows Username,
  Instagram Profile and Instagram Chat. Light, dark and the largest text size inspected.
- [ ] WhatsApp numbers: every WhatsApp member in Rami's chats has a private `lid-` id, and no
  `tel:` identifier has arrived yet. `!wa sync contacts` in the WhatsApp bot chat fills them
  (`resyncContacts`, `tel:` from the LID's phone); needs Rami's ok (a command from his account).

## Message a member on their own network (2026-11-14, branch `feat/member-actions`)

- [x] A member's page offers "Message" for anyone but you, also in bridged chats. MatrixCore
  `directChat(with:create:)`: the joined chat `m.direct` names for them, else (a bridge's
  person) the bridge login whose `resolve_identifier` answers that same `mxid` makes it with
  `create_dm`; two such logins refuse ("start it from New Chat"). A drive as a non-test user
  only finds a chat (`create: false`). A failure shows under the buttons.
- [x] Drive as `@test1`: CLI coverage A, info, `@test2`'s row, Message: lands in "Multiplexer
  inbox test DM". 22 offline + 3 live MatrixCore tests, 61 bun tests, 14 authored iOS tests pass.
## Send field width (2026-11-13)

Rami: the bubble must leave from the field as the template's does, and the field should then
shrink smoothly as the voice button returns. The field had narrowed in the frame the flight began,
so the bubble stuck out under the voice button.
- [x] Hold Send and the full field until the bubble is clear (`flightHoldsField`, phase 4), and
  hide the new row's receipt until the landing (`flightHidesReceipt`; its space stays reserved).
- [x] Exact: a layout transition never resized a glass material, so the field's width jumped
  (167 points in one frame, both ways, since 11-06). Fixed on `local/mux-integration`
  `5cf7585a2f` (`Surface.swift` sizes the material with the shown box); a new
  `BoxLayerIOSTests` case fails without it. Seven navigation-keyboard and ink tests fail the
  same way with and without it on this Simulator (97 pass in both).
- [x] Send fades in 90 ms and the field shrinks 70 ms later, only when it empties, so its glass
  never passes over a Send still showing. Typing still widens it at once.
- [x] Exact fix offered upstream with Rami's yes: [expo/exact#544](https://github.com/expo/exact/pull/544)
  (open). macOS left as it was.
- [x] The voice button's glass buds off the field's end as the field shrinks (scale and move, no
  fade: a faded glass leaves the glass group), and on typing it shrinks where Send grows in while
  the field widens over it. The field draws above it (`z-index`), so its mark stays under Send.
Recordings: `research/send-animation/field-shrink-before-and-after*.mp4`,
`voice-glass-merge-and-bud*.mp4`, `mux-field-glass-resize.mov`, `mux-field-glass-widen.mov`.
The send-to-rise wait (about 200 ms) is the same with and without these changes and close to
the template's 173 ms.
- [ ] More glass motion in the composer, if Rami wants it: the + button and X, and the voice
  button and Stop, swap with no motion when a recording starts and ends.

## Send comparison video correction (2026-11-13)

Rami saw a one-frame snap at the end of the landing in `template-and-mux-velocity.mp4`. The
snap was in that video, not in the app. Simulator recordings carry decode timestamps that go
backwards (frame 78 of the short send: 1.672 s back to 1.190 s); ffmpeg dropped about 330 ms
of landing as "past" frames and held the settled frame, a 46-pixel jump. Both halves were also
played at frame index, not time. The raw frames, placed at their presentation times, land
smoothly: largest step 14 px for Mux against 18 px for the template, settled at about 970 ms.
- [x] Measure the snap in the delivered video and in the raw recording, frame by frame.
- [x] Rebuild `research/send-animation/template-and-mux-realtime.mp4` (and a quarter-speed copy)
  with `scripts/retime-recording.py`; never retime a Simulator recording with `fps`/`-r` alone.
- [ ] Rami: confirm whether the snap was also visible on the phone. No app change was made.

## Send velocity correction (2026-11-13)

Rami reports a slow initial rise followed by abrupt acceleration. The prior visual acceptance
checked landing and list movement, but did not establish the template velocity profile.
- [x] Trace native frame targets and compare against the template.
- [x] Correct the cause and compare fresh short/multiline recordings.
- [x] Verify, review and update PR #26.

The old rise target moved from -59.25 to -83.667 points. The corrected short and multiline
probes start at -82.9 and finish at -83.7. The row suffix is stable at 29.65 points. Disabling
only the new receipt's spring still let the previous receipt restart end-follow; all receipt
heights now settle immediately during flight, then resume their usual transitions afterward.
This deliberately trades the roughly one-second receipt-height animation for one coordinated
list movement. Template timings and springs are unchanged.

Final standalone short and multiline recordings were inspected after removing all probes.
49 TS tests and native verify pass (14 tests, light/dark and 16 largest-text screens clean).
Code review `20261113-162215-ff59b14f` found documentation updates and the intentional receipt
tradeoff, with no runtime fix requested. Simplification made no changes. The regression
instrument is a native frame trace plus actual recordings, not the signed-out authored suite.
Physical-device pacing and Mac remain unverified. See `tasks/evidence/2026-11-13-send-velocity.json`.
A saved-draft navigation check additionally exposed stale composer focus reopening the
keyboard during Send. Clearing focus in `follow`, `back`, `pickEmoji` and `markUnreadOpen` keeps it closed; the final native drive
and recorded flight confirm the correction. Claude follow-up review found the resets sound and prior documentation findings resolved. Photo-viewer keyboard restoration and alternate direct-navigation paths were not independently exercised. Both test sessions are signed out, the auth-drive lock released, the owned simulator shut down and generated paths restored. Final native verify took 155.5 s. New diary stays local pending approval.


## Coordinated send animation revision (2026-11-13)

Rami rejected the prior motion and chose to preserve Mux's composer/keyboard layout.
The earlier recording proved intermediate list positions, not template fidelity.

- [x] Compare the template's same-update optimistic row, flight and receipt spacing with Mux.
- [x] Add a failing presentation-identity proof, then pass it and the existing live send tests.
- [x] Insert pending text rows synchronously, reconcile exact native identities, and preserve keyed scrolling.
- [x] Inspect the installed native flight and compare recordings against the reference.
- [x] Finish regression drives, native verification and review.
- [x] Commit and push the revision to PR #26.


Latest standalone recordings show immediate conversation movement during flight and aligned
single-line/multiline handoffs after calibrating the displayed origin and following the
composer height change. This preserves Mux layout; it does not claim literal template layout
or physical iPhone frame pacing. Evidence: `tasks/evidence/2026-11-13-send-coordination.json`.
Three live MatrixCore tests, 49 TS tests, contract build and native verify pass: 14 native tests,
light/dark and 16 largest-text screens clean. Signed-in drives cover replies, rapid sends,
newer drafts, reduced motion, off-bottom sends and navigation. Both test sessions signed out,
auth-drive lock released, owned simulator shut down. Review receipt
`20261113-send-coordination-602329cd`: complete, no actionable findings. Simplification kept
identity maps and atomic-action ID construction; shared grouping logic was extracted.
Coordination diary sent with separate approval: `1fd77ab5-6f7b-4405-a4cb-7c2e74ce999d`; one diary, zero logs or attachments. The comparison diary remains local. The framework checkout
no longer provides the documented issue generator/checker; findings were updated manually.


## Send-list motion follow-up (2026-11-13)

- [x] Reproduce the list jump from the prior standalone recording and identify automatic end-follow as the cause.
- [x] Enable smooth following with a reduced-motion fallback; verify intermediate positions in a fresh installed app recording.
- [x] Pass 14 native iOS tests and inspect keyed-reveal independence for unread/search placement.
- [x] Finish native verification and scoped review; ship the follow-up on PR #26.

Verification is clean: 14 native tests, light/dark and 16 largest-text screens. Scoped review
found no actionable issues. No simplification pass was needed for one runtime line. The normal
test session is signed out, the agent remains signed out, and the owned simulator is shut down.

The regression instrument is a sampled recording, not a static style assertion. The signed-in
animation has no persistent authored-test seam; recordings and the measurement method are
recorded in `tasks/evidence/2026-11-13-send-list-motion.json`. Physical-device pacing is unmeasured.

Follow-up diary sent with separate approval: `06db05a9-355a-474a-8e44-807ea1d18f0f`; one diary, zero command logs or attachments.

## Outgoing message animation (2026-11-13)

- [x] Inspect and record the pinned Exact template send flight.
- [x] Return the queued text message identity, including concurrent identical sends.
- [x] Adapt template spring phases to Mux bubbles, replies, drafts and reduced motion.
- [x] Verify the corrected keyboard origin, rapid sends, navigation and native checks.
- [x] Complete simplification and code review; no actionable findings remain.
- [x] Open new Mux PR [#26](https://github.com/rami-maalouf/multiplexer/pull/26) against main and link it to the task thread.

Test notes: MatrixCore identical-send and delivery/refusal tests pass (2 tests); 45 TypeScript tests pass. Full iOS verify: 14 tests, light/dark and 16 largest-text screens clean. Native signed-in drives cover multiline replies, rapid sends/new draft retention, route cancellation, reduced motion and sending while away from the bottom. Final standalone animation recording inspected. Both test sessions signed out. Mac test build stopped at the missing Matrix SDK macOS arm64 slice; physical-device frame pacing remains unchecked. Simulator AX fill did not deliver composer input; keyboard typing did. A fresh native build failed once without a printed diagnostic after Swift compilation; retry completed. Machine-specific generated paths are temporary and excluded from the PR.

Animation diary sent with approval: `2f4ff629-9277-4a43-a9c6-c6dbba6af9a6`; one diary, zero command logs or attachments. Comparison diary remains local.

## Final paired production demo (2026-11-09, user approved Mux direction)

- [x] Recover phone control after Rami's ready confirmation and capture the matching Beeper
  flow on the same physical iPhone. Profile, hold/drag, cancel and top-left back verified;
  no messages sent. Source full-r2: 11513/11513 frames written, zero skips, 24 capture drops.
- [x] Correct and replay `.devin/flows/beeper-profile-voice.yaml`: 27 actions/checks passed,
  zero failures/warnings. Close is the actual cancel target, not the overlapping add AX node.
  Idle placeholder and screenshot prove cancellation despite stale Stop controls in the tree.
- [x] Pair with approved Mux full-r1 footage, preserve whole natural gestures and Beeper's
  extra return-to-top flick. Cut idle waits; no acceleration, interpolation or UI replacement.
- [x] Deliver comparison `research/argent-demo/mux-vs-beeper-production-unblurred-r1.mp4`,
  25.9 s, 1600 x 1440, 60 fps, 1554 frames, silent. Native-resolution Beeper-only cut:
  `research/argent-demo/beeper-demo-production-unblurred-r1.mp4`, same duration/frames,
  1206 x 2622. Additional interactions fit 26 seconds without speeding up the apps.
- [x] Inspect paired profiles, expanded glass and final inbox frames; run 21 tooling tests.
  Sources, edit and hashes: `tasks/evidence/2026-11-09-paired-profile-voice-production.json`.
  Unblurred files remain local, mode 0600. Phone automation released; originals unchanged.
- [ ] Strict zero-drop raw acceptance is still unresolved: Mux source reported 2 drops,
  Beeper 24. Edited outputs inherit source timing gaps and are not zero-drop masters.
  Do not weaken the guard or interpret the edited comparison as a simultaneous benchmark.

## Profile and voice demo verification (2026-11-09)

- [x] Verify profile open/close, voice recording, native glass hold/drag and cancellation on the
  physical iPhone; independent recorded-flow replay passes all 17 steps. No messages sent.
- [x] Inspect captured motion: red stop control expands and forms a glass bridge to the capsule.
- [x] Add `--voice` (automatically profile first), current-contact override and failure-safe local
  cancellation. Twenty tooling tests pass. Mark recorder failures `rejected-capture` in metadata.
- [ ] Obtain a clean full raw take. r1/r2 were rejected for 2/9 reported capture drops, despite
  retaining every received frame. Raw r1 is diagnostic only, not the accepted master.
- [ ] Investigate capture drops during the voice segment. Instrumented r4 reports 23 drops
  between 47.39 and 48.94 s; no standard reason attachment. r3 exposed invalid drop timestamps
  causing JSON failure; omit invalid timestamps. No writer skips or readiness waits in r4.
- [ ] Consider native iPhone screen recording with Argent as driver if wired capture cannot
  deliver reliably. Do not edit, blur or retime to hide capture problems. Paired editing is now
  complete; strict zero-drop raw capture remains separate work.

## User-requested iPhone update (2026-11-09, installed and accepted)

- [x] Verify the normal device build installs over the same bundle without uninstalling.
- [x] Build current local sources, including the existing PushRegistration.swift working-tree
  change as-is. Install successfully; verify team 3V2UU7RRK9 and deep/strict code signature.
- [x] Ask for unlock when Apple's runner reports the phone locked. Rami confirms the installed
  app looks good. No independent before/after account-setting audit claimed.
- [x] Leave account and app data alone, release only this phone's automation resources, and
  record `tasks/evidence/iphone-update-20261109.json`. No app/framework source changes.
- [x] Add the optional Mux `--profile` choreography to `demo/take-argent.py`: open the chat-header
  profile by exact id, show it briefly, close via fresh bounds, and prove composer return.
  Eighteen tooling tests pass; a similarly named Send control cannot substitute for the profile id.
- [x] After Rami's unlock confirmation, verify the profile roundtrip on hardware. The initial
  locked attempt had zero steps; fresh `mux-profile-voice-20261109-r2` passes 17-step replay.
- [x] Close the profile, start voice recording, hold/drag the red stop control, then cancel
  without sending. Native expansion and glass bridging are visible in inspected frames.
  Audio automation is implemented; matching Beeper behavior and clean raw capture remain pending.

## Raw Mux complete for review (2026-11-09; Beeper deferred)

- [x] Recover runner after unlock, record a native-resolution single-flick pilot, and get Rami's
  feedback: better; do the full Mux flow now. No editing or app changes.
- [x] Replace forced-stop drags with momentum-enabled flicks and two-second settling windows.
  Tap a unique semantic top-left back button from fresh accessibility bounds, never edge-swipe.
- [x] Reject the first full take's 668 writer skips; add bounded writer-readiness waiting and
  strict no-reported-loss capture acceptance. Verify 15 tests and the complete Mux workflow.
- [x] Capture `research/argent-demo/private/mux-raw-natural-r3/source.mov`: 1206 x 2622,
  45.373 s, 2114/2114 received frames written, zero skips/drops, seven readiness waits, silent.
  Inspect native-size conversation and returned-inbox frames; release only this phone's runner.
- [ ] Have Rami review the complete raw take. Source timing remains variable, with motion-frame
  gaps up to 100 ms; no claim of perfect smoothness or of a Mux rendering bug.
- [ ] Capture Beeper with the approved raw choreography after Mux review. Do not resume editing yet.
  Existing media and app code untouched. Evidence: `tasks/evidence/2026-11-09-natural-raw-mux.json`.

## Raw natural-scroll preparation (2026-11-09, historical blocker resolved)

- [x] Confirm normal manual scrolling is smooth from Rami's report. Pause editing and app changes.
- [x] Verify current Argent physical-device gesture contract: momentum defaults true; false adds
  a 300-ms end hold. durationMs controls physical drag speed, not elapsed gesture time.
- [ ] Recover the runner: inbox preflight failed before any scroll or recording; XCTest timed out
  enabling automation mode (code 1000, xcodebuild 65). Asked Rami to unlock and leave Mux open.
- [ ] Record one natural flick at full native resolution, without UI queries during deceleration;
  inspect the raw file and frame cadence before calling it smooth or doing complete takes.
- [ ] Use fresh accessibility frames to tap each app's actual top-left back button. No edge-back.
- [ ] Capture both complete raw workflows once the one-flick proof passes. Do not blur, resize,
  composite, retime or re-encode these masters. Preserve existing edited artifacts unchanged.

## Scroll-cadence follow-up (2026-11-09, upstream diagnosis open)

- [x] Reproduce the reported stutter from the original captures; distinguish it from export losses.
- [x] Add sample-arrival, writer-readiness-skip and reported-drop telemetry; repeat both approved
  non-writing paths on the same iPhone. Every received frame was written. Release its runner.
- [x] Reproduce the 30-fps export loss with a failing alternating-60-Hz test, then preserve all
  60 fixture frames and 59 transitions in both masked and explicitly unredacted modes.
- [x] Export `research/argent-demo/mux-vs-beeper-unblurred-60fps.mp4` from the same original
  sources and edit. Verify 20 s, 1200 frames, no audio; pass 12 tests and default-privacy checks.
- [x] Obtain Rami's normal finger-scroll baseline without automation/capture: he reports it is smooth.
- [ ] Isolate automation versus incoming-screen transport if manual scrolling is smooth; profile
  Mux's scroll/render path before changing app code if it also stutters normally.
- [ ] Verify end-user scrolling quality after the upstream cause is established and addressed.
  A 60-fps file does not fix the source's 183-ms pauses. No interpolation or parity claim.
  Evidence: `tasks/evidence/2026-11-09-scroll-cadence.json`. Media remains local and gitignored.

## Paired Argent demo (2026-11-09, initial masked export)

- [x] Verify Argent physical-device launch and accessibility inspection for Beeper and Mux.
- [x] Verify that Argent video recording rejects physical iPhones; retain Argent as the driver.
- [x] Prove continuous wired AVFoundation screen capture with the iPhone unlocked.
- [x] Record and replay matching non-writing workflows on both installed apps.
  `.devin/flows/mux-demo.yaml` and `beeper-demo.yaml` passed. Beeper's recorded
  avatar selector is an account-fixture exception; refresh it when that picture changes.
- [x] Capture both takes, mask inbox identities/previews/pins through transitions,
  leave the approved family conversation readable, and export the side-by-side clip.
  Final: `research/argent-demo/mux-vs-beeper.mp4` (20 s, 1600 x 1440, 30 fps, silent).
- [x] Inspect final frames, run English/Arabic OCR on all 405 masked frames on both sides
  (810 checks, zero findings), pass 10 unit/integration tests, and preserve evidence in
  `tasks/evidence/2026-11-09-argent-demo.json`.
- [x] Release only this phone's Argent runner. Existing app sign-ins were not changed.
  Unredacted sources remain local under `research/argent-demo/private/`; never publish
  the source files or earlier draft exports. Implementation is committed separately from media.

## Self-hosted iPhone builds, 2026-11-12

- [x] Shared nonsecret team/bundle/gateway configuration, ignored local override and
  configure command; derive extension, shared storage, session and pusher identities.
- [x] Validate both device profiles and manifest before building; pass the chosen profile
  into Exact, then package runtime settings with the notification service.
- [x] Public Exact setup command plus licensed integration patch, verified from a public
  fetch to the validated source tree; refuse existing checkout destinations.
- [x] Own iPhone installer completed without launch; verify configured metadata, shared
  access, APNs, communication and strict signatures. Existing identifiers remain stable.
- [x] Fresh signed production export; 74 combined Bun checks with no skips; 13 native
  authored iOS tests. Custom runtime/settings/profile fixtures passed. Owned simulator shut down.
- [x] Self-hosted iPhone guide and discoverable links replace manual source-edit advice.
- [x] Independent review and follow-up passed; configuration tests preserve an operator's
  override file byte-for-byte. Both retained isolation findings are resolved.
- [ ] Verify fresh-Mac toolchain provisioning and another operator's actual Apple signing,
  gateway and locked-phone delivery. Current custom-identity proof uses fixtures.
- Notes: no AppDrop API key grant, store upload, server mutation or real-account drive.
  The user's chosen priority is own installation plus easy self-hosted builds; AppDrop
  owner-team sharing is an optional distribution choice, not a remaining setup requirement.

## Push across distribution channels, 2026-11-12

- [x] Reproduce the published preview missing push/notification service: AppDrop revision 2
  capabilities are false/empty; downloaded IPA has no extension or intent activity type.
- [x] Build a fresh production archive and App Store distribution export. Verify both
  signatures/profiles, production APNs, Communication Notifications, shared access and symbols.
- [x] Add `bun scripts/preview-ios.ts <build>` to produce a checked preview IPA using the
  production packager. It uploads nothing and rejects the old incomplete preview.
- [x] Run all archive/export cases: final combined Bun suite 64 passed, no skips.
- [x] Resolve preview direction: user prioritized own install and self-hosted builds.
  AppDrop People you approve is optional; no App Manager API key access was granted.
- [ ] Publish the prepared preview IPA, approve a test iPhone, inspect final re-signed
  entitlements, and prove a natural locked-phone production push and sender photo.
- Notes: initial store-extension link failed with disk full. Removed only disposable
  caches/artifacts owned by this worktree/session, then rebuilt/exported successfully.
  Archive tests also exposed whole-plist JSON conversion of CreationDate; assertions now
  extract ApplicationProperties. No server mutation, real-account drive, or store upload.

## Sender photos in iPhone notifications, 2026-11-12

- [x] Carry the sender's stable ID, profile media URL and recipient count through MatrixCore.
- [x] Fetch thumbnails only through the HTTPS homeserver, refuse redirects, bound total
  request time and received bytes, and retain text before optional photo processing.
- [x] Add incoming message intents with sender photos and local initials for missing/corrupt
  images; retain content title/subtitle/body and group context.
- [x] Package communication entitlement/activity types and reject old device profiles before
  building/installing. Simulator XML fits the fixed 462-byte section by omitting its
  version attribute/debugger grant; device debug entitlements remain unchanged.
- [x] First uncached photo and terminated-app photo banners inspected on real sandbox APNs;
  final initials banner inspected. Synthetic test sender profile restored; fixture logged out.
- [x] Three focused thumbnail tests, two plain/encrypted live push tests, native intent fixture,
  52 Bun tests, 13 native app tests and Contract/TypeScript checks pass. Independent review retained no findings.
- [x] Enable Communication Notifications for the Apple app identifier, regenerate its
  development profile and install/verify the avatar build on the phone. Strict signatures,
  development APNs, shared groups, device coverage and intent activity types pass.
- [x] Fix profile preflight to extract only Entitlements: whole-profile JSON conversion
  fails on Apple certificate/date values. A representative regression fixture passes;
  distribution assertions use the same extraction. Final Bun run: 57 passed, five artifact skips.
- [ ] Rami opens the updated phone app once and confirms a natural locked-phone sender photo.
- Installation: Apple's connection reset on the initial install; packaging/re-signing and
  install succeeded on retry. The phone app was not launched. No new server/account access.
- Notes: no Contacts access or real-account drive. Tests cover bad URL, status, MIME, size and
  invalid/missing image paths; full delayed network, expiration and Apple donation-failure
  races are not injected. New diary remains local until separately approved.


## iPhone push reliability, 2026-11-12

- [x] Start a clean worktree from origin/main; preserve unrelated original checkout edits.
- [x] Read-only live gateway audit: services active, production/sandbox configured, zero
  pushers before testing, no continuing APNs rejection outage in inspected logs.
- [x] Reproduce ordinary install missing APNs/shared entitlements and notification extension.
- [x] Reproduce failed replacement deleting the previous working route using actual native
  registration methods compiled with controlled IO, then verify corrected behavior.
- [x] Retry failed registration/disable while visible, register again on foreground return,
  serialize preference changes and preserve current session across suspension.
- [x] Add a complete development installer and document the push-capable build command.
- [x] 51 automated checks passed, 5 archive/export artifact cases skipped; 13 native app tests
  and the Contract/TypeScript gate passed. Independent review retained no findings.
- [x] Natural sandbox background alert inspected; foreground re-registration counted;
  final terminated-app sender/text banner inspected. Extension: 119-227 ms, 14-18 MB.
- [x] Complete installer installed the paired iPhone build without launching it; strict signing,
  APNs development and both shared groups verified. No real-account drive or server mutation.
- [ ] Rami opens the updated phone app once, then confirms a natural locked-phone message.
- Notes: a native test run overlapped early screenshot capture, so those captures do not prove
  a terminated app; the final terminated capture was repeated after the suite ended. Ordinary
  native test/verify builds need packaging again before APNs checks. One earlier baseline
  test-device session became inaccessible after replacing the old bundle; its pusher is gone,
  but remote device absence was not established. No server device deletion was attempted.


## Public documentation (2026-11-10)

- [x] Audit README, install/self-hosting/contributor guides, CLI/SDK/operator docs,
  website copy and relative documentation links against current main source.
- [x] Correct credential-handling examples, state push/GIF/bridge privacy boundaries,
  separate live operator scripts from portable setup, and preserve dated evidence.
- [x] Validate local links/anchors, shell-block syntax, external guide URLs and
  the website production build. DOM layout checks passed; screenshots could not
  be captured (preview timeouts, fallback browser unavailable). Evidence:
  `tasks/evidence/public-docs-20261110.json`. No native/server/production deploy run.
- [x] Add font license notices to the website's published assets.
- [x] Bundle the validated Exact integration patch and verify public source reconstruction
  (2026-11-12). The local commit need not be available at its public upstream URL.
- [ ] Prove complete toolchain provisioning and native build on a fresh Mac using the
  public setup path; source-tree equivalence alone does not establish that environment.
- [ ] Reconfirm the AppDrop preview's availability and separately prove public beta
  access and TestFlight push delivery. The existing URL responded after an initial
  timeout, but pairing/install were not exercised; upload receipts alone are not
  public installation proof.

- [x] Declare GPL-3.0-only for the project's original code (2026-11-10, Rami's
  request): add the official license and root notice, align package/Cargo metadata,
  preserve third-party licenses, and verify the license text and metadata.

## Expo Exact migration (2026-11-09, branch `chore/expo-exact`)

- [x] Point the app at `/Users/rami/Documents/code/exact/expo-exact` (`local/mux-integration`):
  Cargo patches, apple/web crates, `exact.mjs`, `app.json`, package file deps, AGENTS paths,
  packaging script default.
- [x] Port Mux's local Exact fixes into that checkout (scroll return, keyboard toolbar under
  glass, navigation tint, recording levels, archive packaging, Mac toolbar click); keep Expo's
  newer navigation/build behavior where they overlapped.
- [x] Framework checks: caps clean, docs `svg` topic fixed, Mac toolbar 25/25, targeted iOS
  Swift suites green (one XCTSkip for a window-release assertion that also fails on the old
  checkout in this host).
- [x] App checks on the new checkout: 38 Bun tests, contract `[]`, `verify ios` 13/13, Mac
  authored tests 13/13.
- [x] Commit the app path rewrite on `chore/expo-exact` / `main` (`e23147c`).
- [x] Commit the Exact port on `expo-exact` `local/mux-integration` (`8536d208c`).
- [x] Resume the Mux vs Beeper side-by-side demo after migration: paired Argent capture and the inspected 20-second privacy-masked export are complete (see above).

## Agent CLI (2026-11-08, branch `feat/cli-c0`)

`mx`: agents read the account and act on it from the Mac (plan D12). Layers: `mx` (Swift) ->
MatrixCore (shared with the app) -> matrix-rust-sdk built for macOS -> our Synapse.

### C0 Spike: MatrixCore on the Mac (done 2026-11-08)

- [x] The SDK built for macOS from the app's release commit (`scripts/setup-cli-sdk.sh`).
- [x] MatrixCore compiles for macOS with no change; `cli/` links it through a folder link.
- [x] `mx login`, `whoami`, `chats [--json] [--limit]`, `logout`.
- [x] As `@test1`: sign-in 12.6 s; `mx chats` lists the chats; `whoami` names SDK `14a0ada`.
- [x] Warm runs 0.3 to 0.5 s, fresh: a message `@test2` sent a moment before is at the top, unread 1.
- [x] Three `mx chats` at once on one store: all exit 0 with the same answer.
- [x] `mx logout`: the device is gone from the server (`clean-test-devices.sh --older-than 0`),
  and the local store and Keychain item are deleted.
- Seen: the cold first run printed chats before the server's order arrived (not by recency).
  Fix in C1: wait for the room list's order, or keep a background process synced.

### C1 Read only (implemented 2026-11-08; proof limits below)

- [x] `mx read <chat> [--limit n]`: messages as JSON lines (sender, text, time, ids, reactions).
- [x] A chat by room id or by name; a name that matches more than one chat is an error that
  lists the matches.
- [x] `mx search "<text>"`, `mx watch` (new messages as JSON lines, until stopped).
- [x] Decide from measurements: one process per command, or a background `mxd` (launchd) that
  stays synced, with `mx` as its client over a Unix socket. `watch` needs a long-lived process.
- [x] Read receipts never go out in C1.
- [x] `mx recover --key-stdin` opens the existing backup through MatrixCore; wrong-key refusal tested.
- [x] Valid-key recovery on a new CLI device: expanded suite proves an initially undecryptable
  historical message is readable after recovery. Private test key retained in Keychain.
- [x] Live read/write/watch acceptance as `@test1`, with synthetic incoming messages from `@test2`.
- [ ] Real-account read-only acceptance: no password in the documented Keychain service.
- [ ] Cold first-run order: rank coverage and before/after rank consistency were insufficient
  while SDK latest-event hydration continues; both attempted barriers removed.
  Cold ordering remains observational; warm newest-message ordering is asserted.

### C2 Writes, with safety (implemented 2026-11-08)

- [x] `send`, `react`, `mark-read`, `later` (Send Later).
- [x] Read-only unless a write is asked for; read receipts off except the explicit `mark-read` command.
- [x] External exact account/room allow-list, deny by default including test accounts.
  No CLI policy-edit operation. Real account stays denied until its five test-room ids are
  independently confirmed by the operator. This is a CLI guard, not a same-user OS sandbox.
- [x] `--dry-run`, and a local audit log of every write.
- [x] Proof: allowed/refused test-room writes, dry-run absence, audit outcomes and process lock.
  Text/reaction return server event ids; reactions add only and do not toggle.
- [ ] Allowed/refused dry-run on `@rami`: credential unavailable; no real-account writes attempted.

### C3 Agent door (optional)

- [x] Plain CLI and agent usage documentation suffice for the scripted acceptance; no MCP
  wrapper or daemon added. Watch is a foreground best-effort stream with a bounded snapshot,
  not a durable event queue. Stop it before another session command.

Final review (2026-11-08): five mechanical findings applied; release build, three unit tests,
and 50 live checks passed. An injected incomplete audit record refused a send without
appending; scheduled delivery now uses a bounded poll. Server-confirmed writes report
postaccept audit failure explicitly and schedule success follows the durable audit.
- [ ] Add attachment metadata and reply context to read/watch JSON; current text can be empty
  for an uncaptioned attachment. Review finding 3 requires a richer public output schema.

Current-main integration (`f6169a8`): retained both sets of additive plan/task entries;
release build, three parser/policy tests and 51 live checks passed on the combined source.

Verification expansion (2026-11-08, requested after the smoke-test coverage audit):
- [x] 58 XCTest entries (57 substantive and a subprocess helper): every command's arguments,
  output/resolution/watch contracts, policy, audit short-write/fsync faults, confirmed-write
  failure reporting and real process contention/SIGKILL release.
- [x] 18 named live scenarios passed, zero blocked: recovery, encrypted wire data and peer
  decryption, merged read/search, receipt absence and explicit receipt arrival at a peer,
  scoped/merged/unscoped watch, restart, bursts, scheduling and server-side logout revocation.
- [x] Fractional-second ISO scheduling regression reproduced through the CLI and a failing
  unit case, then fixed. Postaccept output-failure regression also failed before its fix.
- [x] Coverage and limits: `docs/cli-test-coverage.md`; per-feature live evidence:
  `tasks/evidence/cli-feature-coverage-20261108.json`. Passing tests do not certify cold ordering,
  durable watch replay, real-account acceptance or a whole-server outage.
- [x] Reviewed full-suite rerun: 58 XCTest entries, five Bun policy-backup cases, 19 live
  scenarios (zero blocked), legacy smoke passed. Real closed-stdout regression failed before
  explicit SIGPIPE ignore and now verifies exact output-failure reporting after server acceptance.
  Encrypted scheduling verifies refusal reached the mutation boundary plus no pending/delivered
  event; each scheduling command computes a fresh deadline. Private on-disk policy backups
  survive interrupted runs and refuse stale overwrite. Review methods/limits are recorded in
  `docs/reviews/2026-11-08-cli-coverage.md`.

Verification commands: `swift test --package-path cli --filter ArgumentsTests`;
`scripts/mx-lock.sh matrixcore cli-acceptance -- bun scripts/test-cli.ts`.
The release linker currently warns about one missing Rust debug object referenced by the
prebuilt archive; executable linking and live acceptance work. SDK xtask deletes the
Rust object referenced by its debug map. A trial whole-archive strip changed global symbol
addresses and broke third-party assembly linking; the pristine archive was restored and
rebuilt successfully. No strip workaround shipped. Record separately from Exact.

## Exact validation continuation (2026-11-07)

- [x] Recover the original thread's later TestFlight check: compliance saved, build 2
  Ready to Submit, Teammates contains only its invited owner. This supersedes the
  earlier pending-France checklist below. PR #14 is still absent from build 2.
- [x] Fix the text fade endpoint clock mismatch, local Exact commit `a7ae7d07b0`.
  All 35 TextPlace iOS cases pass, including the hosted pixel comparison. Existing
  endpoint assertion unchanged. Earlier tracing edits were present and are not
  committed with the production fix. Logs: `/tmp/mx-continue-fade-tests.log`.
  Endpoint stress: 100 consecutive passes (`/tmp/mx-continue-fade-repeat.log`);
  caps passed (`/tmp/mx-continue-fade-caps-final.log`).
- [x] Recheck the drive refusal fix: 49 focused tests pass with pinned Bun 1.4.2.
- [x] Send one validation diary with existing authorization, receipt
  `ac9481f6-814f-49b1-bbc1-33193c87b718`; owned Simulator is shut down.
- [ ] Complete publication gates and publish the isolated endpoint fix. Broad build
  prerequisites consumed disk space and were stopped before completion. Cargo's
  supported dev cleanup recovered 24 GB. No broad suite is claimed green.
- [ ] Resolve the separate fade-completion callback timeout and hosted navigation
  failure. Do not replace either with a relaxed assertion or another timeout increase.
- [ ] Finish menu/surface validation. Direct replay of the saved menu xctestrun
  failed because it had no test bundles; the fresh rebuild was stopped for disk pressure.
- [ ] Integrate validated fixes under the helper lock before making another release.

## Teammate-testing checkpoint (2026-11-07 resumption)

- [x] Recover app helper results and inspect the saved group-info comparison. PR #14
  holds all four fixes, on #13; its description now explains behavior and evidence.
- [x] Inspect the full MatrixCore result: 129 tests, two skipped, two failures.
  Unread-line count stayed 22; recovery first sync timed out. Rerun both together
  through the shared lock on MX demo: two passed, zero failures, 191.625 s.
  Logs: `.exact/members-fix/logs/{matrixcore-full,isolated-rerun}.log` in this checkout.
  Cause remains unresolved; isolated success does not make the full suite green.
- [x] Verify the Exact CLI refusal branch: 49 tests passed with pinned Bun 1.4.2;
  caps passed. Newer Bun re-execution hit known finding 42; evidence added.
- [x] Send the remaining diary with Rami's existing authorization: one diary,
  21 command-log lines, receipt `be9ec5d7-b554-4bc1-8762-38bedae7bf5a`.
- [x] Shut down only the owned MX demo Simulator after test teardown.
- [ ] Finish Exact native validation and publish the four local branches. Large-title
  validation and the baseline both have native failures; a stress run also found
  `testAFadeWaitsForTheLatestChangesCommit` failing once in 680 cases. Local branches
  are `drive-refuses-expect-naming-steps`, `large-title-opens-expanded`,
  `drive-picks-upward-menu-rows`, and `painted-menu-surface`. None was integrated.
- [ ] Rami answers the France question and saves it. Inspect TestFlight build 2's
  current status afterward. Preview snapshots timed out; browser fallback is
  unavailable. No compliance answer or export metadata was changed.
- [ ] Include PR #14 in a later TestFlight build after integration and verification.
  Build 2 does not contain these four fixes.

## Mux identity (2026-11-06)

- [x] With Rami's approval, send only the branding session's Exact diary. Receipt
  `a83c1989-e345-4828-8cb5-60c983aeb0df`: one diary, zero logged commands, no
  attachments. Archived that diary; preserved the 41 older diaries and command cursor.
- [x] Adopt the selected three-fold glass paper-plane PNG and the name Mux. Update
  visible copy, manifest names, device/push display names, and voice-file vendor.
  Keep installation, storage, Keychain and test-room identities stable.
- [x] Verify the installed app icon and name, inspect the sign-in screen in both
  appearances, and run the existing iOS verification. Branding is a mechanical
  rename/configuration change; no new behavior tests are needed. MatrixCore's voice
  metadata change uses the existing dynamic vendor-length encoding. Its app copy
  was refreshed with `scripts/setup-matrix-sdk.sh`. Verification: 12 native tests
  passed, no light/dark findings, no overflow on 14 largest-text screens (124.4 s).
  Visually inspected the installed icon/Mux label and both sign-in appearances.
  Receipt: `tasks/evidence/mux-branding-20261106.json`. No physical-phone install.
  Also repaired three inherited feedback-report headers; issue format now passes.
  Code review: skipped (mechanical diff): strings, assets, configuration, documentation
  and metadata only; no control flow changed.

- [x] Keep real-account identifiers and lookup details local (2026-11-10):
  generalize tracked references, preserve the safety rule and original context in
  `.local/accounts.md`, ignore `.local/`, and verify the private file is untracked.
  Documentation only; existing git history is unchanged.

- [x] Declare GPL-3.0-only for the project's original code (2026-11-10, Rami's
  request): add the official license and root notice, align package/Cargo metadata,
  preserve third-party licenses, and verify the license text and metadata.

Framework migration (2026-11-09): app integration and local package dependencies now use `expo/exact` at `94b8671f70fe2e25b307a40e7fce66dc27c9f802`. Existing feature edits are preserved. The iOS simulator build and all 12 authored signed-out tests passed; frozen Bun install and Contract compilation passed. Physical-device delivery and signed-in visual parity were not requalified. Details are in the migration diary.

- [x] Enforce the user's 2026-11-05 stop: wind down at 07:44:48 UTC, halt all related
  lanes and delegated tasks by 07:49:48 UTC, verify cleanup, disable the one-time alarms
  and remain stopped until fresh user authorization. Deadline overrides remaining tasks.
  Halted early at 07:30 UTC: only the coordinator's final receipt remained active, no child
  or queued lane; all five owned simulators Shutdown, auth/core locks absent. Both alarms
  disabled after verification. No automatic continuation from the remaining checklist.

The plan, decisions and facts are in `tasks/plan.md`. Phases 0 and 1 are in
detail. Later phases are rough. We detail each one at the checkpoint before it.

T1.1 and T1.2 do not need the server. They can run while Phase 0 waits for DNS.

## Website and README (2026-11-06, branch `feat/mux-website`)

- [x] Root `README.md`: what Mux is, why we built it, how it works, how we built it, the folders.
- [x] `website/` v1: an Exact site, one page built ahead; `verify` clean (replaced by v2).
- [x] `website/` v2 (Rami: "production website", Three.js plane, little text, no other product
  named): static HTML, CSS, a Three.js scene loaded after first paint (117 KB brotli), fonts
  self-hosted; checked at 1440 and 390 px, the opening flight, reduced motion and scrolled states.
- [x] Exact findings 137 to 142 (diary `apps/multiplexer/.exact/diary/2026-11-06-a-landing-site.md`).
- [x] Published at `https://mux.orbitlabs.studio` (`website/deploy.sh`, Vercel project `mux`, 2026-11-06); checked live at 1280 and 390 px.
- [x] v3 (Rami, 2026-11-06): title "One app for all your chats", Sora and Geist, no gradient on any
  heading; the plane as the title's full stop with one flight (wind-up around the O, throw, spring
  down the l, release, roll, spring landing); the 3D plane in the logo's sampled colours with sparks
  and shooting stars against its flight. Checked at 1440 and 390 px, 320 px, reduced motion.
- [ ] The setup guide: a server, a domain, the bridges, and the app, for someone other than Rami.

## Fixed: "seen" in the list on a long-running device (2026-11-06)

- [x] The reader's receipt did reach the long-synced sender (both stores held it within 2 s). The list
  compared the receipt's event time (the server's) with the sent message's time, which on a device
  that has synced for a while was the device's own clock: 53 ms later, so the preview stayed "sent".
  `previewStatus` now also counts a receipt on this account's own message with the same text, less
  than a minute before. `testThePreviewSaysSentThenSeen` passes on the run's shared devices, after the
  other tests of its class. On an iPhone whose clock runs ahead of the server, read messages would
  have stayed "sent" in the inbox.

## iPhone video review (2026-11-05, documentation only)

- [x] Review the complete user recording, transcribe locally, preserve screenshots from
  both apps, and separate explicit requests, visible facts and secondary observations.
  Report: `tasks/reviews/20261105-iphone-video-feedback.md`; local illustrated report:
  `research/iphone-feedback-20261105/report/index.html` (private, ignored).
- [ ] R01-R04: resolve horizontal list drift, row swipe actions/full swipe, foreground
  scrolling freeze, and avoid blank loading for already available conversations. Existing
  navigation/cache tasks remain open; this new evidence is not a successful regression test.
- [x] R02 row swipe actions (2026-11-05, branch `work/row-swipe`, Simulator only): each chat list row is
  Exact's swipe row (`contract vocab swipe`, long form), so UIKit draws and runs the swipe. Left: Archive
  (Unarchive in the Archive list), the outermost, and Mute or Unmute; a full swipe archives. Right: Read or
  Unread (whichever applies); a full swipe toggles it. A slow short drag snaps back, a tap on a shown action
  acts once on that row and closes it, a diagonal drag scrolls the list, and the row's tap and long press
  are unchanged. Each action is the long-press menu's `changeChat`, which acts on every room of a merged
  chat (not driven: `@test1`'s only merge is in no list). Reproduced first (the old row showed nothing).
  Screenshots and a 43 s recording: `apps/multiplexer/.exact/r02/` in the sibling checkout
  (dark, light, the largest text size, Reduce Transparency). `verify ios` clean. On the iPhone: still to see.
  Regression fixed 2026-11-05 (branch `work/r02-insets`): the swipe rows had lost the cell's 16-point margins
  (pictures at the left edge, chevrons and badges cut at the right); the swipe's content now writes them
  (`padding="0 16px"`). And a swiped row's line ran full width after it closed: fixed in the Exact integration
  checkout (`cc75ef11d0`, `SwipeActionsIOS.swift` `restore()` redraws the list's row lines). Screenshots:
  `.exact/r02i/` (rest dark, light, largest text; a row closed after a swipe, light and dark). `verify ios` clean.
- [x] R01 the whole inbox list moved sideways (2026-11-05, branch `fix/inbox-video`, Simulator only).
  Reproduced on the build Rami's phone had (before R02), with the real account's chats (read only, agent mode,
  real touches): horizontal pans shifted the whole list about 75 points left, under the fixed title and bar,
  and it stayed shifted. `@test1`'s chats did not reproduce it. Cause: with those chats the list's content
  was 446.875 points wide on a 402-point screen (no node's frame passed the edge: text wider than its
  box), and a list that may scroll sideways takes its widest content, so it had 45 points of horizontal
  range. R02's swipe rows clip each row's overflow (the same chats measured 402 after R02), which hid it
  for rows only. Fix: the room list, the search results and the filter sheet scroll up and down only
  (`overflow-x="hidden"`); a row's own swipe scrolls inside the row. Shown fixed: the same pans on the
  pre-R02 build with only this line moved nothing, and on the branch R02's swipe still opens a row while
  pans elsewhere move nothing. `verify ios` clean (12 tests). Recordings with real chats stay in `/tmp`;
  the `@test1` ones are in the checkout's `apps/multiplexer/.exact/r01/`. On the iPhone: still to see.
- [x] R06 content stays visible under the floating bottom bar (2026-11-05, branch `fix/inbox-video`, Simulator
  only, `@test1`). Reproduced: a solid background backing ran from about 70 points above the bar to the screen's
  bottom, so rows faded out above it and nothing showed under the controls. Now a material, "ultra-thin",
  masked from full at the bottom edge to none 24 points above the bar, as the chat lane's edges (it
  started with "thin": that read as a grey shelf, darkest in light mode). The list also runs on under the
  home indicator (`margin-bottom=-34`, its padding 34 points more), so the band blurs rows, not empty
  background; at the list's end the last row still ends 16 points above the bar. Checked in dark, light,
  the largest text size, and with the Simulator's real Reduce Transparency setting (UIKit draws the glass
  opaque and the band as a solid fade; no app fallback needed). `verify ios` clean (12 tests).
  Screenshots: the checkout's `apps/multiplexer/.exact/r06/` (`before-*`, `after4-*`).
- [x] R05 a lighter, translucent inbox top edge (2026-11-06, branch `fix/inbox-video`, Simulator only, `@test1`).
  Reproduced: the title row stood above the list on the page's background, and the rows were cut off sharply
  under "Inbox". Now the title (or Select Chats' count) is the list's first row, sticky (`InboxHeader`), and the
  list starts under the status bar (62 points up, padded back in the header): the rows scroll on under the
  title and the status bar, softened by the same "ultra-thin" material as the bottom bar, masked to fade out
  just below the title. The material shows only while the list is scrolled from its top, as UIKit's scroll edge
  effect: at rest it would show only its grey tint. The Inbox button scrolls to an empty first row above the
  sticky header. Checked in dark and light (the status bar readable), the largest text size, Select Chats, and
  the Simulator's real Reduce Transparency (a solid fade). `verify ios` clean (12 tests). Screenshots: the
  checkout's `apps/multiplexer/.exact/r05/` (`b-*` with the status bar, `xxxl-*`, `select-*`, `rt-*`, `top-*`).
  Follow-up (coordinator review): row text was still sharp right under "Inbox". The header now uses the chat
  header's layers and fades (R07: thin or dark, ultra-thin or dark, the `chat.edge` tint), at full strength 24
  points past the title's foot. The list's first row has a top line the app cannot hide (finding 49): at rest it
  sat at the screen's top edge, so a 1-point strip of the page's colour covers it there. Checked with two-line
  rows in dark, light, the largest text (row text readable only in the fade, about 40 points below the title),
  Select Chats and Reduce Transparency (`q-*`, `e-*`). `verify ios`: 12 tests pass; its 4 contrast notes are the
  accent preview's accepted pair (d896bd4). Integrated as 0154097.
- [x] R12 inbox title, density and hierarchy (2026-11-06, branch `fix/inbox-video`, Simulator only, `@test1`).
  Compared with the video's Beeper frames (01:32, 01:41): Beeper has a compact "Inbox" title, rows of one
  height (about 80 points, two preview lines kept), small grey times and no chevrons; ours had a 28-point
  title, rows of 60 or 80 points, accent times at 15 points and a chevron on each row. Now: "Inbox" and
  "Select Chats" are title 3 (20 points, bold); the picture is 48 points; every preview keeps two lines
  (`min-height="2.6em"`, so the slot grows with the text size); the time is footnote and grey (the bold name
  and the count say unread); no chevron. The lone pinned chat stays centred, as Messages shows one pin; the
  line above it is gone since R05. Checked in dark, light, the largest text (rows wrap, nothing cut) and
  Select Chats. `verify ios` clean (12 tests). Screenshots: `apps/multiplexer/.exact/r12/`.
  Left as it is: in Select Chats the row lines start at the picture, not at the name (the list host places
  them; it was so before R12). Fixed later in the real-data pass: the lines now start at the name.
- [x] Real-data pass of the inbox (2026-11-06, branch `fix/real-data-pass`, the real account read-only, signed out
  after; screenshots only in /tmp/mx-real-pass/, never in git). Checked the inbox, filters, Archive, search
  and five chats in dark. Fixed: long chat names wrapped to four lines (now one, two at the accessibility
  sizes, the muted bell kept after the ellipsis); row lines started at the initials for chats without a
  photo (now always at the name: the text is written first, the row shown reversed); search's chat rows
  kept the old style (now as the inbox's); the search field's query stayed at 22 points at the largest
  sizes (now up to 28); the bottom edge in dark mode was a grey band (about #25, now #0b or less, with the
  chat composer's "dark" material and chat.edge-bottom tint). `verify ios` clean (12 tests).
- [x] Chats with no preview and no time in the list (2026-11-06, branch `fix/instagram-previews`). Cause:
  the sdk's latest event comes from the events the device has, and the room list syncs only each room's
  newest event; when that is no message (a reaction, a member's new picture, a redaction) the room has no
  latest event until it is opened. On a new device: 132 of 187 chats on the real account. Fix: `NewestMessages`
  asks the server once per launch for such a chat's newest message (`/messages`, filtered, no edits or
  deleted ones), reads it through the sdk (which decrypts it), fills the row's preview and time, and keeps
  it in the store folder. On the real account (read-only): 5 of 327 chats left without a time, all without messages
  this account can read. The unread counts agreed: search shows the list's own record; the 0 was read
  seconds after a sign-in, and the same chat shows 66 in both once synced. A sign-out stops the asks first.
  Test: `NewestMessagesTests` checks the fallback itself (`@test2`'s message under its newer reaction is
  found, then shown). It does not reproduce the fault: in one small test room the sdk has the latest
  event (it passed with the fallback off), so the proof of the fault and the fix is the the real account count.
- [x] Instagram raw markdown after ed95f6e (same branch). Cause: the messages are photos and videos with
  a caption (`m.image` with `formatted_body`), and captions never went through `FormattedText`; search,
  bookmarks, the info page and the list's text preview also read the plain body. The real html is
  `<strong>title</strong><p><a href="address?query">address</a></p>`, so the link (its text is its address
  without the query) was written twice, the paragraph had no line break, and the html's own line breaks
  stayed. Fix: `FormattedText.words` for every kind and screen, links shown once, blocks on their own
  lines, source line breaks as spaces (code blocks kept). Unit tests in `FormattedTextTests`.
- [ ] Intermittent: once after the fix, a drive's sign-out left its `@test2` device (JXTKKHNGGJ) on the
  server, with no error logged; 4 later sign-outs with logging all worked. Watch for it.
- [ ] Minor: a preview that starts with a long link leaves "You:" alone on its first line (native text
  wraps whole words). Left as it is.
- [x] R03 scrolling frozen after a return to the app (2026-11-06 → 2026-11-07). Verified on build 15 above. Original observations on
  the iPhone. Simulator never reproduced; diagnostics remain (`dd9343b324`, file log
  `584858860a`). Phone log (return=2): `_UIFlexInteractionPanGestureRecognizer` on the Exact
  window stayed `.changed` after the finger lifted (finding 151). A host try that toggled
  `isEnabled` on began/changed recognizers (`e2b58b6992`) did **not** stop the freeze; Rami
  confirmed; that workaround was reverted (`4251663c25`). Keep the log; do not ship speculative
  remount/release hacks until a real fix is proved on the phone.
  Read-only recheck 2026-11-07 on the installed orbit build (`com.ramimaalouf.multiplexer.orbitb4a3b6a2`,
  signed-in `@rami`): inbox scroll before background worked; after Home →
  `runningBackgroundSuspended` → reopen, two further scrolls each moved the list (AX diffs
  non-empty). No chats opened; nothing sent or marked read. Evidence `/tmp/mx-ready-r03/`.
  Does not close R03: automation did not reproduce the stuck pan; leave open until a finger
  freeze is gone or a real fix is proved.
- [x] Inbox↔Archive capsule waited on a full native `rooms` reload (2026-11-07, with R03):
  `chatList` keyed `roomList`. Now `scopedInbox` lists every chat under the filter; the contract
  picks inbox/Archive/Low Priority/Reminders with `inChatList` (pinned still leave inbox+all for
  the grid). Capsule flip does not await native. Same branch; `verify ios` clean.
- [x] Jump to newest and Send stopped short of the chat's end (2026-11-06, Rami): `block="end"`
  put the last row at the list's edge, behind the composer (the list's 100-point bottom padding)
  and, with the keyboard up, under the keyboard; never at the end, so the list never followed it.
  Now both scroll smoothly to the true end (`offset=` past the last row, clamped to the scroll
  range). Reproduced and checked on the Simulator: near, far up, keyboard up and down
  (`apps/multiplexer/.exact/scroll-end/`). Tests: 12 passed.
- [x] Composer as Beeper's (2026-11-06, Rami): the +, the field and the voice button are one glass
  group (`glassGroup=8`), each glass with its own press; typing moves Send inside the field (the
  accent's prominent glass) and the field reaches the row's end; Stop and the draft's Send are
  prominent glass (Stop tinted the system red). Needs Rami's finger for the glass merging.
  Then (Rami): the network logo leaves the field once typing starts; the field widens with a layout
  transition as the voice button fades and Send grows in (Reduce Motion: fades only); Send is 32
  points with 8 around it; Stop's red is softer (`voice.stop`, the system red part clear).
  Frames in `apps/multiplexer/.exact/edge-fix/anim-*.png`. The logo was not seen in a drive: the
  test users have no bridged chat.
  Then (Rami): the recording red is muted and darker (`voice.stop`, `voice.ink`, `voice.recording`);
  Stop, Send and the draft's Send are glass views tinted by `-exact-tint-color` (Exact `0d43115cb6`:
  UIKit's tinted glass on a glass box), so they share the row's glass group (Send, inside the
  field, is isolated by the field's glass, as nested glass is); the live waveform draws levels in
  decibels (Exact `31063d7dbb`, Apple and web; Android not compiled here, left as it was).
- [ ] Exact: a growing field is a line short at three or more lines (finding 136); the composer's
  `line-height=1.25` fixes three lines, four or more still scroll a little.
- [ ] R05-R09: validate lighter inbox top/bottom material, progressive chat header/status
  protection, translucent composer field and coherent Add/voice controls on actual hardware.
  - [x] R07-R09 on the Simulator (branch fix/iphone-chat-materials): the chat header now
    shows the messages behind Back, the title and More as blurred colour only: two stacked
    materials at full strength from the status bar down through the title's capsule (the
    `dark` material in dark mode, whose grey stays near black), fading out 20 and 32 points
    below it, and a `chat.edge` tint, in place of a solid backing. Text bubbles behind the
    avatar and title are unreadable in dark, light, the largest text and two-line titles.
    The transcript reaches under the composer and the home indicator; the field is a glass
    capsule, + and voice (or Send) are 48-point glass circles beside it, and the messages
    under them are blurred and dimmed (`chat.edge-bottom`). Reduce Transparency draws both
    edges solid. Checked in dark, light, the largest text size and Reduce Transparency;
    idle, typed, multiline, reply, recording and keyboard states. The voice draft state
    could not be reached in a drive (the recorder stays `opening`): check it on the iPhone.
  - [ ] Rami (2026-11-06, iPhone): the stacked top materials and the solid composer fade still
    read as a black shelf that reaches too far. Later revision on `fix/daily-chat-experience`
    (uncommitted): composer edge matches the home bottom bar; chat top bar uses `top=-62` so
    its soft edge covers the status bar (was a hard page-colour shelf above the clock),
    transcript runs under it (`margin-top=-62`). Rami (iPhone, same day): the tops read white,
    blinked on and off with scroll in the inbox, and showed lines under the clock. Now both tops
    are the home bottom bar's recipe, mirrored: `dark` material in dark mode (`ultra-thin` in
    light), `chat.edge-bottom` tint, one straight fade, full for the first 40% (a little more
    blur than the bottom), 40 points past the controls; the inbox top is always drawn while the
    list runs under the status bar; `chat.edge-top` is gone. Status band checked in display
    shots: one smooth ramp, no line (`*-v11`, `chat-display-*-v11`). Then, by Rami: a little
    less blur under the status bar only (mask 0.7 at the top, full by 40%; `*-v12`). That left a
    dark line at the bottom of the status bar (Rami's iPhone shots): the blur peaked there, so
    that row hid the most content. Our mask, not Exact. Now the strength only falls going down:
    85% through the status bar and the controls, then one straight fade (`line-a*` old vs
    `line-b*` new). A faint line stayed (Rami): UIKit's own iOS 26 scroll edge effect under the
    status bar, on the inbox list and the transcript, ending at y 62. Now
    `-exact-scroll-edge-effect="none"` on both (`line-c*`; only rows 0 to 62 changed, bottom
    edges identical). Rami: still a faint line. Next cause: the fade's corner (flat to 40%, then a
    straight fall) reads as a dark line where the slope changes (a Mach band), at about y 58 in
    the inbox and y 70 in the chat. Now both layers (material and tint) share one eased curve
    (flat to 30%, then smoothstep stops to 0), with no corner (`line-d*`). Not reproduced on the
    Simulator: its rows under the band are too dark to show a faint line. Installed on the iPhone.
    Rami: "barely noticeable", pushed to main.
  - [x] Rami (2026-11-06, iPhone follow-ups, pushed to main one commit each): the inbox bar 6
    points lower and the composer 16 points lower (keyboard down only); the chat's More is three
    dots without a ring; the jump arrow is a 28-point circle (was 44) in a 44-point tap area.
  - [ ] Interactive liquid glass on the chat title's capsule and the composer's field (their own
    `press`, no press dim; finding 135). The agent cannot show the swell: needs Rami's finger on
    the iPhone.
    Needs Rami's eye on the phone.
  - [x] Rami (2026-11-06, iPhone follow-up): voice recording matches Beeper's row: X replaces
    "+" (and stays X on the draft, not trash); soft red fill capsule with no stroke; Stop is
    liquid glass with a light red wash and a small red square; the composer field stays mounted
    so the keyboard stays up; chat top blur is one long fade that is clear by the profile (no
    hard cut). Simulator shots: `apps/multiplexer/.exact/kb-ui/` (`recording.png`, `draft.png`,
    `blur-smooth.png`, mid-scroll keyboard). Installed on the paired iPhone (locked, so open it
    after unlock).
- [ ] R10: capture Multiplexer keyboard parity first; current video shows only Beeper's
  keyboard. Preserve system input behavior and accessibility.
  - Captured on the Simulator: the system keyboard's glass shows only the black page,
    because the page ends at the keyboard's top (`resizes-content`), so no message is
    under it. It differs from Beeper.
  - [x] Fixed on the Simulator: while the chat is on top, the root's `interactive-widget` is
    `overlays-content` and the composer is the keyboard's toolbar (`toolbarPlacement="keyboard"`),
    so the transcript keeps its size and the keyboard's glass shows the messages; every other
    screen keeps `resizes-content`. Needs the local Exact integration commit "a keyboard toolbar
    insets a scroller that runs on under it" (the transcript reaches under the composer). Checked:
    keyboard at the chat's end and scrolled, light, return from the info page, Back with the
    keyboard open, inbox search, GIF search, the info page's search.
  - [x] Mid-scroll rise (2026-11-06): Exact only moved the offset when the transcript was at its
    end, so a mid-scroll chat stayed put under the keyboard. `KeyboardToolbarIOS.adjust` now
    shifts `contentOffset` by the inset delta whenever the scroller is not at the end
    (`exact2-multiplexer-integration` `ae8946aca0`). Proven mid-scroll: bubble Y moved up with
    the keyboard (`away` true); shots in `.exact/kb-ui/mid-*.png`.
- [ ] Triage secondary R11-R12 rich link cards and typography/density separately from the
  explicitly requested blockers. Do not infer missing pins or unread-count bugs from unmatched views.

No implementation, agent work, runtime or device testing is authorized by this review.
All detailed acceptance criteria and evidence limits are in the report.

### R04 A chat opens on its messages, not a spinner (2026-11-05, branch `fix/r04-loading`)

**Cause.** The native `messages` call answered only after three steps in a row: finding the "New"
line (it may page back up to 300 events), paging back until 20 messages show, and checking for the
room's start. Each page-back step also waited for 0.5 s of quiet in the timeline (`settle`). Until
all of it was done the chat showed a spinner on a blank body, even when the SDK already held the
messages. Across launches the SDK keeps only a chat's newest event, so a first open after a launch
had nothing to show at once.

**Fix.**
- [x] MatrixCore `opening()` (`ChatOpening.swift`): answers on the timeline's first diff (or its
  first page on a device that has nothing), then fills the rest of the first screen behind it and
  notifies the chat (`settling`). A "New" line given early counts only when the read receipt's own
  message is loaded; else it waits for the settled answer. After a timeline reset (a sync with a
  gap) the chat fills its first screen again. `messages()` and `isAtStart()` keep their full
  behaviour for every other caller; loading older messages waits for the fill.
- [x] App: each chat's last settled answer is kept (40 chats) and a chat opened again answers from
  it synchronously, then asks for the live answer at once (`freshenThread`, `freshenPeek`). While
  the live answer still fills, the copy's older messages stay in front, so no text disappears.
  Reading (mark as read) waits for the live answer; the "New" line waits for a settled answer
  unless it is already known.
- [x] The copies' file lives in the session's store folder (deleted at Sign Out), written by the
  native module with iOS file protection (until first unlock: the app writes it in the background)
  and excluded from backups. The SDK store beside it has no passphrase and is not excluded from
  backups (not changed here). The copy holds message text, names and the file names of thumbnails
  in the media cache (in Caches, never backed up), no picture bytes: with them a photo keeps its
  place and picture in the first frame.

**Measured** (Simulator, 15 fps screen recordings, blank body with a spinner after the tap):
- [x] `@test1`, first open after a launch: base 3.0 s (chat A) and 0.7 s (chat B); fix 0 to 0.13 s,
  newest message at once, full first screen by 0.5 to 0.7 s.
- [x] A-B-A: base 1 frame (up to 67 ms); fix 0 to 1 frame.
- [x] After a relaunch (copies on disk): 0 frames; full content in the first recorded frame.
- [x] New device (never opened): newest message after 1 frame (67 ms); first screen fills in 1 to
  2.6 s under the small older-messages spinner.
- [x] the real account, read only, a new device with 324 chats: a large WhatsApp group shows messages in its
  first chat frame and moves to its "New" line; a small group shows its newest message at about
  130 ms. Signed out after.
- [x] "New" line placed on the first of three unread messages; a draft kept across A-B-A.
- [x] Core: `ChatOpeningTests` (2), `ChatDetailsTests`, `MatrixCoreTests`.
  `testANewLineFurtherBackThanTheChatLoads` failed once on an unread count with network timeouts.
  Cause (2026-11-06): a new device counts only the few newest events it holds ("device 2"); the
  SDK pages back to the read receipt in a background queue with no time limit, and the server's
  count is 0 on our Synapse (sliding sync), so it cannot help. The test waited 20 s for 25. Now it
  waits for some unread, opens the chat (which pages back), then expects 25. Passed 3 in a row.
- [x] A return from the background (2026-11-06, exact2's `bench/bakeoff/drive.mjs`: real touches,
  Home, same process on return; `@test2` sent 3 messages while away). After 100 s away the chat
  flickered for about 6 s between its kept copy and the live answer (2 of 3 times; not after 40 s):
  `loadMessages` served the copy on every ask after a live one, so each change on the open chat
  showed the copy first, and a live answer still `settling` is not kept, so the copy was old. Fixed:
  only an opening shows the copy (`showingLive`, per screen). After: messages stay, the new ones
  arrive with no spinner and no step back; A-B-A still shows the chat in its push. Proof:
  `apps/multiplexer/.exact/r04-return/`.
- [x] The room list's text wider than its box (2026-11-06, the real account read only, signed out after).
  Found with the drive's `check` on every screen (the list's own range is hidden by
  `overflow-x="hidden"` and the swipe rows): two link previews whose long run of characters fell in
  their two visible lines spilled 17 pt and 60 pt past their 310 pt box (76 + 310 + 60.875 = the
  446.875 seen in R01), drawn to the screen's edge with no ellipsis. Fix: `overflow-wrap="break-word"`
  on the row's name and preview, the pinned name and the search row's name and preview. After: no
  spill in a scan of the whole list; the row ends in an ellipsis in dark, light and the largest
  text size. Screenshots with real data only in `/tmp/mx-wide-text/`.
- [ ] After a long time away, the newest message shows about 1 s before the ones between it and the
  older ones (the sync's gap, filled by the SDK). Hide the gap until it fills?
- [x] A new device's first open showed the newest message alone for about 0.35 s, then the full
  screen (demo recording, 2026-11-07, branch `fix/demo-bugs`). Cause: the early answer above, with no
  kept copy in front. Fix: the app asks `messages` with `early` only when it has a copy; without one,
  `opening(early: false)` waits for the fill, so the chat shows the loading spinner, then the full
  first screen in one frame. Core test `testAChatWithNothingKeptOpensOnItsFullFirstScreen`. Frames:
  `.exact/demo-bugs/bug1/` (in that worktree; a copy in the testflight checkout's `.exact/demo-bugs/`).
- [x] The older-messages spinner row was 40 pt and the "Start of the chat" row 36 pt, so the messages
  moved 4 pt when one replaced the other. Both now take the text line's height (the spinner over a
  hidden copy of it): 36 and 36, and 72 and 72 at the largest text size.
- [x] The demo staging's rooms list a bridge bot that never joins (the id belongs to the live bridge).
  Fixed 2026-11-07 (branch `fix/members-composer-groups`, on `fix/demo-bugs`), with evidence in that
  worktree's `.exact/members-fix/`:
  - Info page "3 members" over a list of 4: `chatInfo` subtracted every listed service member,
    `chatMembers` only joined ones. Now both leave out only a joined bot (`ChatInfo.swift`). Same drive:
    after "4 members" over 4. Core test `testTheCountAndTheListAgreeWhenTheBotIsNoMember`.
  - A bridged group with one other person counted as a DM (`fillKind`). Now `m.direct` decides first, then
    the bridge's `m.bridge` room type, read once per ambiguous room (`RoomKinds.swift`, `matrix-core/NOTES.md`,
    "A chat's kind"); the count only when the room has no bridge state. Push uses the same rule. Real account,
    read only, same drive on the old and new core: DMs 257 and Groups 75, then 256 and 76 (one bridged group
    with only the bot besides you). Core tests `testABridgedGroupWithOnePersonIsAGroup`,
    `testTheBridgedKindAndTheOneToOneRule`.
  - Seating the contact marked the group read and left "Seen by" (the invite and the join came after the
    messages). `stage-demo.py` now makes a staged room that lacks a contact again instead of seating it;
    `--redo hike` restored the badge (1) and no message status. The redone group now sits at the top of the
    inbox (it is the newest), not in its staged place; a full restage would restore the order.
- [x] On a chat's first open with no kept copy the composer appeared only with the messages (about 0.6 s
  after the push). The composer bar was inside `if threadShown`; now it is there from the push's first frame.
- [ ] The voice button in the composer still fades in only when the messages arrive: its entry animation
  starts at the next commit (Exact finding 155). Its slot is laid out from the first frame, so nothing moves.

## Daily-use report: navigation, cached chats and preview receipts (2026-11-04)

- [ ] Home and conversation lists stay fixed horizontally under left/right drags; vertical
  scrolling, row actions and navigation remain usable. Owner: Push lane.
- [ ] Opening a cached conversation renders available messages immediately, without waiting
  for unrelated network enrichment (2026-11-05: done on the Simulator in R04, above). Measure first and repeat opens; preserve unread position,
  drafts, pagination and merged-room switching. Owner: Later lane.
- [ ] Completing, cancelling and reversing interactive chat swipe-back leaves both layouts
  intact, including with the keyboard shown. Reproduce with native touches. Owner: Exact/UI lane.
- [x] Outgoing list previews replace `You:` with subtle accessible receipt symbols tied to the
  exact preview event. Prove remote seen updates without opening that chat; keep unknown,
  pending and failed states truthful. Cover merged rows and supported list surfaces. Owner: Labels lane.
  Done 2026-11-06 (branch `work/preview-receipts`), the smallest version with the pinned SDK, no fork:
  - MatrixCore `RoomSummary.lastStatus`: "sent" when the newest message is your own and on the server
    (latest event `.remote`), "seen" when another member's public read receipt (`Room.loadUserReceipt`) points
    at an event whose time is at or after it (`loadOrFetchEvent`, times cached), "" otherwise (not yours,
    sending, failed, deleted). The latest event has no id, so "at or after" compares event times.
  - Members looked at: the room's joined members but you and the bridge's service members (heroes, else the
    store's members, else the server's once a room), at most 25: in a bigger group a reader beyond them
    leaves "sent", never a "seen" without evidence. Merged chats copy their newest room's status.
  - A watch reads again, every 2 s and locally, the receipts of at most 30 chats showing "sent", and tells
    the list when one is seen (another member's receipt changes no room in the room list).
    It reads nothing while the app is in the background (the native module observes it) or the chat list is
    not the screen in front (a keyed `task` on `listOnTop` sends `listShown` to the native module each time it
    changes: a chat, Settings or the search in front). Driven: one `listShown` at launch with the list in front,
    one more when Settings opened; the list still turned sent to seen while in front. `verify ios` clean.
  - The row: an outline check (sent) or a filled check (seen) in the secondary label colour, spoken "Sent" or
    "Seen", in place of "You:"; "You:" stays when the state is unknown.
  - `testThePreviewSaysSentThenSeen` (`@test1` sends: sent; `@test2` reads: seen; their answer: none). Drive:
    `@test1` sent from outside the app, `@test2` read with `send-test-message.sh --read`: the row turned from
    sent to seen within seconds without opening the chat, dark and light (`.exact/receipts/`). `verify ios` clean.
- [x] Appearance settings: seven presets, a real native color picker with Cancel and Use Color,
  exact local fill persisted across launch, reset to default blue, and computed readable foregrounds.
  Outgoing bubbles and badges keep the chosen fill; links and controls use readable light/dark tints.
  No Matrix account-data writes. Verified with native custom white/black, cancel-after-black-draft,
  relaunch, reset, yellow, actual test-user chat/send-control captures and largest text size.
- [x] Integrate the validated Exact prominent-item tint candidate and check the combined app.
  Its bounded native appearance/Settings matrix now passes on executable `1ee10e7f`, including
  cold/mounted color, dark yellow/white, light black/reset, plain Back and cancelled/completed
  Settings edges. Product-only framework commit preparation is authorized; no app-only bridge.
  Candidate commit `40bafa7e` now contains exactly the four tested product files atop `7529006`;
  coordinator verified its diff hash. Separate test-class/hosted-routing integration is source-only.
  Follow-up `d0d66b1` is now validated: 43 bare plus three hosted passes, zero skips/failures;
  exact test diff verified. Clean integration framework checkout created at this head, excluding
  observer/reference diagnostics. Root app dependency refresh, native build and auth-free verify
  now pass at app `6a333a41` / framework `d0d66b1`: 12 native tests, light/dark checks and 14
  body-53 screens. Executable `88cdd9c2` matches the installed artifact. Saved screenshots inspected;
  no new live DISPLAY matrix or authenticated-chat acceptance claimed. Cleanup verified released.
- Independent review of the appearance commit found an omitted light incoming-bubble surface:
  normal-size links could measure 4.14:1 with a white accent. A separate follow-up adds the
  actual light/dark incoming backgrounds to tint calculation and the independent contrast sweep.
  The strengthened test failed at 4.144299 before the fix. Exact chosen outgoing fills stay unchanged.
- Coordinator integrated `dbff982` plus reviewed follow-up `01b070d7` on
  `fix/daily-chat-experience`. Final lane verification: 12/12 native tests, checks clear,
  14 body-53 screens without spill (124.7 s); Bun 9/9 with 45,145 assertions. The focused
  independent follow-up resolved the contrast finding and found no new actionable defects.
  Framework integration remains open; native incoming-link replay was not part of the review.
  Coordinator checks passed: Bun 9/9 (45,145 assertions), contract build `[]`, and diff-check.
  Functional app/core source matches the tested lane head; native verification was not rerun here.
- Appearance verification (2026-11-04): 9 Bun tests passed; 12 native authored tests passed;
  full verify clean, 14 screens at body 53 pt without spill. Numerical palette contrast is
  independent of native glass/material contrast. Some captures fell back to app pixels, so they
  establish app-render colors only. The device runner's remote color-picker AX watchdog and
  coordinate offset required its documented screenshot-input fallback; no application defect
  was inferred from those automation errors. Local proof artifacts stay gitignored.
- [ ] Coordinator reviews and integrates tested commits, checks the combined native app,
  records remaining limits and retains all Exact feedback locally.
- [ ] Chat header, bottom composer and text input use genuine translucent blur/glass so
  messages remain visible behind them while scrolling. Preserve keyboard and gesture behavior,
  readable controls and reduced-transparency fallback. Owner: Exact/UI lane.
- [ ] Reduce the oversized inbox header and use matching translucent material for inbox top
  and bottom bars. Keep accessible touch targets and largest-text layout. Owner: Push lane.

Coordination evidence: native horizontal row drags activate a chat on release; measured
horizontal scroll offsets remain zero and no node exceeds the viewport width. Exact/UI owns
the framework cancellation fix and local feedback finding 124; Push owns the shared native
reproduction bundle. No app overflow workaround is justified. Cached-opening baseline also
confirmed usable rows in 3 ms waiting until a 1,178 ms reply, plus a brief resource-reset
spinner on repeat opening. Row cancellation is validated on isolated Exact `7529006`
(77 host passes, six scene-dependent skips, native controls passed); combined app adoption
and the separate intermittent swipe-back defect remain pending. Historical cache native timing
showed an available row at 11 ms and reply at 68 ms, with correct cached content during push;
it does not establish an aligned absolute tap-to-row measurement or current-source acceptance.

Receipt SDK checkpoint: clean product `a2513d51` passed locked check and 13/13 focused host
tests. Tooling `b50927bd` passed its two helper tests and the complete official single-simulator
build. Generated Swift and a separate public-import module compile/link; a fresh explicit
simulator SDK invocation has empty compiler/linker logs. The XCTest host stopped at missing
`-L` for `MatrixRustSDK`; the isolated path correction built in 4.02 s and passed one auth-free
XCTest in 0.107 s. Generated initialization and real Rust ClientBuilder construction/destruction
ran against the matching signed/loaded SDK image. Room methods, receipt-only callbacks,
recipient eligibility, merged identity and app wiring remain unproved. Preserve the earlier
cutoff, packaging and host-link failures as historical evidence.

- Stage B compiled after a typed optional comparator correction, then its first runtime
  failed at HTTP login before SDK restore. No receipt method/callback was exercised.
  Public discovery points to `matrix.ramimaalouf.com`; the harness posted to the account
  domain. Original status/body are unavailable. A coordinator read-only Synapse query found
  zero device/access-token rows for the exact requested test-device ID, resolving cleanup
  uncertainty without login/deletion. Receipt: `/tmp/mx-preview-stage-b-runtime/coordinator-device-audit.json`.
  Correct discovery and safe diagnostics, test them, and obtain a fresh runtime handoff.
- Stage B correction now validated: injected Python 12/12, auth-free Swift endpoint 6/6,
  then real boundary 1/1 (12.440 s). Exact snapshot/readers, receipt-only callback with unchanged
  preview, cancel/isFinished/weak release and fresh live-control callback passed; distinct
  comparator pair returned -1/+1. Both own devices have logout and token-401 records.
  No independent absence claim. MatrixCore adapter/eligibility, merged source and UI tests
  remain open, as does device-slice distribution for the simulator-only SDK artifact.

- [ ] Cache lifecycle review: fix and test deferred older work after same-visit reset,
  completed-search positioning ownership, empty-budget retry, and final-page delivery ordering.
  Three corrections have focused control coverage but remain unaccepted as a complete feature.
  The SDK has no exported Swift delivery watermark;
  TimelineStart, Idle and initial listener Reset cannot prove pending ingestion was applied.
  A revision/generation plus controller/listener acknowledgement design is being assessed;
  no quiet-period workaround or production SDK change is accepted.
- Cache controls: corrected fixture packaging passes composition/TypeScript, all eight authored
  tests compile to 104 source-lined steps, and the pure web fixture bundles. Three nested
  read-after-assign warnings remain behaviorally unproved. After correcting the build's simulator
  architecture, exactly two auth-free controlled retry/exhaustion/reset/error tests passed with
  no skips. A genuine development build then passed all eight fixture tests once, with original
  inputs unchanged. Four separate placement-timer controls compiled to 118 steps: three passed,
  and replacement placement failed at the authored 801 probe because placing was already false
  before its new 902 deadline. Preserve this unchanged-production failure before fixing timer
  ownership, including same-visit replacement semantics. The driver continued later assertions
  in the failed case, so their mutation ticks do not establish absolute later send times.
  The reviewed placement-operation fix now passes all 16 controls (329 compiled steps),
  including unchanged replacement RED-to-green and four new operation/readiness cases.
  Observed authored boundaries retain the queue then send once without duplicates. Current
  producer warnings are zero; historical warnings and untested real search/navigation paths
  remain explicit. Final-page delivery and deep-unread correctness remain open.
- Prominent tint: nine corrected navigation lifecycle tests plus AppAccent 20 and BarFace 14
  passed on iOS 26.5, with no skips. The prior nil baseline failures were test setup, not
  evidence against the ownership implementation. The test-owned off-main layer read is fixed;
  QoS diagnostics are not dismissed. Bounded native DISPLAY proof is now recorded below;
  pre-26 execution remains open.
- Receipt adapter checkpoint `cbc2a5ee` is source-only/nonshipping, with 25 tests authored but
  unrun. Bounded cached membership/candidate lookup, resident scan limits and coherent evidence
  revisions require separate SDK source work; the validated artifact and production pin stay unchanged.
- Bounded state-store source passed 15 exact offline tests (Memory five, SQLite ten) on
  isolated `70280f77`; compile setup failures remain preserved. General planner/write cost
  and comparator guard coherence remain open. No high-level eligibility or app proof follows
  from these passes. Both indexes remain; the comparator's retained-guard design is not accepted.
  Writer audit also prevents claiming a coherent detached SQLite ordering snapshot: legacy/raw
  writers and deferred persistence do not establish its required revision/baseline. Keep new
  advanced/stored/custom ordering unsupported. Prepare a bounded exact-event positive-evidence
  design with state/session checks and unknown otherwise; no implementation or completeness claim.
- Native prominent candidate: cold yellow/light and mounted orange/light DISPLAY captures
  are positive. Reset after a system prompt produced a qualitative foreground mismatch;
  state/dimming cause is unproved. Three alert/normal/disabled controls passed in supported
  ExactTestHost with no skips, including presentation/dismissal and dimming restoration.
  The prior bare-host presentation failure is preserved. Public properties do not prove
  native rendered ink. Reset cyan reproduced without an observed alert through a documented
  disable/re-enable sequence. Next observation uses the existing gated diagnostic in the
  unchanged binary; no foreground fix or cause is established.
  Follow-up observer brackets recorded correct normal item foreground inputs. A UIKit-only
  reference reproduced pale blue/cyan ink without Exact projection objects, so no speculative
  foreground override is justified. R3 completes dark white, light black, readable reset,
  plain Back and visibly cancelled/completed Settings edges; prior dark yellow remains valid.
  Coordinator inspected captures and motion frames. Literal raster-white, numerical contrast,
  chat corruption and broader state/OS coverage are not claimed. Durable lane receipt: `c0f34f18`.
  The fixture-only main-thread correction passed AppAccent 20/20 without Main Thread Checker reports.

- Bounded capture host validation: `d7028a98` compiled; first exact test passed, then a runner
  formatting mismatch rejected interleaved DEBUG output. Remaining 18 tests never started.
  Correct only the matcher with offline positive/negative fixtures, preserve both raw failure
  and actual test result, then schedule the remaining selectors. No product/FFI/app readiness.
  Follow-up completed: matcher fixtures 8/8; all remaining 18 exact selectors passed once on
  the existing binary. Combined receipt proves 19 distinct passes, no failures/ignored cases
  and no rerun of the first test. Rust composition, session lifecycle and FFI remain open;
  next step is a bounded composition source plan, not further capture test repetition.
  Composition source plan passed coherence, feasibility, scope, security and adversarial review
  with no findings. Isolated Rust source implementation is authorized; build/runtime, FFI and
  native owner/install hooks remain separate gates. Review receipt is under
  `/tmp/compound-engineering-501/ce-doc-review/receipt-composition-source-r1-20261105/`.
  Implementation source review is clear at `57fac7b5`; its separate 31-selector host window
  is authorized under manifest `a3247a4d`, with no result yet. Preserve historical binaries,
  stop first failure and complete cleanup before the user's absolute deadline.
  Result: compile plus all 31 exact tests passed, no retries/ignored cases; cleanup verified.
  Managed owner, foreign transfer and actual native installation are still design/integration gates.
- Cache checkpoint `63c5d6e` depends on unfinished foundation `6cf4151`; do not cherry-pick it
  alone onto root. Sixteen fixture controls pass, but full production search/navigation harness,
  current native rebuild, delivery fence and deep unread remain pending.
  Full-root harness `cb97600` staged, but composition failed on the wrapper's declared
  `KLIPY_KEY` environment read. Producer/normalizer/browser three were not started. Correct the
  supported environment seam without modifying raw production bytes or reading real keys.
  Source-only correction may use pinned official `inlineSettings` to create the delegated test
  artifact with explicit empty synthetic configuration, exact transform provenance and a
  wrapper consistency guard. This replaces executable-byte equality, not raw-source equality.
  Review the correction before a fresh producer window; failed artifacts remain preserved.
  Correction `cb43e9f` subsequently passed 12 environment controls, staging, composition/TS,
  normal producer and actual grant normalization once. Freeze 650 inputs, receipt `76cd8545`
  and bundle `1959ec21`; retain 17 warnings. Cleanup verified at 07:09:41 UTC. The three real
  public-call-chain browser controls remain pending under a separate bounded handoff.
  First browser attempt stopped before connection/search because a harness assertion rejected
  the server's supported generation-prefixed module URL. Zero search assertions exercised,
  later cases unstarted, cleanup verified. Correct URL identity validation in source only;
  another producer/browser validation waits for a future work window.

- Cache diagnostics: paired public-API control failed on pristine `a09a33d` (23/25)
  and current code (19/25). Both server histories contain every event; receipt remains
  at the anchor. This proves the failure class exists without the new cache implementation,
  but does not rule out additional contributions. The same-binary selected-room subscription
  experiment passed 8/8, including the control. It did not reproduce the failure and proves
  neither a fix nor subscription necessity; no production subscription was added.
- Tint host regression: baseline 18/19 passed with two assertions failing; reviewed candidate
  19/19 passed without skips. Cold light native DISPLAY still showed blue for persisted yellow.
  A later malformed color-pair fixture was corrected and passed 20/20 with decoding checks;
  it is not a reproduction of the native pixel failure. The corrected gated observer then
  reproduced blue in DISPLAY while root/window/bar tint was correct brown. Traversal and
  bracketing were complete/stable; public button configuration and unique association were
  unavailable. Investigate prominent-item styling/invalidation without assuming a cache cause.
- Inbox native appearance stopped on sharp pinned content behind the clock at scroll `sy=179`.
  Material begins below the native top clearance. Largest text, Reduce Transparency, extreme
  accent and final verification remain unrun. The local decorative paint-extension capability
  has isolated schema/lowerer source, but host lifecycle proof and native validation remain open.
  Exact is now assigned the source-only owner-local resolver and lifecycle fixtures, preserving
  native wrapper behavior and authored clips. No supported app API or paint implementation claim
  follows from that assignment; consumer source stays frozen until framework proof.
  Resolver round 2 is under source review, including deferred applied-cover acknowledgement,
  empty/cancelled work and identity-equal reparenting. Nested callback/owner coverage remains
  explicit; material and solid projection have not started.
  Third review found horizontal-only scroll wrappers incorrectly selected as owners. Further
  background work is descoped from this window under the framework's three-round rule. Preserve
  the unaccepted source and vertical-owner proposal; no fourth review or consumer handoff.
- Capacity recovered externally to about 69 GiB after ENOSPC; no coordinator deletion.
  Keep test binaries/evidence and serialize fresh-capacity-checked build/runtime windows.

## Phase 0: prove the server (M0)

### T0.1 Inventory the server (read only)

**Description:** Find out what already runs on `oracle`. The playbook takes over
Docker and ports 80, 443 and 8448, so we must know what is there first.

**Acceptance criteria:**
- [x] A list of containers, services that listen on ports, and the largest disk users. (2026-10-27: `server/notes/inventory.md`.)
- [x] We know if ports 80, 443 and 8448 are free, or what uses them. (Free. Docker is installed but disabled; old n8n and Postiz images and volumes remain.)
- [x] Rami decides what stays. The decision is in the plan's decision log. (2026-10-27: keep all old Docker data; the playbook may turn Docker on and keep it on at boot.)

**Verification:**
- [x] The containers, the listening ports and the disk use, saved in `server/notes/inventory.md`. (The Docker daemon is stopped, so the old images and volumes were read from `/var/lib/docker` without starting it.)

**Dependencies:** None
**Files:** `server/notes/inventory.md`
**Scope:** XS

### T0.2 Choose the Matrix domain (Rami)

**Description:** Choose the base domain. User IDs become `@<user>:<base domain>`.
The server lives at `matrix.<base domain>`. This cannot change after install.

**Acceptance criteria:**
- [x] Base domain chosen (Q1). (2026-10-27, Rami: `ramimaalouf.com`. User IDs `@name:ramimaalouf.com`; Synapse at `matrix.ramimaalouf.com`.)
- [x] We know if the base domain already hosts a website, and how it serves `/.well-known/matrix/server`. (2026-10-27: an Astro site on Vercel, repo `~/Documents/code/web/portfolio`. Static files in `public/.well-known/matrix/`, with `Content-Type` and CORS headers in `vercel.json`: branch `matrix-well-known`, commit `80e243a`, not pushed. `ramimaalouf.com` answers 301 to `www`; Synapse and matrix-rust-sdk follow it.)
- [x] Recorded in the decision log.

**Dependencies:** None
**Scope:** XS (a decision)

### T0.3 Set up the playbook on the Mac

**Description:** Install Ansible (and `just`) on the Mac. Clone the playbook at a
pinned commit. Write our inventory for `oracle`, with Synapse as the homeserver
and no bridges yet.

**Acceptance criteria:**
- [x] `ansible --version` is a version that the playbook's `docs/ansible.md` supports. (2026-10-27: Ansible 14.5.0, ansible-core 2.21.5, with `uv tool`. The docs ask for ansible-core 2.15.1 or newer.)
- [x] `ansible -i inventory/hosts all -m ping` answers `pong` from the server. (`ansible -i server/inventory/hosts all -m ping`.)
- [x] `vars.yml` and other secrets are gitignored. A redacted example is in git. (`vars.yml` holds only the two secrets; `server/setup.sh` writes it from the Keychain, service `multiplexer-server`. The settings are in `config.yml`, in git. Example: `server/vars.example.yml`.)

**Verification:**
- [x] The ping command above.
- [x] `git status` shows no secret files.

**Found on the way:**
- The playbook has no release tags. `server/setup.sh` pins commit `e3929968b8` (master on 2026-10-27) and fetches only that commit: a full clone stalled at 25 MB.
- `just` is not needed: `setup.sh` calls `ansible-galaxy` for the roles, and `playbook.sh` runs `ansible-playbook`.
- The inventory reaches the server as `ansible_host=oracle`, so the SSH key path stays in `~/.ssh/config`.

**Dependencies:** T0.2
**Files:** `.gitignore`, `server/README.md`, `server/setup.sh`, `server/playbook.sh`, `server/inventory/hosts`, `server/inventory/host_vars/matrix.ramimaalouf.com/config.yml`, `.../vars.yml` (ignored), `server/vars.example.yml`
**Scope:** S

### T0.4 DNS and firewall

**Description:** Point `matrix.<domain>` at the server. Open the ports in Oracle's
security list and on the server.

**Acceptance criteria:**
- [x] `dig +short matrix.<domain>` returns the server's public IP. (2026-10-27: Rami added Cloudflare `A matrix -> 192.18.154.172`, DNS only. 1.1.1.1, 8.8.8.8 and Cloudflare's name server return it.)
- [x] From the Mac, TCP ports 80, 443 and 8448 reach the server. (2026-10-27: Rami added TCP 8448, UDP 443 and UDP 8448 to the security list; all three TCP ports connect. UDP is not tested from the Mac.)
- [x] The base domain can serve `/.well-known/matrix/server` (the choice from T0.2). (2026-10-27: live. `ramimaalouf.com` answers 301 to `www`, which serves `server` and `client` as JSON with CORS, equal to the server's own files. The website's `main` is at `f32aad4`.)

**Verification:**
- [x] On the Mac, `nc -vz matrix.<domain> <port>`. "Connection refused" proves that the packet reached the host (nothing listens yet), so no listener on the server is needed. A timeout means the security list drops it.

**Found on the way:**
- The host firewall blocks nothing, so the server needs no change (details: `server/README.md`, Network). `/etc/iptables/rules.v4` is not loaded: `iptables-persistent` was removed on 2025-08-11.
- The website could not deploy at all: Vercel no longer builds Node 20 (`engines` in `package.json`), and the site's `@astrojs/vercel` 7 (the last for Astro 4) writes the runtime `nodejs18.x`, which Vercel refuses, for any other Node. Fixed on the website (`c35cb89`, `f32aad4`): Node 24, and `scripts/fix-vercel-runtime.mjs` sets the function's runtime after `astro build`. A preview deploy was checked first (same status codes and pages as live). The proper fix later: Astro 5 or newer with a newer adapter. The first push (`80e243a`) bypassed the repo's rule "Missing successful active Preview deployment".

**Dependencies:** T0.1, T0.2
**Files:** `server/README.md` (record the Oracle security list rules)
**Scope:** S

### T0.5 Install Synapse only

**Description:** The first playbook run, with no bridges. Prove that Synapse runs
on aarch64 and that Element X can use it.

**Acceptance criteria:**
- [x] `--tags=self-check` is all green. (2026-10-27: `ok=36 failed=0`: the client API, the federation API on 8448, and the well-known files on both names. matrix.org's federation tester: `FederationOK: True`, found through the website's 301.)
- [x] The administrator exists (`--tags=register-user`). Element X on my iPhone signs in and sends a message to a test room. (2026-10-27: the real account exists, admin. Also `@test1` and `@test2` for the app. Rami signed in with Element Web and exchanged encrypted messages with the real federation account in a new room, both ways, over federation (the server's database shows both `m.room.encrypted` events, 22:17 UTC). Element X on the iPhone signed in, was verified, and sent an encrypted message at 22:31:54 UTC from its session `URUJZPGGRL` (in the server's database).)
- [x] We note which images were pulled for arm64 and which were built on the server. (All 7 pulled for arm64, none built: `server/notes/install.md`.)

**Verification:**
- [x] The self-check output and an Element X screenshot. (The self-check output is above. No screenshot: the server's database shows the Element X session's message instead.)
- [x] `free -h` and `sudo docker stats --no-stream` after one hour, saved in `server/notes/`. (2026-10-27: 1.8 GiB used, Synapse 126 MiB, Postgres 218 MiB, load 0.08: `server/notes/install.md`.)

**Found on the way:**
- 2026-10-27: Rami signed in with Element Web (app.element.io, Firefox) by entering `www.ramimaalouf.com`. With `ramimaalouf.com` it said "Homeserver URL does not appear to be a valid Matrix homeserver": the 301 to `www` has no CORS header (checked with curl). Element X and our app are not affected.
- Registration leaves one unused session per user (the real account `LCCCMXGHUT`, `@test1` `GSZAMCIGYJ`, `@test2` `LZOEOUBRAB`), each with a live token that nobody holds. With Rami's yes, `server/remove-unused-sessions.py` signed out the two test ones; `register-user.sh` now runs it after each registration. Rami signs out his own in Element Web.

**First run:** 2026-10-27, `ok=195 changed=58 failed=0`. Synapse answers at `https://matrix.ramimaalouf.com` with a Let's Encrypt certificate, and password sign-in works.

**Before the first run:** Rami's explicit yes to the domain (the server name can never change).
The install also replaces `/etc/apt/sources.list.d/docker.list` with an equal `docker.sources`
(the playbook's Docker role), and turns Docker on at boot. (2026-10-27: Rami said yes to both.)

**Dependencies:** T0.3, T0.4
**Files:** `server/inventory/host_vars/.../config.yml`, `server/register-user.sh`, `server/notes/install.md`
**Scope:** S

### T0.6 Add the WhatsApp bridge

**Description:** Turn on mautrix-whatsapp with double puppeting. Link my
WhatsApp account. Messages must flow in both directions.

**Acceptance criteria:**
- [x] `matrix_bridge_mautrix_whatsapp_enabled: true` and Appservice Double Puppet are on. Self-check is green. (2026-10-27: install `ok=218 changed=15 failed=0`; mautrix-whatsapp `v0.2610.0`, arm64 image pulled, nothing built; Synapse loads both registrations; `@whatsappbot:ramimaalouf.com` exists; self-check `ok=36 failed=0`. Bridged rooms are not end-to-end encrypted: the playbook's default.)
- [x] `login qr` to `@whatsappbot:<base domain>` links my WhatsApp. (2026-10-27: linked; the bridge holds 1 login and made rooms for Rami's chats, with history. Details: `server/notes/install.md`.)
- [x] A WhatsApp message sent to me shows in Element X. My reply from Element X arrives in WhatsApp. (2026-10-27: Rami confirmed both directions and double puppeting. The server shows 2 messages from the real account in bridged rooms in that hour; 265 of 267 chats have rooms; load back to 0.06 after the history sync.)

**Verification:**
- [x] A manual test with a second person or a second phone. Screenshots of both sides. (Rami's own test; no screenshots kept here.)

**Dependencies:** T0.5, Q3
**Files:** `vars.yml`, `server/notes/install.md`
**Scope:** S

### Checkpoint M0: server proof

Run it after 48 hours of use. (2026-10-28, Rami: closed early, without the 48-hour wait. He uses WhatsApp through the server daily, so he sees a disconnect himself; the bridge also warns in its bot chat after 12 days without the phone.)

- [x] Messages flow in both directions. No bridge disconnects in 48 hours. (Both directions and double puppeting work, T0.6. No 48-hour watch, see above.)
- [x] Memory and CPU use noted. Compare them with Oracle's 20% reclaim rule. (Idle: 1.8 GiB of 23 GiB, load 0.06. History sync: 2.4 GiB, load 2.35. Below 20%, but the account is Pay As You Go, so idle reclaim should not apply. Open: the cost of 4 OCPUs and 24 GB, Q5; 2 OCPUs and 12 GB would be enough.)
- [x] PostgreSQL backup method chosen. (The playbook's `postgres-backup`: a daily dump of each database on the server, 7 daily and 2 weekly kept, no monthly; first dump 42 MB, checked intact. An off-server copy is a later step, for Rami's yes. `server/README.md`, Backups.)
- [x] Rami reviews. Decision: continue to Phase 1, or change the server plan. (Rami: check M0 off. The server plan stays.)
- [x] Update **Status** and the **Decision log** in `plan.md`.

**Recheck, 2026-11-03** (read only; the window is 2026-10-27 23:00 to 2026-11-03 19:50 UTC, 7 days;
branch `server/m0-checkpoint`). Rami's decision of 2026-10-28 stands; nothing below changes it.
- **Both directions.** WhatsApp to Matrix: 1,900 messages from WhatsApp contacts from 2026-10-28
  on; 99.6% arrived within 10 s of their WhatsApp time (median 0.7 to 0.9 s each day; Synapse's
  `received_ts` minus `origin_server_ts`). 7 arrived more than 5 minutes late, each one alone, not
  in a batch as after a reconnect; their cause is not known. Matrix to WhatsApp: 6 messages sent
  from a Matrix client in WhatsApp rooms (4 on 10-28 with a photo; on 11-03 the app's GIF at
  18:13 UTC and its Send Later message at 18:14 UTC). Each has a WhatsApp message id in the
  bridge's database within 2 s.
- **Disconnects.** No logout: the bridge's WhatsApp login dates from 2026-10-27 22:42 UTC, and the
  bot sent no message or notice in the window (only room setup events). The bridge's warn-level
  log is in journald (`sudo journalctl -u matrix-mautrix-whatsapp`; `docker logs` has nothing):
  24 websocket drops ("failed to read frame header: EOF", once "connection reset by peer"); 10 of
  them came with a "503 stream error" from WhatsApp's server in the same minute ("assuming
  automatic reconnect will handle it").
  The reconnect logs at info, so it is not in the log, but no drop shows as a gap: the 8 longest
  pauses between incoming messages (2.2 to 3.4 h) are in the night, Eastern time, except one
  (11-02, 07:30 to 09:50). The bridge restarted 5 times, each in a playbook run (10-28 backup,
  10-31 twice for Instagram, 11-02 LinkedIn, 11-03 delayed events), 5 to 15 s each; systemd
  counts no crash (`NRestarts=0`).
- **Memory and CPU** (sysstat, 977 ten-minute samples, 10-28 to 11-03): CPU p95 4.0%, median
  0.9%; memory used p95 14%, max 23%; network p95 40 kB/s (max 12 MB/s). Now: the Matrix
  containers use about 1.6 GiB (PostgreSQL 933 MiB, Synapse 360 MiB, WhatsApp bridge 96 MiB),
  load 0.2. The only peaks (94 to 99% CPU, 11-02 20:20 to 20:50 and 22:40 to 22:50 UTC) were all
  "nice" time; the Matrix containers run at nice 0, while two other services on this machine run
  niced: `flowback-engine` (nice 10, 1.6 GB) and Syncthing (nice 11). Disk: 62 of 96 GB (Docker
  22 GB, media 1.6 GB, PostgreSQL 1.1 GB, backups 379 MB).
- **Oracle's rule** (its page, read 2026-11-03): an *Always Free* instance is idle when, over 7
  days, CPU p95, network and memory (A1 shapes) are all below 20%. Ours meets all three. The page
  does not say whether the rule applies to a Pay As You Go account; the plan's reading (it does
  not) is still not confirmed (Q5).
- **Backup** (chosen 2026-10-28, local, no cost): the playbook's `postgres-backup` runs: 7 daily
  and 2 weekly dumps of the 4 databases (Synapse 50 MB gzip on 11-03). The 11-03 dumps pass
  `gzip -t` and end with "dump complete"; the Synapse dump has 174 tables. Limits: the dumps are
  on the server's only disk, and they hold no media. If Oracle reclaims the instance, they go
  with it.
- **For Rami (questions, nothing applied):** (1) an off-server copy, at no cost: a daily pull of
  the newest dumps (about 55 MB) to the Mac over `ssh oracle`, with or without the media (1.6
  GB). The dumps hold the WhatsApp, Instagram and LinkedIn sessions, so the copy stays out of git
  and synced folders. (2) The Instagram bridge still logs at debug (274 debug lines in the last
  hour, with chat data); `config.yml` says to delete that line after the login. Deleting it
  restarts the bridges for about 10 s. (3) The two unused Instagram images and Docker's build
  cache (a deletion: `server/notes/install.md`, 2026-10-31).
- **Rami's answers (2026-11-03): "do whatever you think is best".** Applied the same day
  (`server/notes/install.md`, 2026-11-03): (1) a daily pull to the Mac with the media and
  Synapse's signing key (`server/pull-backup.sh`, launchd at 21:30, `~/Backups/multiplexer-server`;
  first pull 1.9 GB, file counts equal to the server's); (2) the Instagram debug line deleted
  through the playbook (0 debug lines after); (3) the two images and our build's cache deleted
  by hand (1.17 GB), because the playbook's prune tools would also delete other projects'
  stopped containers; the other project's Caddy cache stays.

## Phase 1: first own screen (M1)

### T1.1 Create the Exact app

**Description:** Make the app with its final name and bundle id. Read
`exact2/docs/start-here.md` first.

**Acceptance criteria:**
- [x] `bun <exact2>/scripts/exact.mjs new apps/multiplexer --name Multiplexer --bundle-id com.ramimaalouf.multiplexer` is done.
- [x] `bun exact.mjs ios --prebuild` finishes. The empty app opens in the iOS Simulator. (2026-10-27: built and installed on the iPhone 17 Pro Simulator in about 2 minutes.)
- [x] `bun exact.mjs feedback status` has run, and the diary follows its answer. (Answer: `ask`. The diary is in `apps/multiplexer/.exact/diary/`. Nothing is sent without Rami's yes.)

**Verification:**
- [x] `bun exact.mjs agent ios "screenshot .exact/first.png"` shows the app. (2026-11-03: the sign-in screen, 402×874.)

**Dependencies:** None (Q2 answered)
**Files:** `apps/multiplexer/` (generated)
**Scope:** S

### T1.2 Spike: call matrix-rust-sdk from an Exact native module

**Description:** The biggest client unknown. Prove that an Exact iOS app can
link `MatrixRustSDK` (Swift bindings and the `MatrixSDKFFI` XCFramework) and
call it. No network and no UI design. Try A first, then B.

- **A:** put `MatrixSDKFFI.xcframework` and the SDK's Swift binding files in `modules/apple/`.
- **B:** build our own `MatrixCore.xcframework` that contains everything, and put it in `modules/apple/`.

**Acceptance criteria:**
- [x] In the iOS Simulator, the app shows text that a matrix-rust-sdk call returned. (2026-10-27: `sdkGitSha()` shows `14a0ada4fc`. Approach A worked.)
- [x] `matrix-core/NOTES.md` explains how it links: which files, how we build them, and the deployment target (the SDK needs iOS 16).
- [x] If neither A nor B works after 3 rounds: write down the blocker and stop for a decision (an Exact change, or Expo). (Not needed: A worked after one fix, copies instead of symlinks.)

**Verification:**
- [x] An `agent ios` screenshot with the SDK's text, in light and dark mode (`apps/multiplexer/.exact/t1.2-sdk*.png`, not in git).

**Dependencies:** T1.1
**Files:** `apps/multiplexer/modules/apple/*`, `matrix-core/NOTES.md`
**Scope:** M

### T1.3 MatrixCore: sign in, rooms, messages

**Description:** A Swift package in `matrix-core/` that depends on a pinned
`matrix-rust-components-swift`. Its public API uses plain types only:
`signIn(homeserver, user, password)`, `restoreSession()`, `rooms()`,
`messages(roomId, limit)`.

**Acceptance criteria:**
- [x] An XCTest in the iOS Simulator signs in to the practice account on matrix.org (D8) and lists its rooms. (2026-10-27: `scripts/test-matrix-core.sh`, 1 passed in 8.7 s. One device sends; a second device with an empty store sees the room and reads the message from the server. Both devices sign out.)
- [x] After T0.6: the same test against our server lists the WhatsApp chat. (2026-11-03: `scripts/test-matrix-core.sh` runs
  against our server as `@test1`/`@test2` by default; a read-only drive as the real account listed his 185 rooms, WhatsApp ones
  with the network `whatsapp`, and a GIF reached WhatsApp through the bridge.)
- [x] It returns the last 20 messages of a room, in order, with sender, text and time. (The test checks the newest message and that it is our own.)
- [x] No matrix-rust-sdk type is in MatrixCore's public API. (Public types: `MatrixAccount`, `SavedSession`, `RoomSummary`, `Message`, `MatrixCoreError`. The same files compile in the Exact app.)

**Verification:**
- [x] `xcodebuild test` on an iOS Simulator destination passes. (2026-11-03: the whole suite, 52 tests, 1 skipped.)

**Dependencies:** T1.2, the practice account (D8). The WhatsApp check needs T0.6.
**Files:** `matrix-core/Package.swift`, `matrix-core/Sources/MatrixCore/*.swift`, `matrix-core/Tests/*`
**Scope:** M

### T1.4 Sign-in screen

**Description:** The first real screen. It connects MatrixCore to the app through
the native module.

**Acceptance criteria:**
- [x] I enter the homeserver, user name and password. Success opens the room list. (2026-10-27: the practice account on matrix.org shows its 2 rooms.)
- [x] A wrong password shows an alert with the reason. (Also an unknown server, a server without sliding sync, and too many tries. `SignInError` in MatrixCore names the reason; `app.ts` says it.)
- [x] The session survives a relaunch. The token is in the Keychain, not in plain files. (A new launch opens on the room list. No file in the app's container has a `syt_` token.)
- [x] Added: Sign Out, after a confirmation. It removes the device from the server, the Keychain item and the store folder.

**Verification:**
- [x] An `app.test.contract` test for the error state. (3 tests: Sign In waits for all fields; an unknown server; a wrong password. `verify ios` is clean.)
- [x] A manual sign-in on the Simulator against the practice account on matrix.org (D8).
- [x] After T0.6: the same sign-in against our server. (2026-10-27, T2.10.)

**Dependencies:** T1.3
**Files:** `app.contract`, `app.ts`, `modules/apple/Matrix.swift`
**Scope:** M

### T1.5 Room list and read-only chat

**Description:** The room list, newest first, and a chat screen that uses the
`chat-thread` recipe. Read only.

**Acceptance criteria:**
- [x] The room list shows each room's name and last message, newest first. (2026-10-27: a plain list as in Messages: the name, the time in Mail's format, and a 2-line preview: "You: …" for own messages, "Name: …" in a group.)
- [x] A tap opens the chat. It shows the last 20 messages, opened at the newest one. (The test room with 29 messages shows "Fill 5 of 24" to "Fill 24 of 24", in order, scrolled to the newest. A time header shows after a gap of more than an hour; a group shows sender names.)
- [x] `bun exact.mjs verify ios` is clean.

**Verification:**
- [x] Screenshots in light mode, dark mode and the largest text size, reviewed by eye (`apps/multiplexer/.exact/t1.5-*.png`, not in git). The largest size first drew the time over the room name; the row now wraps.

**Found on the way:**
- `TimelineItems.settle()` could return before the diffs of a pagination arrived, so a chat sometimes showed 1 message, not 5 (1 of 3 launches). It now waits at least 0.5 s from the call (5 of 5 launches correct).
- The authored tests cannot sign in (no password in git), so the room list and the chat are checked by drives, not by `app.test.contract`.

**Dependencies:** T1.4
**Files:** `app.contract`, `app.ts`, `modules/apple/Matrix.swift`
**Scope:** M

### Checkpoint M1: first own screen

- [x] I can read my WhatsApp chat in our app on the Simulator. (2026-10-27, T2.10: read only, with Rami's OK.)
- [x] Framework decision: continue with Exact, or move to Expo with the same MatrixCore. Record why. (2026-10-27, Rami: Exact. See the decision log.)
- [x] Rami reviews. (2026-10-27)
- [x] Write Phase 2 in detail here, with what we learned.

## Phase 2: daily reading and sending (M2)

### Current navigation and material follow-up (2026-11-04, Exact lane)

- [ ] Reproduce intermittent interactive Back layout corruption with keyboard
  hidden/visible, completion, cancellation, reversal and repeated open/close.
  First native cancelled/reversed and completed swipes were clean; screenshots
  and recording are in `.exact/swipe-back/`. This is not yet a reproduced defect.
- [x] Fix horizontal list-row drag activating its link on lift (local Exact
  finding 124). Push's native controls rule out overflow: left/right row drags
  navigate, gap drags do not, and vertical drags scroll without navigating.
  Isolated `RowCellsIOSTests` regression covers left/right/reversal and a later
  small-movement tap. Baseline runtime failed as expected: three drags activated
  the row three times. Isolated row-only cancellation passed focused host tests:
  77 passed, six scene-dependent skips, zero failures. Partial native replay passed
  both row-pan directions, vertical scroll, tap, reply/cancel and one keyboard-visible
  edge Back. Named-store retry proved reversal with zero pushes, 2 pt tap with one push, and
  native menu-button drag-out/back. Prior attempts remain invalid and preserved.
  Framework commit `7529006ab992ff021f790291fedd05b189250e81` is isolated in
  `exact2-navigation`; normal exact2 is unchanged.
  Preserve ordinary button tracking, row actions,
  swipe-to-reply and edge Back. Native Sign Out cleared the session, size/appearance
  restored, own simulator stopped and owned lock released. Server device identity
  was not captured; no server absence claim.
- [ ] After navigation proof, separately replace chat bar/composer opaque backing
  with native material, inspect light/dark scrolling, keyboard, largest text and
  reduced transparency. Preserve unread positioning and Appearance palette props.
  Inbox owner controls home-only header/list composition and compact inbox bars.

Evidence/builds: `/tmp/mx-navigation-tests-build.log` passed;
`/tmp/mx-navigation-framework-build.log` built and signed the baseline framework
consumer with `--no-install`. No simulator was booted for these builds. Worktree
`multiplexer-older` is explicit on commands; T3's detached `work-exact-gaps`
binding is unchanged. No auth lock is held. All feedback stays local.

Written at the M1 checkpoint (2026-10-27). The client work runs on the practice account
until the server is ready (D8). What we learned in Phase 1:

- Exact's `clock data` waits for slow native replies, so drives and tests need no waits.
- The authored tests cannot sign in (no password in git). Screens behind sign-in are
  checked by drives that type the password from the Keychain (`AGENTS.md`).
- `verify ios` resets the agent's data but not the Keychain. The module then drops the
  session, and its device stays on the server.
- Each Swift edit takes 30 to 40 s to build. Batch Swift edits; iterate on `app.contract`
  and `app.ts` (seconds).
- The SDK delivers timeline changes on its own task. Read them only after they settle.

### T2.1 Sign out a stale session on the server

**Description:** When the Keychain has a session but its store folder is gone (a
reinstall, or `verify ios`), sign that device out on the server before the app forgets
it. Use a temporary store folder for the sign-out, then delete it.

**Acceptance criteria:**
- [x] After a drive signs in and `verify ios` runs, the next launch is signed out, and the account's device list does not keep the old device. (2026-10-27: device `KZqwpyN8n8` gone after `verify ios`.)
- [x] If the server cannot be reached, the app still opens signed out. It does not wait more than 10 s. (The app does not wait at all: the session moves to a second Keychain slot, `sign-out`, and a background task signs it out. If the server cannot be reached, the next launch tries again. Sign Out uses the same slot when the server cannot be reached.)

**Verification:**
- [x] `scripts/list-test-devices.sh` lists the account's devices (the SDK has no call for it, so it uses the HTTP API). A drive signs in, `verify ios` runs, a drive launches; the drive's device is gone.
- [x] MatrixCore test `testSignOutOnServerWithoutTheStore`: the old token is refused 0.1 to 0.9 s after the sign-out (matrix.org drops it within a second, not at once); an unreachable server returns false.

**Found on the way:**
- matrix.org signs in through its account service (`account.matrix.org`), so the HTTP API refuses device deletion (`M_UNRECOGNIZED`). The older leftover device `B7E9i45YI2` must be removed by hand, in Element or at account.matrix.org.
- A failed `xcodebuild test` waited 10 minutes for `simctl diagnose`. `scripts/test-matrix-core.sh` now passes `-collect-test-diagnostics never`.

**Dependencies:** None
**Files:** `matrix-core/Sources/MatrixCore/*.swift`, `modules/apple/Matrix.swift`
**Scope:** S

### T2.2 Live updates

**Description:** The biggest unknown of Phase 2. MatrixCore keeps the sync running and
tells the app when the room list or the open chat changes. The module calls
`context.changed("rooms")` and `context.changed("thread")`; `app.ts` calls `native.watch`
for each. The open chat keeps one live timeline, so a change costs no new pagination.

**Acceptance criteria:**
- [x] A message that another device sends shows in the open chat within 3 s, with no pull to refresh. (2026-10-27: 1 to 2 s in the app; the MatrixCore test sees it within 1.4 s.)
- [x] The same message moves its room to the top of the list and updates the preview and the time. (The preview and the time update. The list sorts by the last message's time; the test room was already at the top, so a move was not seen.)
- [x] Scrolled up in a long chat, a new message does not move what I read. (`tree --ax` frames are the same before and after.)
- [x] Opening a chat a second time does not page back again (the timeline is kept). (The MatrixCore test: a second `messages()` returns in under 0.3 s.)

**Verification:**
- [x] A drive opens the test room while `scripts/send-test-message.sh` sends from another device. `clock until state thread.messages.20.body == "…"` sees the new message.
- [x] Screenshots before and after (`apps/multiplexer/.exact/t2.2-*.png`, not in git).

**Found on the way:**
- The chat showed only the last 20 messages, so each new message pushed the oldest one out, and the rows the reader saw moved up. Now a chat keeps every message from the first one it showed at open.
- The room list listener needs `setFilter(kind: .joined)` on its controller before it reports changes.

**Dependencies:** T2.1
**Files:** `matrix-core/Sources/MatrixCore/*.swift`, `modules/apple/Matrix.swift`, `app.ts`, `app.contract`
**Scope:** M

### T2.3 Send text

**Description:** The composer from the `chat-thread` recipe. A sent message shows at
once (the SDK's local echo), then shows as delivered. A failure shows "Not Delivered"
and a way to try again.

**Acceptance criteria:**
- [x] I type and tap Send. The message shows at once and the composer clears. The keyboard stays up. (2026-10-27: dimmed while sending, sent in about 1 s; the caret stays in the composer.)
- [x] Another device receives it. (A separate device read "Composer check 160246" from the server.)
- [ ] With the network off, the message shows "Not Delivered". Try Again sends it when the network is back. (Partly: "Not Delivered", Try Again and Delete work with a message the server refuses (over the 65,536-byte limit). The Simulator shares the Mac's network, so the offline case waits for T2.7, in airplane mode.)
- [x] Added: Delete on a failed message. The sdk keeps a refused message in its queue across launches, so without Delete it stays forever.

**Verification:**
- [x] MatrixCore test `testASentMessageShowsAtOnceThenSentAndARefusedOneFails`: sending, then sent under the same id; a refused message fails; retry and discard.
- [x] A drive sends from the composer; another device reads it back. A drive shows the failed state, Try Again and Delete.
- [x] `check` is clean on the chat in light, dark and at the largest text size (after the composer's field was made 44 points tall).

**Dependencies:** T2.2
**Files:** `matrix-core/`, `modules/apple/Matrix.swift`, `app.ts`, `app.contract`
**Scope:** M

### T2.4 Unread counts and read markers

**Description:** The room list shows how many messages I have not read. Opening a chat
marks it read on the server, so Element and my other devices agree.

**Acceptance criteria:**
- [x] A message from another person (`@test2` to `@test1`) shows a count on its room, and the room title is bold. (2026-10-27: a "1" badge, a bold name and an accent-coloured time; the count is the sdk's `numUnreadMessages`.)
- [x] Opening the chat clears the count here, and the read receipt reaches the server (another client of `@test1` shows the room read). (The MatrixCore test signs in a second `@test1` device, which sees 0.)
- [x] Never sent from a test on the real account: with double puppeting, a read receipt in a bridged room also marks the chat read in WhatsApp. (In a drive, the module sends receipts only for a user whose id starts with `@test`.)

**Verification:**
- [x] A MatrixCore test with `@test1` and `@test2` on our server. (`testUnreadMessagesCountUntilRead`,
  `testMarkedUnreadClearsOnReadAndAMutedChatStillCountsMentions`, `testANewLineFurtherBackThanTheChatLoads`.)
- [x] A drive with a send from another person, before and after opening the chat. (2026-11-03, B15: 30 messages
  from `@test2`; the count at open, while scrolling, and 0 once the newest message is in view.)

**Dependencies:** T2.2, the test users (done in T0.5)
**Scope:** S

### T2.5 Show images

**Description:** A photo message shows as a thumbnail in its bubble. MatrixCore downloads
the thumbnail into the app's cache; the view shows the file. A tap opens it full screen.

**Acceptance criteria:**
- [x] A photo sent from another client (later, from WhatsApp) shows as a thumbnail with the right aspect ratio. (2026-10-27: photos sent through the client-server API, 1200×800, 800×1200 and 600×900, show at their ratio in a box at most 15 rem wide and 18 rem tall; the box keeps its shape while the thumbnail downloads; a caption shows as a bubble below.)
- [x] The room list preview says "Photo".
- [x] A tap shows the full image; Back returns to the chat. (A full-screen viewer that zooms out of the thumbnail, with the sender and the time in its bar; the full picture replaces the thumbnail when it is here.)

**Verification:**
- [x] MatrixCore test `testAPhotoMessageHasItsSizeAndDownloads`: the size and caption; the thumbnail and the full picture decode, at the right size and ratio; a second call downloads nothing.
- [x] `check` is clean on the chat and the viewer in light, dark and at the largest text size.

**Found on the way:**
- A test that failed before its last line left its device on the account. Every test sign-in now signs out in a teardown, even when the test fails (checked with a forced early stop: no device left).

**Dependencies:** T2.2
**Scope:** M

### T2.6 Encryption

**Description:** Decide, then build, what encryption we need. Bridged rooms are not
encrypted unless the bridge's end-to-bridge encryption is on (decide in Phase 0). Rooms
with other Matrix users usually are.

**Acceptance criteria:**
- [ ] A decision in the log: end-to-bridge encryption on or off, and why. (Waits for T0.6.)
  Proposed 2026-11-03 (Rami decides): keep it **off**, as it is now (`matrix_bridges_encryption_enabled: false`).
  Why: the bridge runs on the same server and must read every message to pass it to WhatsApp, so its keys sit
  on the same disk as the database: a breach of the server reads the chats either way. On, it would cost: Send
  Later refuses encrypted chats (delayed events wait on the server unencrypted; `testAnEncryptedChatHasNoSendLater`),
  the push extension would have to decrypt each message within its memory limit, and a new device would show
  older bridged messages as "Waiting for this message" until it has the recovery key. Chats with other Matrix
  people stay end-to-end encrypted, and the recovery key (below) now opens their older messages.
- [x] In an encrypted room, messages sent after this device signed in show as text. (2026-10-27: the room "Multiplexer encrypted test", made by MatrixCore; another device's message shows as text at once; a message sent from the app is encrypted and shows as text.)
- [x] Added: a message this device has no key for shows as "Waiting for this message", not nothing. Before, MatrixCore dropped it from the chat.
- [x] Older messages show after I enter the recovery key (key backup). (2026-11-03: Settings, Encryption: Off, On, or
  Needs Your Key with a field and Unlock Older Messages; a wrong key is named. MatrixCore `recover`, and the SDK now
  fetches a missing key from the backup (`afterDecryptionFailure`). Test `testAnOlderEncryptedMessageShowsAfterTheRecoveryKey`
  as `@test1`, which resets recovery through the server's API; drives in light and dark: `apps/multiplexer/.exact/recovery/`.) (Waits for T0.5: the practice account has no recovery, and turning it on would add an encryption identity to an account Rami also uses in Element. Test it with a test user on our own server.)

**Found on the way:**
- A room whose newest message this device cannot read has no preview and no time in the chat list, so it sorts last.

**Dependencies:** T2.2, T0.6 (for the bridge decision)
**Scope:** M

### T2.7 Run on my iPhone

2026-11-05 delivery: current integrated `7ae795e` / Exact `d0d66b1` installed as a signed
development build on the paired iPhone 16 Pro. Signature, arm64, profile device/expiry and
post-install inventory checked; no app launch/account/UI test. The optimized release attempt
failed at Swift-package module-roster qualification and is not claimed passed. Receipt:
`tasks/evidence/iphone-build-20261105.json`; local Exact finding 126 records the blocker.

**Description:** Build, sign and install on Rami's physical iPhone. Check the Keychain,
the build size and the start time on a real device.

**Acceptance criteria:**
- [x] `bun exact.mjs ios --device --run` installs and opens the app on my iPhone. (2026-10-27: `--device --phone 00008140-0002155C01F3001C`, signed with the team wildcard development profile `3V2UU7RRK9.*`; the first build 1.5 min. It needed the Rust target `aarch64-apple-ios` for toolchain 1.97.0, now installed. One install failed when the Wi-Fi connection to the phone dropped; the next worked.)
- [x] Sign in, relaunch, chats and sending work as on the Simulator. (A drive on the phone as `@test1`: sign-in, the chat list with pictures, a relaunch that opens signed in, a message sent and read back from the server; signed out after.)
- [ ] The offline case from T2.3: airplane mode, "Not Delivered", then Try Again sends it. (Needs Rami's hands.)

**Facts (2026-10-27):** Q4 answered: team `3V2UU7RRK9` ("Rami Maalouf"; the Mac's one
signing certificate, "Apple Development: Rami Maalouf", belongs to it). The phone: "Rami
Maalouf's iPhone", iPhone 16 Pro, UDID `00008140-0002155C01F3001C`, paired. The App ID
`com.ramimaalouf.multiplexer` may need registering, and the phone needs Developer Mode.

**Dependencies:** Q4 (answered).
**Also check here:** T2.3's offline case (airplane mode: "Not Delivered", then Try Again sends it).
**Scope:** S

### T2.8 Load older messages

**Description:** Added at the end of T2.5: a chat showed only its last 20 messages, with
no way to read older ones. Scrolling up loads 20 more each time, up to the room's first
message, and keeps the reader's place.

**Acceptance criteria:**
- [x] Scrolling up near the top of a chat loads 20 older messages. (2026-10-27: the count goes from 20 to 40.)
- [x] The rows I read do not move when older ones are added above. (`tree --ax`: 9 visible rows at the same place before and after.)
- [x] At the room's first message, loading stops. (The test room's 58 messages, from "Multiplexer test 48643855…".)
- [x] A sign that older messages are loading, and that the chat has reached its start. (2026-11-03: a row above the oldest
  loaded message, `OlderLine`: a small spinner while older ones load, then "Start of the chat" in the footnote's grey. It is
  one more row of the transcript's list, `[Message(f, id="~older")].concat(thread.messages)`, so `reachstart` still sees the
  top; Exact finding 20, PR #1411. As `@test1` in "Multiplexer search test history": 20 messages to 50, then "Start of the
  chat" above "History 1"; `check` clean in light, dark and the largest text size.)
- [x] A chat that opens at its "New" line loads older messages too. (2026-11-03: `reachstart` fired once while the chat moved
  to the line, `loadOlder` held it back, and the list never asked again: the chat stayed at its last 20 messages (seen
  before this change). Now the held load is made when the line is placed (`olderWanted`, `donePlacing`), and the line stays
  in view.)

**Verification:**
- [x] MatrixCore test `testOlderMessagesLoadUntilTheStart`.
- [x] A drive that scrolls to the top of the test room.

**Dependencies:** T2.2
**Scope:** S

### T2.9 Pictures in the chat list

**Description:** Added after T2.8: a list of names with no faces is hard to scan, and
bridged chats bring each contact's picture. Each row gets the room's picture, or its
initials.

**Acceptance criteria:**
- [x] A room with a picture shows it, round, at the start of its row. (2026-10-27: the test room's picture, set through the API; Matrix.org's logo.)
- [x] A room without one shows its initials. ("ME" for "Multiplexer encrypted test".)
- [x] `check` is clean in light, dark and at the largest text size. (The picture stays 44 points; the initials scale to a cap: finding 21.)

**Found on the way:**
- A room whose newest event is no message (a new picture) lost its time and sorted low. The list now takes the room list service's order (the server's recency ranking), and a room's time counts any newest event.
- The sdk ranks the encrypted test room, whose newest message this device cannot read, below an older room. That is the sdk's order; unchanged.

**Verification:**
- [x] MatrixCore tests: `testARoomPictureShowsInTheListAndDownloads`; in `testAnOpenChatSeesAMessageFromAnotherDevice`, the room with the newest message comes first.

**Dependencies:** T2.2
**Scope:** S

### T2.10 Your real account, read only

**Description:** From the server conversation's review (2026-10-27): the app was built
against 2 to 5 rooms; Rami's real account has 269 (265 WhatsApp chats,
the bridge bot, a "WhatsApp" space, an encrypted DM). Sign in on the Simulator, read only
(Rami's OK, 2026-10-27), and fix what the real size shows. Spaces are not chats: hide them.

**Acceptance criteria:**
- [x] The list is usable (rows with names) within 10 s of signing in; the time is recorded. (2026-10-27: the first answer 0.7 s after sign-in with 93 chats, all 254 within seconds as the sync went on; after a relaunch, 254 chats in 0.24 s.)
- [x] Spaces do not show as chats. (269 joined rooms, 15 of them spaces: 254 chats.)
- [x] One WhatsApp chat opens and shows its last messages with senders, text and photos. (A group chat. Senders first showed as raw ids; now the chat loads its members on open, and the names come in.)
- [x] Nothing is sent, reacted to, deleted or marked as read; the drive signs out at the end. (The app sends no read receipts yet.)
- [x] Memory and the picture downloads at first load are measured and recorded. (Footprint 59 MB with 254 chats and their pictures; the 410 to 490 MB resident size on the Simulator counts shared and reclaimable pages.)

**Found on the way:**
- Every WhatsApp contact's name ends in " (WA)", in the list and above messages: the bridge's name template on the server. A decision for Rami.
- Links in messages are plain text, not tappable (T2.11).

**Dependencies:** T0.6 (done)
**Scope:** S (more if the size shows problems)

### T2.11 WhatsApp message kinds

**Description:** Today a chat shows text, photos and "Waiting for this message". Voice
notes, videos and files show only their body text; stickers, polls and deleted messages
are hidden. Reactions, reply quotes and "Edited" are done in T2.13. Look at what the bridge
sends (read only, on the real account), then build them in this order: voice notes (play), replies
(the quote above the bubble), reactions (under the bubble), videos (a poster, then play),
files (name and size, open), stickers (as a picture), "Edited" and "Message deleted".

**Acceptance criteria:**
- [x] Each kind shows as Messages or WhatsApp shows it, in light, dark and the largest text size. (2026-11-03: two
  test chats holding text, links, a reply, reactions, photos, an animated GIF, a video, a sticker, a large emoji, a
  file and a voice message, in light, dark and the largest size; `check` finds only text scrolled under the glass
  bar. Fixed on the way: at the largest size a file's long name ran past the screen; it wraps now.)
- [x] A voice note plays and shows its length (B16).
- [x] A video shows its poster at its ratio with a play mark and its length, and plays full screen
  in the system player (2026-11-03, B15; `testAVideoReachesTheOtherWithItsSizeLengthAndPoster`).
  Sound with the ring switch on silent (`audio_session: "playback"`) waits for a check on the iPhone.
- [x] Every kind is tested with `@test1` and `@test2` (a MatrixCore test that sends it through the API). (Text,
  photo and file, video, sticker, voice note and audio file, reply and reactions, edit and delete, forward: see
  `MatrixCoreTests`, `ChatDetailsTests`, `VoiceTests`, `MessageActionsTests`.)

**Dependencies:** T2.10 (to see real examples)
**Scope:** L (one commit per kind)

### T2.12 Send photos

**Description:** Pick a photo (the system's picker) and send it, with an optional caption.
It shows at once, dimmed while it uploads.

**Acceptance criteria:**
- [x] A photo sent from the app reaches another client at its size, with its caption.
  (2026-11-02, `testAPhotoAndAFileReachTheOtherPersonAndARefusedUploadFails`: a second session
  reads 600x900 and the caption, and downloads the photo and its thumbnail. Not checked in Element.)
- [x] A failed upload shows "Not Delivered", with Try Again and Delete (a file 1 byte over the
  server's limit; a too-large file is refused before it is sent).

**Dependencies:** T2.3, T2.5
**Scope:** M

### T2.13 The chat like Messages: bubbles, replies, reactions

**Description:** Added 2026-10-31 (Rami: pull the latest Exact and bring its sample chat
apps' parts into our chat). Exact moved to `1bc4c36cb7`. From `apps/messages` (the bubble,
runs, the long-press overlay) and `apps/excord` (reaction pills), in system colours, plus
Beeper's wants from `research/beeper-walkthrough/report/index.html` ("The chat screen and
swipe to reply", "Hold a message").

**Acceptance criteria:**
- [x] Bubbles with iOS tails on the last bubble of a sender's run; 1-point gaps in a run, 8 between runs; others' bubbles in an opaque grey token (`app.tamber`), yours in the accent. (2026-10-31: light, dark and the largest text size; `check` clean.)
- [x] In a group chat, the sender's name above a run and their picture (or initials) beside its last bubble. (Pictures come from MatrixCore's `senderPicture`; the test users have none, so only initials were seen.)
- [x] Send clears the composer at once and scrolls to the end (the recipe's change at `8de5b7c264`).
- [x] Swipe right on a bubble to reply: a bar above the composer ("Replying to …", Cancel); the sent reply shows its quote above it, on every device. (Driven with a real touch, `--touch platform`.)
- [x] Long press: the chat blurs, the bubble lifts in place, Beeper's six quick reactions above it, Reply and Copy under it.
- [x] Reactions as pills under the bubble, with a count; yours outlined in the accent; a tap adds or takes back yours.
- [x] "Edited" under an edited message. (Not seen: no edited message in the test rooms.)
- [x] The rest of Beeper's long-press menu: Forward, Share, Mark as Unread, Bookmark, Edit and Delete on your own, and the + for all emojis. (B14; Bookmark is built in the Bookmarks thread.)
- [x] Long press on a photo (only text bubbles have it now). (B11 and B14: photos, videos, stickers, files and voice messages.)

**Verification:**
- [x] MatrixCore test `testAReplyQuotesItsMessageAndReactionsCount` (`@test1` and `@test2`): both see the quote; a reaction counts and is marked as yours; a second tap takes it back. The whole suite passes (12, 1 skipped).
- [x] `verify ios` clean; drives with `check both` clean on the chat and the open menu.

**Found on the way:**
- A reply read back from the store can keep its quote "pending" with nothing loading it; MatrixCore now asks for the details of any quote that is not ready, once per opened chat.
- While the menu is open, UIKit's navigation bar stays sharp above the blur; in light mode its title turns white over the pale blur. Not fixable from the app (Exact finding 27).

**Fixes, 2026-11-02:** a read-only review compared the chat with Exact's sample chat apps.
Each bug was first reproduced in a drive as `@test1` (two test chats), then fixed and driven again.
- [x] Each chat keeps its own draft and its own reply. Before: a reply started in chat A showed its bar and draft in chat B, and Send there sent a reply that quoted a photo of chat B. A message's id is its timeline's own count ("9"), so it names another message in another chat. (Drive: a reply and a draft in A, another draft in B; each comes back in its chat; the reply sent in A quotes the chosen message.)
- [x] Leaving a chat closes its long-press menu. Before: the bar's Back stays live above the menu (finding 27), and the chat opened again with the menu up. (Drive: a real tap on Back with the menu open; the platform's Back.)
- [x] A chat is marked read only when its newest message has been in view for one second (Excord's rule), or when the reader leaves the chat or the end from there. A load no longer marks read: not older pages, not a new message while scrolled up, not behind the photo viewer, not while the app is hidden. `markRead` is its own request; `sendsReadReceipts` is unchanged. (Drives: scrolled up, a message from `@test2` stays unread after Back; at the end, an unread chat reads after 1 s, not at 0.5 s; hidden, a new message stays unread and reads when the app shows again.)
- [x] Swipe to reply: the bubble already followed the finger (the earlier note that it cannot was wrong); it now springs back over about 250 ms after the lift instead of snapping (the sample's `transition`), and one haptic (Exact's, at the threshold) instead of two (finding 28).
- [x] Gate: `test ios` 3 passed on exact2 `1bc4c36cb7`; after the update to `ed43ad09a0`, `test ios` 3 passed, `verify ios` clean, and drives with `check both` clean on the chat, the long-press menu, a reaction, the reply bar after a real swipe, and the photo viewer. The zoom's motion: with `--timing platform` and a Simulator recording, the photo grows from its box to full width over about 30 frames, and shrinks back on close (2026-11-02).

**Found on the way (2026-11-02):**
- [x] Fixed 2026-11-02: a reply's quote could stay empty. MatrixCore asked the sdk for it with the quoted message's id; the sdk takes the reply's own id (its source says so). A quote still loading, or one that cannot load, now shows nothing instead of an empty bar. (MatrixCore test `testAReplyToAnOldMessageShowsItsQuote`, red before; a drive: a reply to the room's first message shows its quote.)
- [x] Fixed 2026-11-02: drafts were lost when the app quit. Each chat's text and the message it answers are now kept in the account's store (the sdk's composer draft, per room): 0.6 s after typing stops, when the chat is left, and when the app goes to the background. A sent message removes it; Sign Out removes the store with them. A reply to a message the chat has not loaded is kept by its event id. Photos and files picked are not kept. (MatrixCore test `testADraftKeepsItsTextAndReplyUntilSent`; drives across relaunches: kept, restored with its reply bar, sent with the right quote, then gone; kept when the chat is left at once and when the app is hidden.)
- With a real touch, an edge swipe while the menu is open lands on the menu's Close layer: it closes the menu, and the chat stays.
- [x] Fixed 2026-11-02: a reply started on a message low on the screen, in a chat scrolled up, left that message under the keyboard; now it scrolls just into view above the reply bar (a timer that waits for the layout, as Exact has no keyboard fact: finding 45). Also: scrolled messages showed through the reply bar and the composer (a virtualized list draws past its frame: finding 44); the two now share one bar in the page's colour, so the look at rest is the same and `check` is clean. With that bar, the one frame that drew the reply bar over the bubbles while the keyboard rises is gone (frames every 25 ms).
- [x] The reply arrow (Rami's yes, 2026-11-02): a swiped bubble shows SF Symbols' `arrowshape.turn.up.left` to its left, faint at 40 points of drag and full at 64; it fades out faster than the bubble springs back. An icon token (`icon.arrowshape-turn-up-left`) gives hosts without SF Symbols a drawing. (`check both` clean after a swipe, also at the largest text size; `verify ios` clean.)

**Dependencies:** T2.2, T2.3
**Scope:** M

### Checkpoint M2: daily reading and sending

- [ ] On my iPhone, against our server: live updates, sending, unread counts.
- [ ] I use it for one week. Then list what is missing, and write Phase 3 in detail.
- [ ] Rami reviews.

## Beeper parity

Written 2026-11-02 from Rami's Beeper walkthrough (`research/beeper-walkthrough/report/index.html`,
local only) and his answers to all its questions (`plan.md`, decision log, 2026-11-02). "Topic N"
points to the report.

**Order (Rami, 2026-11-02):**
1. B1, the network of each chat.
2. Photos and files from the library: B10 (the "+" button), then B11 with T2.12.
3. The rest of the inbox: B3 to B8 (B2 when Rami OKs the server change).
4. Push notifications (Phase 3): after the inbox, before the chat details.
5. B9, then B12 to B21 in their order.
6. Later (wanted, not now): see "Later" at the end of this section.

Rules for every task here:
- **Beeper's features, Messages' feel (D9).** Take every feature from Beeper. Keep what Messages
  already gives through the recipe (T2.13): bubble tails, sender runs, the long-press overlay,
  the "Replying to" bar, reaction pills.
- **Dark first.** The app follows the iPhone's light or dark setting. Design and check dark mode
  first, then light mode, then the largest text size.
- Every question of the report is answered. **Ask Rami** marks a choice that only shows when the
  task starts (for example a server change); do not guess.
- Drives send, react and mark read only as `@test1` or `@test2`. A bridged chat exists only on
  the real account: there, drives are read only and need Rami's OK.
- Push notifications (Phase 3) come after the inbox tasks (Rami, `push-order`).

### B1 Each chat's network, and its logo on the picture

**Description:** Topic 05, and the base of the whole inbox. MatrixCore tells which network a chat
comes from (WhatsApp, Instagram, ..., or Matrix). The chat list draws that network's logo on the
bottom right corner of the chat's picture, as Beeper does. The biggest unknown of this list: the
SDK may return nothing for the bridge's `m.bridge` state (its sync does not ask for custom state
types), so prove that first.

**Acceptance criteria:**
- [x] A spike answers how to read a chat's network. (2026-11-02, `matrix-core/NOTES.md`, "A chat's
  network": the SDK returns no `m.bridge` state, even though the server has it. mautrix bridges
  also set `io.element.functional_members`, which the SDK syncs: `RoomInfo.serviceMembers` names
  the bridge bot, and `<word>bot` gives the network. Fallback: a ghost or bot among the room's
  heroes. Limit: a bridge not on bridgev2 (mautrix-discord) sets neither, so its groups show no logo.)
- [x] `RoomSummary` has a `network` (plain string). A room with no bridge is `matrix`.
- [x] Each row shows the network's logo (15 pt in a 1.5 pt ring of the background colour) on the
  picture's corner, outside the picture's clipped box. No logo for plain Matrix chats.
  (`network.contract`, `NetworkBadge`.)
- [x] Logos for WhatsApp, Instagram, Messenger, Telegram, Signal, Discord and LinkedIn are in the
  app (`assets/networks/`, sources and licences in `SOURCES.md`).
- [x] VoiceOver: the row's spoken label has the network (2026-11-04). On main the chat row (`RoomFace` in a `link`)
  is already read with it, so no hand-written label was needed there: `tree --ax` reads `link "Multiplexer network
  test, WhatsApp, You: A chat from whatsapp, Monday"`. Select Chats' row was not: its `aria-label` was the name alone,
  and at the accessibility sizes it draws no picture, so no logo; it now says the networks (`chooseLabel`):
  `checkbox "Multiplexer network test, WhatsApp"` in light, dark and the largest text size. Left as it is: a pinned
  picture is read by its name alone ("Bar Test Person"). Exact PR #1407 (open) is the Exact side of finding 32.

**Verification:**
- [x] MatrixCore test `testABridgedRoomShowsItsNetworkOnANewDevice`: `@test1` sets the state a
  mautrix bridge sets in "Multiplexer network test"; a new device reads `whatsapp`, the plain test
  rooms read `matrix`, and a change to `telegram` and back shows live. The whole suite passes
  (16, 1 skipped); `verify ios` clean.
- [x] A read-only drive on the real account (Rami's OK, 2026-11-02): 292 chats: 259 WhatsApp, 30 Instagram,
  3 Matrix, each with the right logo; `check` clean in dark, light and the largest text size; no
  chat opened; signed out at the end.

**Dependencies:** none. **Scope:** M

### B2 Remove "(WA)" from names (server)

**Description:** Topic 05, question `wa-suffix`. Rami: remove it and show the logo instead (B1).
"(WA)" shows in the list, above sender runs, in quotes and in the "Replying to" bar. It comes
from the bridge's display name template on the server.

**Acceptance criteria:**
- [x] **Rami's OK at that time** before any server change (the plan's rule 7). (2026-11-03:
  "do whatever you think is best"; all three suffixes, so no network repeats its logo.)
- [x] The template changes through the playbook (invariant 6), and names update in the app.
  (2026-11-03: applied through the playbook, all three; `!wa sync contacts` sent. Read-only
  drive on the real account, new device, signed out after: of 189 chats loaded, 0 names show " (WA)";
  2 direct chats and 1 group show their names in the bar without a suffix. Instagram senders
  still show " (IG)" (7 in previews; 705 of 708 Instagram ghosts on the server) until each
  contact's next update.)

**Found in that drive (app, not B2's server change; for the app lane):**
- **A group opens empty.** A WhatsApp group with messages (its inbox row shows the last one)
  opened as "No Messages Yet", still after 20 s, on a new device. On the server, 182 of the
  room's newest 200 events are member events (167 from the rename at 22:50 UTC: each name
  change is one). So the first page holds only hidden events, and the chat does not page back
  to a message. 54 of 279 WhatsApp rooms have no message in their newest 20 events (43 none in
  50). Fix in the app: page back until a shown message or the room's start.
  Fixed 2026-11-03: a chat pages back 50 events a page, up to 1,000, until it has its messages
  (`testAChatUnderManyHiddenEventsOpensWithItsMessages`: 120 hidden events above the message).
- **A raw ID as sender.** 4 inbox previews show the sender as `@whatsapp_lid-…:ramimaalouf.com`
  on a new device, while the server has that person's name (profile and member event). The
  preview falls back to the user ID when the sender's member event is not loaded.
  Taken by the later lane (task 4), 2026-11-03.

**Prepared (2026-11-03, branch `server/b2-names`, not merged, not applied).** `config.yml` adds
three lines, the playbook's defaults at the pinned commit without the suffix:

```yaml
matrix_bridge_mautrix_whatsapp_network_displayname_template: '{% raw %}{{or .BusinessName .PushName .Phone}}{% endraw %}'
matrix_bridge_mautrix_meta_instagram_bridge_displayname_suffix: ''
matrix_bridge_mautrix_linkedin_network_displayname_template: "{% raw %}{{ with .Organization }}{{ . }}{{ else }}{{ .FirstName }} {{ .LastName }}{{ end }}{% endraw %}"
```

Today the names end in " (WA)", " (IG)" and " (LinkedIn)" (the server's bridge configs).
Rendered with Ansible on the Mac, each template comes out without its suffix.

**How names update** (from the bridges' code at the server's versions; not tested yet): a new
template changes no name at once. A contact's Matrix name changes when the bridge next updates
that contact, and each DM room's name follows (`private_chat_portal_meta: true`). Group names
have no suffix.
- WhatsApp: `!wa sync contacts` in the WhatsApp bot chat renames every contact the bridge has
  stored, at once (a message from the real account to the bot only; it reaches no contact). Others change
  when they change their WhatsApp name, or when they send a message and their info is more than
  7 days old (the bridge's queue runs every 4 hours).
- Instagram (mautrix-meta `4a7ebd9`): when Meta's sync sends that contact's info again.
- LinkedIn (`6cc6a89`): when that person's info comes with a message.
- The app: names come from the server through the SDK; no app change. The search index stores no
  names.

**To apply, after Rami's OK:** merge `server/b2-names` into `main`;
`./server/playbook.sh --tags=install-all,ensure-matrix-users-created,start` (the three bridges
restart, about 10 s); `!wa sync contacts` in the WhatsApp bot chat; a read-only drive on the real account.

**Applied 2026-11-03** (`server/notes/install.md`). The bot does not answer `!wa sync contacts`,
but it renamed in the background (about 900 a minute): 14,529 names with " (WA)" became 2,250 by
23:03 UTC. The rest are people with no contact info (26 DM rooms of 279 keep " (WA)" for now);
each changes on that person's next update.

**Dependencies:** B1 (so each chat still shows its network). **Scope:** S (server conversation)

### B3 The bottom bar

**Description:** Topic 03. A floating glass bar over the chat list, as in Beeper: a round
filter button on the left, a capsule in the middle, a round search button on the right. Exact
has no native bottom toolbar, so the app draws it (`backgroundMaterial="glass"`,
`buttonStyle="glass"`, `glassGroup`). No dashed chat-plus slot (Rami: not needed). Each button
appears when its feature exists: the capsule's Archive with B8, search with B18.

**Acceptance criteria:**
- [x] The bar floats over the list, the list scrolls under it, and its last row can scroll above
  the bar. (2026-11-02, `inbox.contract`, `BottomBar`.)
- [x] The iOS edge effect under the bar (2026-11-04): Exact gives a floating bar none (finding 35), so the app draws
  one: behind the bottom bar (and Select Chats' bar) a solid backdrop down past the home indicator and a 32-point fade
  above it, outside the bar's glass group so its glass stays its own. Before, rows ran sharp under the bar; after,
  they fade out above it and are hidden behind it, in light, dark and the largest text size
  (`apps/multiplexer/.exact/ui/before/4-bottom-*.png`, `after/4-bottom-*.png`, gitignored). It is the app's fade,
  not UIKit's blur. `check` still flags the inbox's title row over the rows (UIKit's own soft edge at the top).
- [x] The capsule holds Inbox (selected; a tap scrolls to the top); the left button opens the
  filter menu (B5). The up-down button comes with B4.
- [x] `check both` clean in dark, light and the largest text size; VoiceOver reads "Filter" (or
  "Filter, Unread") and "Inbox, selected". On Rami's real account (292 chats, read only) `check`
  flags the bar over the rows as an overlap: that is the floating bar by design.

**Dependencies:** none. **Scope:** M

### B4 The filter sheet: filter by network

**Description:** Topics 03 and 07: "what I care about the most". The up-down button opens a
sheet from the bottom (Rami: a sheet, as in Beeper), with Beeper's list (Rami: exactly Beeper's
list). This task builds Inbox and one row per connected network, each with its unread count.
The other rows come with their tasks: Archive and Low Priority (B8), Send Later (B13),
Bookmarks (B14), labels and Create Label, Reminders, Requests, New Space and communities (all
"Later"), the gear and Edit.

**Acceptance criteria:**
- [x] The sheet opens at half height and pulls up to full (`navigationDetent="medium large"`).
  (2026-11-02, `sheet.contract`.) Rows: Inbox, then Matrix (chats no bridge serves, like Beeper's
  own row) and one row per network, each with its unread chats' count.
- [x] Choosing WhatsApp shows only WhatsApp chats; Inbox shows all. The title becomes the network's
  name and the capsule shows its logo. It combines with the filter menu, and the pinned grid shows
  only that network's pins.
- [x] The choice is kept across launches; a new sign-in starts at Inbox.
- [x] MatrixCore filters the list itself (`NetworkFilter.swift`, `NetworkFilterTests`).
- [x] After a network change in a list scrolled down, the large title stays collapsed: no longer seen (2026-11-04).
  The inbox draws its own title row (no system bar since B21's title menu), which never collapses. Driven: scrolled
  down 600 points, then WhatsApp in the filter sheet: "WhatsApp" large, the list at its top, in light, dark and the
  largest text size (`.exact/ui/before/3-network-*.png`).
- [ ] A short line shows above the pinned grid (finding 49). Seen on 2026-11-04 in light, dark and the largest text
  size, above the pinned grid in the inbox and in Select Chats (`apps/multiplexer/.exact/ui2/before/49-top-*.png`).
  Only Exact can hide it: it is UIKit's top separator above a plain list's first row, and the host hides a row's top
  line only when the row before it wrote its edge, which the first row has none of. A local exact2 change
  (`exact2-gaps`, branch `local/check-hidden-by`, not pushed: no top line above a plain list's first row) was not sufficient on resume: the largest-text screenshot still shows the line
  (`.exact/ui2/after/49-top-largest.png`). Keep this open; the local experiment is not a shipped fix.
- [x] Rami (2026-11-03): keep the Matrix row first; count unread chats; the title shows the network's name.

**Dependencies:** B1, B3. **Scope:** M

### B5 The filter menu: unread, DMs, groups

**Description:** Topic 09: "really useful for me because I have lots of unread messages". The
left button opens a menu with a check on the active choice: All, Unread, Drafts, Unanswered,
DMs, Groups. It works together with the network filter (B4).

**Acceptance criteria:**
- [x] All, Unread, DMs and Groups work. MatrixCore computes each filter itself (`RoomFilters.swift`):
  the SDK's dynamic filter is one shared filter that applies late and has no Unanswered. DMs: marked
  direct, or a bridged chat with at most 2 people besides the bridge's bot. (2026-11-02,
  `InboxTests`.) On Rami's real account, bridge bot chats show under DMs.
- [x] Unread also shows a chat marked unread by hand (`m.marked_unread`): the SDK's filter reads
  only the count, so MatrixCore adds them.
- [x] Unanswered: chats whose newest message is not yours. Drafts: drafts outlive the app since
  2026-11-02 (T2.13), in the sdk's per-room store; the room list does not report them yet, so the
  Drafts filter still needs MatrixCore to read them for the list.
- [x] With a filter on, the button fills with the accent colour and the pinned grid hides; a
  filter with no chats offers "Show All Chats". The choice persists across launches.

**Dependencies:** B3. **Scope:** S

### B6 Pinned people

**Description:** Topic 01: "most important people". Pinned chats show as large round pictures
above the list (3 per row, a short name under each), and leave the list. A chat with unread
messages shows a dot on its picture (Rami: a dot, as in Messages).

**Acceptance criteria:**
- [x] Pin and Unpin from a row's native long-press menu, with a preview of the last messages; a
  tap on the preview opens the chat. The preview does not mark read (held 5.5 s, still unread).
- [x] The pin is stored on the server with its order; a second device sees the pins in order
  (`testAPinShowsOnAnotherDeviceInItsOrder`). The SDK hides a tag's order, so MatrixCore reads it
  from the server once per pinned chat.
- [x] The grid is the list's first row and scrolls away with it.
- [x] An unread pinned chat shows a dot, which clears when the chat is read.
- [x] Rami (2026-11-03): a pin stays in our app, never in WhatsApp. Check the bridge does not pass it before any pin on the real account: the bridge may pass a pin to WhatsApp (which allows
  3). His real account has no pinned chats today. (2026-11-03, read only, at the server's
  versions: **a pin in our app cannot reach WhatsApp.** The app pins with the room tag
  `m.favourite` (`Pinned.swift`, `setIsFavourite`), which is room account data. mautrix-whatsapp
  v0.2610.0 does have code that pins in WhatsApp when it sees that tag (`HandleRoomTag` in
  `pkg/connector/handlematrix.go`; mautrix-go v0.32.0 calls it for `m.tag`), but a bridge sees
  account data only if the homeserver puts it in an appservice transaction. Synapse v1.164.0
  sends appservices only typing, receipts, presence, to-device and device-list events
  (`synapse/handlers/appservice.py`, `notify_interested_services_ephemeral`), never account data.
  The same holds for any other room account data the app writes, such as `m.marked_unread`. The
  other direction is off too: the bridge's `pinned_tag` and `archive_tag` are not set, so a
  WhatsApp pin does not tag the Matrix room. The real account has no room tags today. Recheck after a
  Synapse update: this depends on what Synapse sends to appservices, not on our app.)

**Dependencies:** none (B7 adds the rest of the menu). **Scope:** M

### B7 Hold a chat: the preview and its actions

**Description:** Topic 04: "All these are features that I'd love to have as well." A long press
on a row opens the native iOS context menu with a preview of the chat's last messages, and
Beeper's actions: Select chat, Archive, Move to Low Priority, Pin, Remind Me, Mark as Unread,
Mute, Label, Delete (red).

**Acceptance criteria:**
- [x] The preview shows the chat's last messages and marks nothing read (held with an unread
  "@ 2": the count stayed). (2026-11-03.)
- [x] The menu, UIKit's own, in Beeper's order: Archive, Move to Low Priority, Pin, Mark as Unread,
  Mute, then a red Delete; each row turns into its opposite when it applies.
- [x] Mark as Unread (`setUnreadFlag`); opening the chat clears it (`markRead` now also clears the
  flag).
- [x] Mute and Unmute: a crossed bell after the name's last word, a grey count, an accent "@ N"
  for a mention. Mute is read from the push rules (the SDK's cached mode is lost at relaunch). A
  mute adds a rule that highlights a mention without a push.
- [x] Delete asks first, then hides the chat on every device of the account until a newer
  message. It never leaves the room: mautrix drops our leave while `bridge_matrix_leave` is off
  (the playbook's setting), and with it on, mautrix-whatsapp leaves the WhatsApp group.
- [x] Nothing of this reaches WhatsApp: Synapse sends a bridge no account data. Only Mark as Read
  (a read receipt) does.
- [ ] Label: "Later". Select Chat is done (B22).
- [x] Remind Me (2026-11-03, with B20's): "Remind Me…" after Pin (an alarm clock), or "Clear Reminder" when the chat has
  one. It opens Send Later's time sheet (`LaterSheet`) with Send Later's set times as rows: Tomorrow, 9:00 AM; Monday,
  9:00 AM (not on a Sunday); or a picked time, then Set. See "Remind Me" below for where it is kept.
- [x] Rami (2026-11-03), all as suggested (check what is built): a deleted chat that comes back shows only new messages (not its whole history);
  was: a deleted chat that comes back shows its whole history (or only new messages);
  your own message brings an archived chat back; a mention in a muted chat gives "@" but no push
  (WhatsApp pushes it; P3.6); WhatsApp mutes show the bell (the bridge copies them as
  mentions-only).
  Done 2026-11-03 (branch `work/choices-followup`): it showed the whole history; now Delete also
  keeps the delete's time (`cleared` in the same account data event), the chat shows only later
  messages, on every device, and older ones do not load (`testADeletedChatComesBackWithOnlyItsNewMessages`,
  drive `.exact/choices/delete-back.png`). Our own message already brought an unmuted chat back,
  from the app and from another device; now it brings a muted one back too, and the answer does
  not archive it again (`testYourOwnMessageBringsAnArchivedChatBack`, `.exact/choices/archive-back.png`).
  The "@" with no push and the bell for WhatsApp mutes were built with B7.
- [x] Another device's archive or delete shows only at the next list change. (2026-11-03, branch
  `work/list-freshness`: reproduced in the app first, an unarchive from another device not shown
  45 s later. The SDK observes only its own account data types, so MatrixCore reads the chats'
  marks and own names from its store every 2 s while it syncs (no request) and tells the list when
  one changed (`AccountDataWatch`, `testAnotherDevicesArchiveTellsTheList`). The same drive with
  the fix shows the chat back at the next read. `scripts/mark-chat-as-test-user.sh` archives or
  unarchives as a test user from a short-lived device; `send-test-message.sh --delete-last` deletes
  a test user's newest message.)
- [x] Fixed on the way (2026-11-03): `testRecentMediaIsTheNewestPhotosAndVideos` failed 1 run in 3 with
  only the newest video. A sync with a gap resets the media timeline to its newest events, and the
  "reached the start" flag from an earlier page back stopped any new one; the flag now holds only
  until the next reset (`MediaTimeline`, 5 runs of 5 pass). The chat's own timeline (`LiveTimeline`)
  had the same flag, so a reset chat could stop loading older messages; it gets the same rule.
- [x] Seen 2026-11-03 under load from parallel threads: a new device's first sync of `@test1` took
  near the 30 s limit, so `testANameOnlyYouSeeShowsOnYourOtherDeviceNotTheOthers` timed out twice
  ("the first sync") and passed alone (53 s). A failed run leaves its own name on the info test
  room, which then fails `testInfoNamesItsMembersAndWhatYouMayChange`. Fixed 2026-11-03 (branch `work/test-stability`):
  measured with prints in `startSync`, a new `@test1` device took 12.5 s to "running" and a new `@test2`
  device more than 30 s, while the server answered the same first sliding sync by curl in 0.2 s and was
  idle; the Mac had a load average of 25 on 18 cores (8 Simulators, builds of other conversations). Not
  the recovery tests' cross-signing (`@test2` never had it) nor concurrent starts (one start each). Every
  test file now signs in through `TestDevices.swift`: the sync is warmed with a 120 s limit, and the
  teardown signs the device out, through its saved session when its own client cannot (failed runs had
  left 15 devices on `@test1`). The app keeps its 30 s. Full suite: 65 passed, 2 skipped, and one wait of
  15 s raised to 30 s (`testSeenByAfterTheOtherReadsAndTheFirstUnreadMessage`, then passed alone).

**Dependencies:** B6 (the menu exists). **Scope:** M

### B8 Archive and Low Priority

**Description:** Topics 03 and 04. Archive and Low Priority are separate lists, reached from
the bottom bar and the filter sheet. The SDK can set Low Priority but cannot write custom tags,
so Archive needs another way (MatrixCore calls the Matrix tags API itself, or another mark).
Prove that way first. Labels use the same way later.

**Acceptance criteria:**
- [x] Move to Low Priority and back (`setIsLowPriority`); a Low Priority row in the filter sheet.
  (2026-11-03.)
- [x] Archive and Unarchive; the Archive button in the bottom bar's capsule, and an Archive row in
  the sheet. Stored in one account data event (`com.ramimaalouf.multiplexer.chats`), not in tags:
  the SDK cannot read a custom tag's current value.
- [x] A new message brings an archived chat back to the inbox, unless the chat is muted.
- [x] Three separate choices, each kept across launches: the filter menu, the network, and the
  list (Inbox, Archive, Low Priority); they combine ("WhatsApp Archive"). Counts leave out muted
  chats without a mention.

**Dependencies:** B4, B7. **Scope:** M

### B9 Beeper's chat top bar

**Description:** From Rami's split (D9): the chat's top bar as in Beeper. Back with the total
unread count, the chat's picture and name in a glass capsule in the middle (a tap opens the
chat info page, B20), and "..." on the right.

**Acceptance criteria:**
- [x] Back shows the inbox's other unread chats (as the sheet's Inbox row counts them), live; a
  plain glass circle at 0. (2026-11-03, `chat.contract`.)
- [x] Picture (with its network logo) and name in a glass capsule; not pressable until B20.
  "..." offers Pin, Mark as Unread (it goes back to the list) and Mute.
- [x] The app's own bar fixes T2.13's sharp bar: the long-press blur now covers it, in dark and light.
- [x] A real edge swipe back over the messages (2026-11-03, `--touch platform --timing platform`, as `@test1`):
  `tap root drag 320 0 from 2 276 over 400`, at the height of a bubble that a swipe right answers, went back to the inbox
  ("willShow 0, by the edge swipe", then the drawn Back pressed), and no reply started (`composers` empty). Four runs; in the
  first, the log also showed the chat pushed again and popped a moment later, not seen in the other three.
- [x] Messages no longer show behind the bar's name (2026-11-04; Exact finding 55); `check` is clean on it only with a local Exact change.
  Cause: the bar's fade had a fixed height, shorter than the bar with a two-line name, the merged chat's tabs or the
  largest text, so a bubble showed behind the name's glass (and in dark, that glass read under 4.5:1). Fix in the app:
  the backdrop is sized by the bar itself, solid behind it and fading 32 points below it. Before and after in light,
  dark and the largest size: `apps/multiplexer/.exact/ui/before/1-chat-*.png`, `after/1-chat-*.png` (gitignored).
  `check` still reports the messages under the bar as overlaps with the app's Exact (it cannot tell an opaque view
  covers them); a local exact2 branch (`local/check-hidden-by` in `exact2-gaps`, not pushed) makes the iOS host
  report the opaque views drawn over an item, and with it `check` read "no findings" on this chat in light, dark and
  the largest text size.
- [x] Rami (2026-11-03): Mark as Unread inside a chat goes back to the list; Back leaves out muted,
  archived and Low Priority chats.

**Dependencies:** none. B20 uses it. **Scope:** M

### B10 The composer like Beeper

**Description:** From D9: "+" on the left, the field with the network's logo and "Reply on
WhatsApp" (the chat's network), and the voice button on the right while the field is empty
(Send when there is text).

**Acceptance criteria:**
- [x] The placeholder names the chat's network ("Reply on WhatsApp"), with the network's logo at
  the field's start; a plain Matrix chat says "Message"; with photos picked, "Add a caption".
  (2026-11-03.) At the accessibility text sizes it says "Message" with no logo, so it is not cut.
- [x] "+" opens the panel (B11). (2026-11-02.) The voice button comes with B17.

**Dependencies:** B1. **Scope:** S

### B11 The + panel: photos and files

**Description:** Topic 14: "the two most important [things are] photos and GIFs". Rami: photos
from the library and files are the top priority of the panel. "+" turns into an X, and a panel
takes the keyboard's place. This task builds the panel with Photos and Send file (T2.12 is the
photo sending part); GIFs (B12) and Send later (B13) join it. Camera comes later (a built-in
camera); no Poll for now.

**Acceptance criteria:**
- [x] The panel replaces the keyboard; X brings the keyboard back. (2026-11-02, `attach.contract`.)
- [x] Photos: the system picker, several photos, a caption, upload rings, then T2.12's checks.
  The picker leaves HEIC out, so iPhone photos come as JPEG (a picked HEIC over 256 KB shows
  empty: Exact finding 38).
- [x] Send file: the Files picker; a file bubble with name, kind and size; a received file opens
  through the share sheet; the other person gets the same bytes, name and type.

**Dependencies:** T2.12, B10. **Scope:** M

### B12 GIFs (KLIPY)

**Description:** Topic 14. Search KLIPY (Rami's choice, D10), show a grid of animated GIFs, send
one. KLIPY is what Beeper uses. The phone calls KLIPY directly: KLIPY requires it, and D10 makes
it the one exception to invariant 1.

**Acceptance criteria:**
- [x] Rami makes the KLIPY account (partner panel); the key stays out of git (Keychain, like the
  other secrets). (2026-11-03: Keychain service `multiplexer-klipy`, account `test`;
  `scripts/setup-klipy-key.sh` writes it into the gitignored `apps/multiplexer/.env.local`, which the
  build reads through `app.json`'s `env`. It ships in the app, as KLIPY's app keys do.) The test key allows 100 calls an hour; then ask for a production key (KLIPY's
  form; it publishes no price: no cost without Rami's yes). Ads off.
- [x] KLIPY's required branding shows in the GIF panel: the field says "Search KLIPY" (required),
  and "Powered by KLIPY" sits under the grid (optional). Results keep KLIPY's order (2026-11-03).
- [x] Search waits for a pause in typing, so one search is one call (400 ms; trending before any word).
  A tap puts KLIPY's largest GIF under 4 MB in the composer's tray (caption, remove, add more);
  Send posts it as an animated image (`m.image`, `image/gif`, `is_animated`). Animated GIFs play
  in the chat (the whole file, not the server's still thumbnail). `gif.contract`,
  `gif-members.contract`, `app.ts` (2026-11-03; tray staging 2026-11-06).
- [x] A GIF sent from the app plays in WhatsApp (check how the bridge sends it: GIF or video).
- [x] 2026-11-06: GIFs, photos and videos no longer send on pick: they join the tray until Send
  (photos already did; GIFs staged via `stageGif`; Photos picker also accepts video types).
  Simulator: `.exact/media-draft/` (`gif-in-tray`, `gif-with-caption`, `two-gifs`, `gif-sent`).
  2026-11-03: sent from the real account (Rami's OK: his chat with himself, Mama, Dana, Osama and Ali G
  are test chats) to his WhatsApp chat with himself: "Sent", and no failure notice from the bridge
  after several minutes (the bridge logs warnings only). Rami saw it arrive in WhatsApp on his phone.

**Dependencies:** B11. **Scope:** M

### B13 Send Later

**Description:** Topic 14: "the third one". Rami: hold the Send button, as in Slack, then pick a
time. The message waits on our server (Rami, D11), so it goes even when the phone is off.
Synapse's delayed events (MSC4140) can hold it; the SDK's bindings cannot send one, so
MatrixCore calls the Matrix API itself (to check).

**Acceptance criteria:**
- [x] Holding Send opens the choices: a few set times (for example tomorrow at 9:00) and a
  custom date and time (the native picker). A tap on Send still sends at once. (2026-11-03: a
  long press on Send offers "Tomorrow, 9:00 AM", "Monday, 9:00 AM" (not on a Sunday) and "Custom
  Time…", a sheet with the system's date and time picker. The module reads a choice in the
  iPhone's calendar and zone, daylight saving included. Only in a chat that is not end-to-end
  encrypted: a message that waits on the server cannot be encrypted, and the SDK cannot send a
  delayed event, so MatrixCore calls the API itself (`ScheduledMessages.swift`). Bridged chats
  are not encrypted. The message is plain text (no Markdown) and keeps its reply. The chat shows
  "1 message scheduled · Sends …" over the composer while one waits.)
- [x] **Ask Rami** before turning on delayed events on Synapse (a server setting, through the
  playbook), with a maximum delay he chooses. (Rami, 2026-11-03: yes, 1 year. On the server
  through the playbook: `matrix_synapse_delayed_events_enabled: true`,
  `matrix_synapse_max_event_delay_duration: 365d`, commit on branch `server/phase-0`. Synapse
  keeps one timer for the next message due, so the length adds no load; at most 100 waiting
  messages a user, Synapse's default.)
- [x] A list of scheduled messages, as a row in the filter sheet: send now, change the time, or
  cancel one. (2026-11-03: the sheet's "Send Later" row, with the count; the list opens in the
  sheet, and a tap on a message offers Send Now, Change Time and Cancel Message. Change Time
  makes a new waiting message and cancels the old one, as the server cannot move one; if the
  old one already went, the new one is cancelled and the list says so. The list reads again
  each minute.)
- [x] A scheduled message reaches WhatsApp at its time with the phone off (checked with the test
  users, then on the real account with his OK). Test users (2026-11-03): a message scheduled for 3 minutes
  later arrived at exactly that minute while the app was not running; MatrixCore's
  `ScheduledMessagesTests`. WhatsApp (Rami's OK, 2026-11-03, to his contact "Osama"): scheduled
  in the app for 13:14, then the app signed out at 13:11:42; the message went at 13:14:00 and the
  bridge sent it to WhatsApp (its database maps the event to a WhatsApp message id at 18:14:00
  UTC). Signing a device out does not cancel its waiting messages; only deactivating the account
  does (Synapse's `cancel_all_for_user`).

**Dependencies:** B11. **Scope:** L

### B14 The full message menu, and all emojis

**Description:** Topics 17 and 18, and T2.13's open items. Our long-press overlay (built in
T2.13, drawn by the app because Exact's native menu has no reactions row) gets Beeper's full
menu: Reply, Copy, Share, Forward, Mark as Unread, Bookmark, Edit and Delete on your own
messages. The reaction bar keeps Beeper's six fixed emojis; its "+" opens a sheet with every
emoji, a search and "Frequently used".

**Acceptance criteria:**
- [x] The menu in Beeper's order: Reply, Share, Forward, Copy, Mark as Unread, then Edit and a red
  Delete on your own messages. (2026-11-03, `menu.contract`.) Bookmark comes with its list later.
- [x] Bookmark, after Mark as Unread (Beeper's place); "Remove Bookmark" on a saved message.
  (2026-11-03, branch `work/bookmarks`: `menu.contract`, `bookmarks.contract`,
  `bookmarks-members.contract`, MatrixCore `Bookmarks.swift`.) A message on its way has no Bookmark
  until the server has it. The list of all: the filter sheet's "Bookmarks" row (after Send Later,
  no count) closes the sheet and opens a page. Each row: the chat's picture and network, its name,
  the message's time, the sender and the text, or "Photo", "Video", "Voice message", a file's
  name. A tap opens the chat at the message, marked (B18's jump; Back returns to the list). A long
  press offers Copy and Remove Bookmark; a swipe removes it. Kept in the account's global account
  data (`com.ramimaalouf.multiplexer.bookmarks`; plan.md's decision log, 2026-11-03), so every
  device has them and nothing reaches the chat or WhatsApp. MatrixCore `BookmarksTests` (3 passed):
  a bookmark of each user, on the account's second device, opened there at the message; the other
  person has none and no new event; a new device lists the ones saved before at once and keeps them.
  The whole suite (60 tests, 2026-11-03, a busy hour on the Mac after a restart): 6 failed on
  waits for the server ("the first sync", a message within 15 s, reactions on the server); the 6
  run again alone all passed. `test ios` 6 passed (new: `bookmarks.test.contract`), `verify ios`
  clean, `bun test` 7 passed. Drives as `@test1` in dark, light and the largest text size,
  with real touches for the menus and the swipe; `check both` clean
  (`apps/multiplexer/.exact/bookmarks/`, gitignored).
- [ ] Bookmarks' limits: a bookmark keeps the message as it was saved (an edit or a delete later
  does not change it); another device's new bookmark shows within a minute (the sdk tells no
  listener of custom account data; follow-up: add `Bookmarks.type` to `AccountDataWatch`, which
  reads the store every 2 s, and drop the minute's reload); a message further back than 1,000 events opens the chat at its
  newest with B18's note. Each bookmark is about 0.5 KB of one event: fine for hundreds.
- [x] Fixed on the way: a new device's store has no account data in its first seconds, not even
  after the first sync. The list read then was empty (seen in a drive right after sign-in: a saved
  message offered "Bookmark" again), and a change made from it could have replaced every bookmark
  on the server. MatrixCore now reads the event from the server while the store has none, and a
  change throws if that read fails (`testANewDeviceKeepsTheBookmarksSavedBefore`, which failed
  before the fix with "a new device lists the bookmarks saved before: []").
- [x] The same risk, not fixed: Customize for Me's names, Archive and Delete
  (`com.ramimaalouf.multiplexer.chats`) and the frequent emojis read only the store, so a change in a
  new device's first seconds could replace the account's others. The same server read would fix
  them (`accountDataOnServer` in `Bookmarks.swift`). (2026-11-03: every change of the account's own
  data, the reminders and bookmarks too, starts from `accountDataForChange` (`AccountData.swift`):
  the store's event, else the server's, and a failed read throws. `testANewDeviceKeepsTheAccountDataSavedBefore`
  failed before the fix with "the emoji counted before is gone: ["🦉"]" (a new device's count
  before its first sync); names, archive and reminders made right after the first sync kept the
  others even before the fix, as the store had the account's data by then. Another device's
  bookmark now tells the list through the account's data watch, which also watches reminders; the
  minute's reload is gone (`testAnotherDevicesBookmarkShowsWithinSeconds`: 2.0 s; before, never).)
- [x] Share a text, photo, file or video (media downloaded first, under its file name).
- [x] Forward a text, photo, file or video to one or more chats from a sheet with search; media is
  not uploaded again (`testAForwardedTextPhotoAndFileArriveInAnotherChat`).
- [x] Edit your own text ("Editing" bar with Cancel; the other sees "Edited") and Delete for
  everyone ("Message deleted" for both and in the list) (`testAnEditAndADeleteReachTheOtherPerson`).
- [x] The reaction bar's "+" opens a sheet: half height to full, search, "Frequently used" from the
  account (`io.element.recent_emoji`, with Reset), all 1,906 emoji by group with 9 tabs.
- [x] Long press on photos, files, videos, stickers and large emoji too.
- [x] Swipe to reply on photos, files, videos and stickers; Copy for a photo. (2026-11-03: `details.contract`'s
  `SwipeReply` holds the tap, the long press and the swipe on one node, as Exact's iOS host keeps a touch for
  a press inside a swipe; the media components only draw. Copy writes the original photo as a PNG with
  `@exact/clipboard` (Exact's image clipboard, from data code; no native code). Drives with real touches:
  each kind swipes to a reply with its quote, and still opens and holds.)
- [x] The list says "Message deleted" only for a chat opened since launch (the SDK leaves deleted
  messages out of a room's latest event). (2026-11-03, branch `work/list-freshness`: MatrixCore keeps
  the newest message each row showed (`latest-messages.json` in the account's store folder); a
  latest event older than it means it was deleted, so the row says "Message deleted" with its
  sender, the chat never opened, and still after a relaunch (`testTheListSaysMessageDeletedWithTheChatNotOpened`,
  which fails without the fix). The time stays the message before's, as the SDK orders the list by
  it. Not caught: a message that arrived and was deleted while the app never showed it. Drive,
  dark: `.exact/fresh/delete-before-dark.png`, `delete-after-dark.png`.)
- [x] Rami (2026-11-03) ok to all; to build: hide Edit and Delete after the limits. Mark as Unread marks the whole chat; no "Forwarded" label (Matrix has none);
  hide Edit and Delete after WhatsApp's limits (about 15 minutes, about 2 days); skin tones.
  Done 2026-11-03 (branch `work/choices-followup`): in a WhatsApp chat, Edit shows for 15 minutes
  and Delete for 48 hours, from the message's time and the app's clock (`limits.ts`,
  `bun test ./limits.test.ts`; drives at +20 min and +49 h, `.exact/choices/menu-whatsapp-*.png`).
  mautrix-whatsapp v0.2610.0 declares both (`EditMaxAge` 15 min, `DeleteMaxAge` 2 days) and
  bridgev2 refuses an older edit. mautrix-meta (Instagram) declares an edit limit and 5 edits
  at most but no delete limit; other networks keep no limit until checked. No skin tones.

**Dependencies:** T2.13. **Scope:** M

### B15 The chat's details as in Beeper

**Description:** From D9: what Beeper shows inside a chat and ours does not yet.

**Acceptance criteria:**
- [x] A "New" line above the first unread message; a chat with more unread messages than fit
  opens at it, as Beeper does, without marking read. (2026-11-03, `details.contract`.)
- [x] A jump-to-latest button with the unread count ("11 ↓"), the arrow alone at 0.
- [x] "Seen by A, B" under the newest message in a group, "Seen 12:09 AM" in a DM, "Delivered"
  under your own until it is read (`testSeenByAfterTheOtherReadsAndTheFirstUnreadMessage`).
- [x] Day labels: one header per day or gap of an hour, "Today 9:41 AM", the weekday in the last
  week, then the date.
- [x] Emoji-only messages (1 to 3) large, with no bubble; stickers as pictures
  (`testAStickerIsShownNotDropped`).
- [x] Links you can tap, in Safari's in-app view.
- [x] Fixed: a reply's quote showed its sender's raw id (`testAReplysQuoteNamesItsSender`).
- [x] The jump count is the chat's whole unread count, not exactly the messages below the view;
  no "New" line when the first unread message is older than the 20 loaded. (2026-11-03: the count
  is the unread messages below the "New" line not yet in view (each row's `intersect`); it falls
  as you scroll down, reaching the newest message clears it, and new ones that come while you read
  older ones add to it. With more unread messages than the first page, MatrixCore pages back once
  to the read receipt, at most 300 events, and the chat opens at the line with 8 read messages
  above it; older messages do not load until the line is placed. Test
  `testANewLineFurtherBackThanTheChatLoads`.)
- [x] Stickers and large emoji have no swipe to reply or long press (B14's area). (2026-11-03: a sticker
  swipes and holds through `SwipeReply`; a large emoji already did, in the text bubble's box.)
- [x] Rami (2026-11-03): keep the "New" line, in-app Safari, one header per gap, typing later; to build: "Sent" instead of "Delivered". Was: open at the "New" line (built) or at the newest; "Delivered" means our server
  has it, not WhatsApp ("Sent" instead?); links in Safari's in-app view or the Safari app; one
  header per gap; the typing indicator now or later.
  Done 2026-11-03 (branch `work/choices-followup`): "Sent" (`.exact/choices/sent-now.png`).

**Dependencies:** T2.13. **Scope:** M

### B16 Play voice notes, one speed everywhere

**Description:** Topic 16 (and the voice part of T2.11). A voice note shows play, a waveform,
the length and a speed chip (1x, 1.5x, 2x). Rami: "it should be consistent everywhere ... a
user setting". Beeper keeps the speed per note; ours keeps one speed for the whole app.

**Acceptance criteria:**
- [x] A voice note plays; the waveform shows progress (the app draws the bars: Exact has no view
  for a received waveform). (2026-11-03, `voice.contract`.)
- [x] Changing the speed on any note changes it on every note, and the app remembers it. Videos
  keep their own normal speed (Rami). (`state voiceSpeed = 1 persist`.)
- [x] Transcribe (2026-11-03, from "Later"): a held voice message offers Transcribe; Apple's on-device recognizer
  (`@exact/speech-recognition`, `processLocally`, no cost, nothing leaves the iPhone) turns it into text in the
  iPhone's language, shown under it and kept across launches by its sound file's name (`transcribe-members.contract`).
  Under a drive the package hears nothing, so the app was driven to "No speech in this voice message."; on this
  Mac the same engine transcribed a spoken Ogg Opus clip correctly. Left for Rami's iPhone: one real voice note
  (and whether Arabic notes need the language chosen).

**Dependencies:** T2.13. **Scope:** M

### B17 Record a voice note

**Description:** Topic 15. Rami (2026-11-02): "do the same as most chat apps": tap to start, tap
to finish, then listen to it and send it. No pause. It goes out as a voice message, so WhatsApp
shows a voice note.

**Acceptance criteria:**
- [x] Tap the voice button to start, tap to finish (`@exact/recording`; the microphone permission).
  (2026-11-03.)
- [x] Before sending: play the draft, then send it or delete it.
- [x] A voice note sent from the app is an `m.audio` voice event (`audio/ogg` Opus, waveform), so
  WhatsApp's bridge shows a voice note (`testAVoiceNoteSentByOneReachesTheOther`).

**Dependencies:** B10, B16. **Scope:** M

### B18 Search all chats

**Description:** Topic 08: "also very powerful". The bottom bar's search button turns into a
search field at the bottom, with the keyboard up. Before typing: recent chats and recent
searches. Above: Images, Videos, Links, Files, Drafts.

**Acceptance criteria:**
- [x] Results in this order (Rami): chats by name (`.fuzzyMatchRoomName`), then messages (the
  SDK's local search index), then links. (2026-11-03, `SearchTests` and `search.contract`
  sections.)
- [x] Check where iOS 26 puts Exact's search field. If not at the bottom, draw our own.
  (2026-11-03: UIKit puts a route header field at the bottom but with no close event; the app
  draws `SearchBar` in a glass bar at the bottom.)

**Dependencies:** B3. **Scope:** L

### B19 Search in one chat

**Description:** Topic 12. From the chat info page: a search for this chat only, with Images,
Videos, Links, Files, Audio and Bookmarks.

**Acceptance criteria:**
- [x] Text search in one chat (the SDK has none per chat: filter B18's results by chat). The
  info page's Search turns the page into the search in place, as Beeper's: the bar's title names
  the chat, the field at the bottom says "Search in <chat>" with the keyboard up, and X (in the
  bar or beside the field) turns it back, the page fading in. Words find the chat's messages from
  the index (it reads 30 pages of every chat's results, as the SDK has no search per chat), each
  row with its sender's picture and name, then its links. A found message closes the page and
  opens the chat at it, marked (B18's jump). (2026-11-03, `chat-search-members.contract`,
  `search.contract`'s `ChatSearchResults`, `info.contract`'s slot, MatrixCore `Search.swift`.)
- [x] Pages per kind (a timeline filtered by message type; links found in the text): Images,
  Videos, Links, Files and Audio (voice messages and audio files, with their length). Photos
  and videos come from the info page's media timeline; files, links and audio from a timeline
  of their own message types, kept for one chat at a time, paged back once (at most 20 pages of
  50 events, from this device's cache and then the server). So a photo or file is found by its
  type, not by its file name as across chats, and a voice message too, which the index does not
  know. Words typed on a kind's page narrow it by the start of a word (text, file name, link).
- [x] Bookmarks: a sixth kind, the chat's saved messages (B14's list, the same rows without the
  chat's picture); words narrow them by the start of a word (text, file name, sender). The six
  kinds' names are a size smaller, and three to a row at the accessibility text sizes. A tap
  closes the page and opens the chat at the message. (2026-11-03, `search.contract`.)
- [x] Gate: MatrixCore `SearchTests` 7 passed (new: `testOneChatsMessagesAndKinds`), `ChatInfoTests` 5 passed, the
  whole suite passed but for `testFrequentEmojisCountReactionsAndReset`, which failed on `main` too (see
  "Known failing test" below, now fixed); `bun test` 7
  passed (new: `search.test.ts`); drives as `@test1` in light, dark and the largest text size,
  `check both` clean; `verify ios` clean (2026-11-03). Screenshots in `apps/multiplexer/.exact/b19/`.
- Fixed on the way, in the all-chats search too: a link row's time wrapped under the chat's name
  (the name's basis left no room beside the link's button), and the bar's, kinds' and file rows'
  symbols grew past their circles at the largest text size (now a text style with a cap).

**Dependencies:** B18, B20. **Scope:** M

**Known failing test (found 2026-11-03, during B19; fixed 2026-11-03, branch `fix/frequent-emoji-test`):**
`MessageActionsTests.testFrequentEmojisCountReactionsAndReset` failed on `main` about one run in two. The
counting was right; the test raced the sdk. It took a reaction back while it was still being sent: the
sdk then shows the server's copy again for about a second, until its redaction lands (seen: gone at
0.5 s, back at 1.1 s, gone at 1.8 s). A toggle in that second takes the reaction back again instead of
adding it, so the second 🎉 did not count. Now the test takes back only a reaction the server has, and
toggles again once it is gone; MatrixCore counts a reaction from the sdk's answer (`toggleReaction`
returns true when it added one), not from its own copy of the timeline. 8 runs in a row passed (before:
a failure in the second); `MessageActionsTests` 4 passed; every other MatrixCore test passed once (a full
run during a short server outage, then its failed tests again under the lock: 21 passed). Not fixed, as it is the sdk's: in the app, a reaction taken back within
about half a second shows again for about a second. Also: two MatrixCore runs at the same time as the
same test users time out on "the first sync"; run one suite at a time. Every conversation
holds a lock around each run (agreed 2026-11-03): `until mkdir /tmp/mx-matrixcore.lock 2>/dev/null; do sleep
10; done; <the run>; rmdir /tmp/mx-matrixcore.lock`. Do not wait with `pgrep`: two waiters see a quiet moment
at once, and `pgrep -f "xcodebuild test -scheme MatrixCore"` in a shell loop matches the loop's own command line.
**It came back (2026-11-04), with another cause, now fixed (branch `work/emoji-test`):** it failed again,
also on `main`, with "this account's reactions are [:]". A diagnostic showed the test's message id no longer
found the message: the sdk had replaced its timeline item under a new id (40 became 47) while the event
stayed the same, and `toggleReaction` returned silently for an id it could not find, so every later toggle
did nothing. The app had the same bug (a reaction tap could do nothing). MatrixCore now remembers each
item's event and finds a replaced item by it; a message truly gone throws `MatrixCoreError.noMessage`. Before the fix: 3 failures in 3 runs; after: 3 passes in a row under one hold of the lock, a fourth in
`MessageActionsTests` (5 passed), and `AccountDataTests` 2 passed.

**Fixed on the way (2026-11-03, during Bookmarks): a crash at launch.** A relaunch, signed in,
crashed in the sdk's room list (`RoomList.entriesWithDynamicAdapters`, `EXC_BAD_ACCESS`) two
launches of two: `startSync` checked `syncService == nil` and then awaited, so the list, Send
Later and Bookmarks, which all ask for the rooms at launch, could each start a sync service and a
room list. The start is now one shared task (`MatrixAccount.syncStart`). Three launches after the
fix, no crash in any drive since.

### B20 The chat info page

**Description:** Topic 11: "I love the animation of it opening and I love all the things that
you can see in here". Opened from the top bar's picture and name (B9) with the zoom transition
(`navigationSource`).

**Acceptance criteria:**
- [x] It zooms out of the top bar's capsule and shrinks back on close. (A Simulator recording
  under `--timing platform`: `apps/multiplexer/.exact/b20/zoom-open.png` and `zoom-close.png`.)
- [x] Picture, name, "WhatsApp Group · 7 members" (Rami, 2026-11-03: "·") (or the network for a DM); Search, Archive,
  Low Priority (or Unpin) and More; Media; Members with Add member. (`info.contract`,
  `info-members.contract`, `info.ts`, `modules/apple/Info.swift`, MatrixCore `ChatInfo.swift`.
  The member count leaves out the bridge's bot. Media: the chat's newest photos and videos from
  a timeline of its own, four, then up to 40 at "See More"; a tile opens the photo or video
  viewer, zoomed out of it. Members: six by name, "See All" for the rest. Search opens the
  search in this chat (B19). Add Member shows only in plain Matrix groups where you may invite; a
  bridged group says "People join this group on WhatsApp", as Matrix cannot add someone there.
  A DM shows no members' list.)
- [x] Edit: Edit Group Info (name and picture, for groups you may change); Customize for Me (a
  name only you see, in the account's data `com.ramimaalouf.multiplexer.names`, so it follows the
  account to its other devices; the list, the chat bar and the forward sheet show it, and the page
  says what everyone else sees; "Use the Chat's Own Name" takes it away).
- [x] More: Pin, Mark as Read (or Unread, which leaves the chat as the chat bar's does), Mute,
  Delete (with the list's alert). Jump to Date: the SDK has none (jump to a message works), so it
  is left out. Remind Me: in More, "Remind Me…", or "Clear Reminder" with the reminder's time under it (2026-11-03).
- [x] Bookmarks: a row under the four buttons with this chat's count; it opens the chat's own list
  (B14's), where a tap closes both pages and opens the chat at the message. (2026-11-03,
  `info.contract`.)
- [x] A member's own page (2026-11-09, `MemberPage` in `info.contract`, route `member`): a tap on
  a member's row in the info page, or on a sender's picture beside their group message, opens a
  full-screen page in the info page's own layout — picture, name, their network (a Matrix member's
  id; a bridged one shows the network name instead) — with a "Message" button that opens the
  direct chat (Matrix members that are not you only; it reuses the conversation machinery's
  `startConversation`, and the page becomes the room itself so no second room stacks: `openRoom`
  reads the first room entry). Verified end to end on the iPhone simulator as @test1: sender face
  and members' row in "CLI coverage A" open "@test2"'s page, "Message" lands in the existing DM
  "Multiplexer inbox test DM". Exact findings 163 to 165.
- [x] Message expiry: last of all (Rami: keep it, "not urgent"); see "Later". (2026-11-03: the info page's
  "Disappearing Messages" section shows the chat's timer and a menu of the timers its network takes (WhatsApp:
  24 hours, 7 days, 90 days), read from the bridge's `com.beeper.room_features` and set as
  `com.beeper.disappearing_timer`, which the bridge passes on; no row for a plain Matrix chat. MatrixCore
  `MessageExpiry.swift`, `testAMessageExpiryIsReadSetAndCleared`. In Rami's WhatsApp chat with himself (a test
  chat) the timer was set to 24 hours and back to Off at about 19:25 local time: Rami checks that WhatsApp showed
  both changes.)
- [x] Gate: MatrixCore `ChatInfoTests` 5 passed and the whole suite 43 passed (1 skipped);
  drives as `@test1` in dark, light and the largest text size, `check both` clean on the page and
  its sheets; `verify ios` clean (2026-11-03). Screenshots in `apps/multiplexer/.exact/b20/`.

**Dependencies:** B9. **Scope:** L

### B21 The "Inbox" title menu, and Settings

**Description:** Topic 02. The title "Inbox" opens a menu: Select Chats, Merge Chats, Settings.
Settings holds Sign Out (it leaves the chat list's top bar) and the voice note speed.

**Acceptance criteria:**
- [x] The title "Inbox" (with a chevron, at the top left, as Beeper's) opens UIKit's pull-down
  menu: Select Chats, Merge Chats, Settings. (2026-11-03, `inbox.contract`, `TitleMenu`.) The
  system bar's large title cannot open a menu in Exact (finding "a large title cannot open a
  menu"), so the inbox draws its own title row (`navigationBar="none"`): it no longer collapses
  on scroll. The inbox's title says "Inbox" instead of "Chats" (a network's name when the sheet
  chose one, as before).
- [x] Settings (`settings.contract`), in the grouped style: the account (picture or initials,
  name, Matrix ID), Voice Messages' Playback Speed (1x, 1.5x, 2x: the same `voiceSpeed` as the
  chip on a voice message), Sign Out in red with the existing confirmation, and the app's
  version under it. Sign Out left the inbox's top bar. MatrixCore's `ownProfile()` reads the
  name and picture (`Profile.swift`).
- [x] Select Chats opens the selection mode (B22). Merge Chats stays greyed pending its design decision.
- [x] `settings.test.contract`: Settings opened by its path (a test cannot sign in) changes the
  speed and keeps it across a reload. Drives as `@test1`: the menu, Settings, the speed shown on
  every voice message in a chat after a relaunch, Sign Out back to the sign-in screen; `check`
  clean in dark, light and the largest text size (`apps/multiplexer/.exact/b21/`, gitignored).
  `verify ios` clean.
- [ ] After Sign Out, the sign-in screen's title shows small until the next launch (Exact
  finding "a large title comes back inline"). Still seen on 2026-11-04 in light, dark and the largest text size
  (`.exact/ui/before/2-signout-*.png`). Exact PR #1410 fixes a minimal app's path (a pop, then the change in place),
  not this app's: with it and a second local Exact change (the stack rebuilt), the title still came back inline. A trace
  showed the bar already shown, 54 points tall, when the signed-out route arrives, with none of Exact's bar-showing
  steps run. Stopped after three tries; it needs the Exact team or a closer look at how the route is rebuilt.
- [x] A picture on the account: `@test1` has none, so only the initials were seen. (2026-11-03: `@test1` has a
  picture now; Settings shows it in its circle, `check both` clean: `apps/multiplexer/.exact/b21/account-picture.png`.)

**Dependencies:** none. **Scope:** S

### B22 Select Chats

**Description:** From "Later" (B7, B21), started 2026-11-03 at the coordinator's hand-off ("continue
until everything is done"). Act on several chats at once, as Messages' and Beeper's select mode.

**Design (assumptions; no Beeper video of this mode exists, so Messages and Mail lead):**
1. Two ways in: the title menu's Select Chats (no chat chosen), and a chat's long-press "Select Chat",
   first in its menu as Beeper's "Select chat" (that chat chosen).
2. The mode: the title says "Select Chats", then "N Selected", with Done at the right. Each row shows a
   circle at its leading edge, the accent's filled check when chosen; a tap chooses or lets go, and
   the long press is off. Pinned pictures get the same mark at their corner. At the accessibility
   text sizes the mark takes the picture's place, so names keep their width.
3. The floating bar becomes the actions' bar: Archive (Unarchive in the Archive), Mark as Read (when
   any chosen chat is unread, else Mark as Unread), Mute (Unmute when all are muted), More (Move to
   Low Priority or to Inbox, Pin or Unpin), and Delete in red with an alert ("Delete 2 Chats?").
   With nothing chosen they are off. While an action waits, selection and its buttons are disabled
   and a spinner says "Updating chats". Success ends the mode; failure keeps the selection and
   shows a retry message, including that some chats may already have changed.
4. MatrixCore `change(roomIds:_:)`: Archive, Unarchive and Delete write the account's marks once
   for all; the others go chat by chat in the chosen order (so pins keep it); every chat is tried.

**Acceptance criteria:**
- [x] `testSelectedChatsChangeTogether`: each action reaches every chosen chat, here and on another device.
  Passed in 90 s on 2026-11-03 (`~/.mx-logs/select-core.log`).
  Rechecked after merging the latest main (including message expiry): passed in 88 s
  (`~/.mx-logs/select-core-integrated.log`).
- [x] Drives as `@test1`, dark, light and the largest text size: both ways in, choosing, each action,
  Delete's alert; real menus with `--touch platform`; `check both` clean but for the floating bars
  over a scrolled list (as the inbox's own bar). `verify ios` clean.
  The final integrated `verify ios` also passed all 6 tests, both schemes and the largest text
  checks, including its fresh native build (144 s; `~/.mx-logs/select-verify-integrated.txt`).
- [x] A simulated server refusal reproduced the old mode closing without a visible error. The fixed
  drive kept its selected chat and showed the retry message. The fault was removed afterward.
- [x] The selection title has an opaque background: scrolled chat text no longer shows through it.
- [x] Merged timeline verification finished successfully: 22 tests, 1 intentional fill-room skip,
  0 failures, in 903 s (`~/.mx-logs/merged-timeline2.log`). The interrupted earlier run is not
  verification evidence. Do not shut down another conversation's simulator.

**Dependencies:** B7, B21. **Scope:** M

### UI review as `@test1` (2026-11-04)

The inbox, a chat, its info page, Settings, the filter sheet, Select Chats and a merged chat, each in light, dark
and the largest text size, with `check` (`apps/multiplexer/.exact/ui2/survey/`, gitignored).
- [x] Fixed in the app: Settings' "Notifications" broke into syllables at the largest size beside "Turn On" (the row
  now wraps; `check` clean on Settings in all three); Select Chats' row said only the name (now its networks too).
  Integrated into main from `7e05b02` and `c56f5a2` on 2026-11-04.
- [x] A preview whose sender is a bare Matrix id spilled at the largest size. Later accepted the wrapping patch
  in `dc70b9a`. Inbox checked before integration; Select Chats checked on integrated head `1a38b7c` in light
  and dark at the largest system text size. Display screenshots: `.exact/preview-select-largest-{light,dark}.png`.
- [ ] Only Exact can fix (feedback files): the line above a plain list's first row (finding 49); Select Chats' lines
  start under the pictures, not at the names as the inbox's do (the host decides where a row's line starts; moving
  the mark into the row's picture slot changed nothing); `check` calls the rows under the app's bars overlaps
  (finding 55; the inbox's title over the rows under iOS's own soft edge too), and once read a bubble inside the
  bar's fade as a card that does not show.
- Otherwise clean: the info page, Settings and the filter sheet read "no findings" in all three; the inbox too.

### R11 Link preview cards (iPhone review, 2026-11-05)

**Description:** `tasks/reviews/20261105-iphone-video-feedback.md` R11: Beeper shows a card (picture,
title, site) for a shared link; we showed an underlined URL. Rami (2026-11-05): "let's get these fixed".

**Acceptance criteria:**
- [x] A link with a preview shows a card in its bubble, as Messages and Beeper: the page's picture
  across the bubble (its shape kept, up to a cap), the title (3 lines at most) and the link's own
  site. A message that is only the link shows the card alone; a text with a link keeps its text, the
  card under it. (2026-11-05, branch `work/link-previews`: `details.contract` `LinkBalloon`,
  `links.ts`, `links-members.contract`, `modules/apple/LinkPreviews.swift`.)
- [x] Safe: the site on the card comes from the link, never from the page, and a tap opens the
  message's own link (B15's in-app Safari), so a page cannot name another site than the one it opens.
- [x] Fetched on the phone with Apple's LinkPresentation (`LPMetadataProvider`), never the server's
  `preview_url`, so a link in an encrypted chat does not go to the server. The page sees the phone's
  address, as Safari would.
- [x] Only the rows on screen fetch (the first row in view and the twelve after it; the newest at
  the chat's end). Drive: at the end all 5 links were in the fetch list; scrolled to the top, none.
- [x] Kept on the device (`matrix-media/link-<hash>.json` and `.jpg`), so a reopened chat shows its
  cards at once (5 kept previews before any fetch in a drive). A page that gives nothing keeps the
  plain link and is tried again after a day; Sign Out deletes them with the other pictures.
- [x] A card keeps the bubble's gestures: a link-only card is a `SwipeReply` (tap opens, swipe
  replies, long press holds), and the held copy is the card. Real-touch drives: swipe started a
  reply, long press opened the menu over the lifted card, tap ran `openLink`.
- [x] Checked as `@test1` with links from `@test2` (apple.com, Wikipedia, example.com, example.org)
  and one of `@test1`'s own: dark, light, the largest text size and Reduce Transparency;
  `bun test` 12 passed (new `links.test.ts`), `verify ios` clean. Screenshots in
  `apps/multiplexer/.exact/links/` (gitignored).
- [ ] Limits: the in-app browser does not show in a drive's screenshot (the same for a plain link);
  the tap's request was seen in the log. A text with a link and a card opens from the link in its
  text, not from the card (a box takes no tap; finding 90's press-in-swipe). example.org could not be
  resolved on the Simulator, which showed the failure fallback; example.com's page gave no title or
  picture to LinkPresentation.
- [ ] Seen on the way, not R11's: in dark, the chat title's capsule over a white picture reads 3.8 to
  4.4:1 (`check`; R07's bar material).
- [x] Own text is white again (2026-11-06, the coordinator for Rami, D9: Messages writes white on its
  blue): white on any accent unless white is under 3:1 there, then black (yellow `#ffcc00`, mint).
  Bubbles, link cards' title and site, and filled buttons (`onTint`) follow it (`appearance.ts`,
  `appearance.test.ts`). `check` had read a bubble as white while it drew black: the paragraph had
  no colour of its own (only its runs had), so `check` measured the default label; the paragraph
  now carries its runs' ink. Drives: blue and purple white, yellow black, dark and light
  (`.exact/links/white-*.png`). Then (the coordinator, 2026-11-06): own bubbles, the Settings
  preview and the unread badges are drawn on `bubble`, the accent mixed toward black (the same hue)
  just enough for white to reach 4.5:1, at most 25% (blue `#0072ef`, purple `#a64ed3`, pink
  `#e2284b`); a light accent that would need more keeps its colour with black (yellow, green,
  orange, teal). The accent itself stays for buttons, links and the swatches. `verify ios` clean
  (`.exact/links/shade-*.png`).

### Later

Coordination (2026-11-04): Rami resumed feature work using GPT-6 Astra and GPT-6.1 Sol.
The `work/labels` conversation alone owns finishing Labels, including useful changes from
the preserved `work/labels-finish` branch. `work/later-camera` finishes Communities, Requests,
New Space and the preview sender fix. The Exact lane completes its UI/accessibility review.
The push lane returns to work possible before P3.0. Each lane reports tested commits for
serialized integration into `main`; no duplicate Labels implementation continues.

Rami wants these, after the tasks above (2026-11-02):
- Labels: a named group of chats, shown as a filter in the sheet, with Create Label (the same
  tag way as Archive, B8). "Not a requirement."
  - Implementation in `work/labels`: private account data, create/rename/delete, multiple labels per
    chat, single and selected-chat assignment, and filters across Inbox, Archive and Low Priority.
    Merged chats expand to their underlying rooms; hidden chats stay excluded.
  - Core proof: both `LabelsTests` passed in 106.185 s under the shared lock on MX select
    (`/tmp/mx-labels-core2.log`). Covers two devices, privacy, validation, unread/network filters,
    hidden and merged chats, and preserving chats when a label is deleted.
  - Before main integration, `verify ios` passed 8 tests, light/dark and 10 largest-text screens
    (`/tmp/mx-labels-verify3.log`). Authenticated test-user creation was checked visually.
  - Main `cebda48` incorporated as `a35625b`; retained network-aware selection accessibility and
    notification wrapping. Renamed the Labels action to avoid colliding with main's `chooseLabel`
    accessibility helper. Integrated verification passed in 98.9 s: 8 tests, both appearances,
    10 largest-text screens (`/tmp/mx-labels-integrated-verify.log`).
  - Review receipt `20261104-112257-e7801688`: four confirmed P2s. Applied bulk placement actions
    based on selection and blocked picker toggles during membership refresh/failure. Reproduced
    the bulk Archive bug before fixing it; afterward Unarchive appeared and restored the test chat.
    Pin metadata and concurrent account-data writes are fixed, with regression tests and a scoped
    follow-up review finding no new actionable defects.
    Assigned a label through Select Chats and inspected the checked picker screenshot. Signed out
    successfully (`/tmp/mx-labels-signout.log`); MX select shut down while another lane holds the lock.
  - Integrated main `8904255` as `673efb5`. Combined core selection: 38/39 tests passed;
    Labels 10/10, AccountData 2/2, Communities 8/8 and SessionStore 11/11 passed. One ChatActions
    test failed its muted-archive assertion and reply-preview wait. Preserved evidence:
    `/tmp/mx-labels-combined-core.xcresult` and `/tmp/mx-labels-combined-core-preserved.log`.
  - Isolated main `8904255` and dirty branch copies each passed the unchanged focused archive test
    once and diagnostic repeats twice. Server history proves the failed reply-preview expectation
    assumed the wrong order: Answer arrived 18 ms before the queued Mine too event, so Mine too
    was correctly latest. Replaying preceding AccountData and ChatActions tests with diagnostics
    passed 10/10 on both versions. Repeating the original sequence 12 times reproduced the muted
    archive failure on both baseline (iteration 6) and branch (iteration 2): the third archive still
    sampled Mine, then Elsewhere arrived and removed the mark before Quiet. Logs and xcresults:
    `/tmp/mx-labels-baseline-archive-stress` and `/tmp/mx-labels-branch-archive-stress`.
  - Corrected the test prerequisites, preserving immediate inbox assertions and existing wait
    limits: observe the same remote event ID on both devices before re-archiving; observe exact
    Elsewhere before the muted phase; assert archived/muted preconditions; await Mine too's server
    acknowledgement before Answer. Preview timestamps were unsuitable: one retained local time
    59 ms later than the server event. No production archive behavior changed. The corrected
    event-ID sequence passed 12 repetitions in 147.522 s, without diagnostic core logging
    (`/tmp/mx-labels-branch-archive-event-stress.log` and `.xcresult`). The exact worktree test also
    passed in 99.199 s (`/tmp/mx-labels-final-archive-event.log` and `.xcresult`). Committed as
    `af5c49e`; scoped review `archive-final-673efb5-cddc757-20261104T181929Z` found no defects.
  - A separate isolated
    send-queue pause probe crashed in the SDK's `enableSendQueue(false)` before testing the archive
    hypothesis (`there is no reactor running`); neither crash is archive evidence. Its four test
    devices signed out through recovered test-device sessions (`/tmp/mx-labels-probe-signout.log`).
  - Final authenticated drive covered rename, duplicate-name validation, assignment/removal,
    filtering and deletion while preserving the chat. Dark and largest-text picker/editor screenshots
    are in `apps/multiplexer/.exact/labels-final/`; the final action reads New Label without wrapping.
    Signed out successfully (`/tmp/mx-labels-final-signout2.log`). Final iOS verification passed
    after that copy change in 93.6 s: 9 tests, both appearances and 11 largest-text screens
    (`/tmp/mx-labels-final-verify2.log`). MX select is shut down. Ready for coordinator integration.
    Exact finding 123 belongs to Labels; 121 and 122 belong to Later. Feedback stays local.
  - Final coordinator integration of the whole branch `2b55caf`: all 39 combined core tests
    passed, no failures or skips, in 1062.9 s on MX main under the shared lock. This includes
    all 8 ChatActions tests with the corrected event prerequisites. Evidence:
    `/tmp/mx-main-labels-2b55caf-core.log` and `/tmp/mx-main-labels-2b55caf-core.xcresult`.
    Integrated app/core sources are identical to the lane's final tested head; contract build
    returns `[]`. The lane's 9 passing iOS tests and 11 largest-text screens are retained as
    the UI verification. No production archive semantics changed.
  - Storage limits: same-field writes use server order; simultaneous duplicate-name creates
    both survive; multi-room assignment can partially succeed and be retried. If the change
    marker fails after fields are written, another device may retain its cache until a later
    marker or a new session. Older builds cannot read the new field overrides.
- Camera in the + panel: a built-in camera. Done 2026-11-03 for photos ("L1" below).
- Remind Me: a reminder to answer a chat later (B7, B20; a Reminders row in the sheet). Done 2026-11-03:
  - Kept in the account's data (one global event, `com.ramimaalouf.multiplexer.reminders`, as Customize for Me's
    names), so the account's other devices see the reminder and the Reminders row; no bridge reads it. MatrixCore's
    `Reminders.swift`: `setReminder`, `clearReminder`, `reminderList`, and `RoomSummary.reminderAt`.
  - The notification is this iPhone's (`@exact/notifications`): "Reply to <chat>" at the time, tag `reminder-<room>`;
    a tap opens the chat (checked with a relaunch that hands the app the tap). The first Set asks for the permission.
    On each list load, `app.ts` (`syncReminders`) posts the reminders this iPhone has not scheduled (when the
    permission is given) and takes away the notifications of reminders that ended, even on another device; what it
    scheduled is kept in `app:/data/reminders/scheduled.json`.
  - Done: your own message in the chat, newer than the reminder (sent from any of the account's devices), takes the
    reminder away; another person's message does not. Clear Reminder too.
  - The filter sheet's Reminders row (after Archive, an alarm clock, the number of chats) shows the chats with a
    reminder from every list; each row says "Reminder Tomorrow at 9:00 AM", in the accent once it is due.
  - Driven as `@test1` (2026-11-03): set from the long-press menu and from More (Tomorrow, and a picked time: Nov 5,
    2:30 PM gave `showTrigger` 1793907000000); the Reminders list held the chat; an answer in the chat emptied it
    ("No Reminders"); Clear took the notification away. `check both` clean on the sheet, the filter sheet and the
    list, at the default and the largest text sizes. `verify ios` clean.
  - MatrixCore `RemindersTests` (as `@test1` and `@test2`, under the lock): 3 passed. A reminder shows at once, reaches
    a second device of the account and not the other person; their message leaves it; your answer ends it on both
    devices and in the account's data; Clear takes it away.
- Merge Chats: one person on two networks as one chat (B21). Built 2026-11-03 as Way A, the switchable chat (the
  coordinator's choice under Rami's "continue as you see fit"; plan.md's log). What is built:
  - Merge: the title menu's Merge Chats, or Select Chats' More > Merge Chats with two or more chosen. A sheet: the
    name (the first chat's at first), the chats (search by name; a chat in a merge is not offered), and the default
    network (a radio among those picked). Merge needs two chats and a name.
  - Kept in the account's data (`com.ramimaalouf.multiplexer.merges`), the default with it, so the account's other
    devices show the same merged chat; MatrixCore's `Merges.swift` (`merge`, `unmerge`, `roomsOf`, the list's fold).
  - The list: one row, `merge:<id>`, with the merge's name, every network's logo on the picture, the newest message,
    the unread counts added; it shows under each of its networks, and its rooms are in no list of their own. Every
    chat action on it (Archive, Low Priority, Pin, Mute, Mark as Read or Unread, Delete, Select Chats' actions) acts on
    each of its rooms; Remind Me is on the room it opens.
  - Opening it: the room of the other person's newest message, else the default. The chat bar shows the networks as
    tabs under the name; a tap shows that network's chat. Each network's chat is the room it was, so every chat
    feature works as before.
  - Unmerge: the info page's More > Unmerge; the rooms show as their own chats again.
  - Checked (2026-11-03, as `@test1`): merged the "Multiplexer bar test" WhatsApp and Instagram chats from the title
    menu and from Select Chats; the row showed both logos; the chat opened the WhatsApp room and the Instagram tab
    showed the other in place, Back to the list; Unmerge in More brought both rows back. `check both` on the sheet clean;
    on the chat at the default and largest sizes no overflow, size or clipping finding; the overlaps and dark contrast
    it reports there are the floating bar's own (the same chat unmerged shows the same kinds; Exact finding 55). At
    the accessibility sizes the tabs show the logos only. `verify ios` clean (6 tests).
  - MatrixCore: `MergesTests` 3 passed (two offline; one end to end with a second device of `@test1`, whose first
    sync took 27 s, so that test waits up to 90 s for it); `NetworkFilterTests`, `InboxTests`, `RemindersTests` and
    `ChatActionsTests` passed with the change (one ChatActions test failed once and passed on its rerun).
  - Not done: Beeper's suggestions (same phone number or name), and renaming a merge (unmerge and merge again).
  - The design notes below were written before the choice.
  - What Beeper does (its help page, "Merge chats getting started guide"; our recording shows only the greyed menu
    row): Inbox menu > Merge Chats > pick the chats > a name and a default network. The merged chat replaces its chats
    in the list as one row; its unread count is their sum; Mark as Read, pins and labels act on the whole. Inside, one
    timeline of all their messages by time, with a network mark between messages, one "New" line and one combined
    receipt. A reply goes on the network of the newest incoming message (else the default chat after 30 minutes), and
    the composer can pick a network. It suggests merges by the same phone number, email or two-word name. Unmerge:
    the chat's info > Manage > Unmerge. Merges follow the account to its other devices; the default network does not.
  - Sound with Matrix: yes. Matrix has no link between rooms, so the merge is the app's: one global account data
    event, `com.ramimaalouf.multiplexer.merges` (`{"merges": [{"id", "name", "rooms": [...], "default"}]}`), as
    reminders and names are kept; the account's other devices have it, and no bridge reads it. Each network chat stays
    its own room with its bridge; sending to a room is unchanged. A chat is in at most one merge.
  - Shared by both ways below (MatrixCore `Merges.swift`, about a day): the list folds a merge's rooms into one row
    (the newest message, every network's logo, the unread sum, the merge's name), and the filters and the network
    rows count it once (it shows under each of its networks). Each chat action (Archive, Low Priority, Pin, Mute,
    Mark as Read or Unread, Delete, Remind Me) acts on every room of the merge. The title menu's Merge Chats opens
    a sheet that picks two or more DMs (search by name), then a name and a default network; the info page gets
    "Manage" with Unmerge. No suggestions at first.
  - Way A, a switchable chat (recommended first): the merged row opens the room of the newest incoming message (else
    the default), and the chat bar shows the networks as a small segmented control to switch rooms. Every chat
    feature keeps working as it is, since the open chat is still one room (`openRoom` is in about 115 places in 11
    files). About a day more.
  - Way B, Beeper's combined timeline: MatrixCore merges two live timelines by time and pages each back; every
    message carries its room, and a reply, reaction, edit, delete, swipe to reply, read receipt, "Seen" line, search
    in the chat, media grid, Send Later and the "New" line each act on the message's own room; replying to a message
    switches the sending network to its own. Several days, and a risk to the chat's tested features.
- Select chat: act on several chats at once (B7, B21). Built 2026-11-03, see "B22 Select Chats".
- Transcribe voice notes (B16): check whether the iPhone can do it on the phone, at no cost.
- Communities as filters ("whatever is easiest"): after B4. Done 2026-11-03 ("L2" below).
- Requests and New Space in the filter sheet: look at what Beeper does first. Requests built
  2026-11-03 ("L3" below); New Space was approved and built (2026-11-04).
- Message expiry (B20): the very last.

Not wanted for now: Poll.

### L1 Camera in the + panel

**Description:** Beeper's + panel has "Camera" (report, topic 14). The panel's second row opens
the camera full screen over the chat (`camera.contract`, `camera-members.contract`), with
`@exact/camera`'s viewfinder over `@exact/media-capture`'s track. The shutter's photo joins the
composer's tray as a photo from the library does (the same `attachPhotos` path: made smaller and
upright while the caption is typed, sent with Send). Photos only: Exact's camera takes stills,
and `@exact/recording` records sound only, so a video needs a native module of our own (not
built; ask Rami if wanted).

**Acceptance criteria:**
- [x] The panel shows Camera where the device has a camera (`cameraStatus().available`).
- [x] The camera opens on the back camera; Switch Camera (where there is a front one) and Flash
  (where the camera has a torch; hidden on the front camera); a tap focuses, a pinch zooms.
- [x] The shutter adds "Photo N.jpg" to the tray, stops the camera, and brings the keyboard back;
  Close stops it too. The camera screen is dark in both appearances, as the phone's.
- [x] Camera refused in Settings: "Camera Access Is Off" with Open Settings, and no request.
- [x] The app's own shape `Chosen` holds a picked file or a camera photo (a `Picked` cannot be
  built in Contract; Exact finding 103).

**Verification (2026-11-03, Simulator "MX media", the agent's camera, `@test1`):**
- [x] A drive in "Multiplexer two-person test": + panel, Camera, flip, shutter, a caption, Send:
  the message is a photo (1280×960) with its caption, state "sent".
- [x] Dark, light, and the largest text size: `check` clean on the panel and the camera screens
  (the chat's own overlap findings under the floating bars are known); the refused screen
  scrolls at the largest size.
- [x] `verify ios` clean. No MatrixCore change (sending uses B11's `sendMedia`).
- [ ] **On Rami's iPhone** (the Simulator has no camera; the agent's camera is a still card): the
  permission dialog shows "Takes the photos you send."; the back camera's preview is upright in
  portrait and fills the space between the bars; the front camera is mirrored in the preview and
  not in the photo; the flash fires; tap to focus and pinch to zoom work; the shutter sound
  plays; the green dot goes out after Close and after the shutter; a photo from the camera sends
  to WhatsApp as a photo.

**Dependencies:** B10, B11. **Scope:** S

### L2 Communities as filters

**Description:** Beeper's filter sheet lists WhatsApp communities as rows under the networks
(report, topics 03 and 07). On our server (read only, 2026-11-03) the real account has joined 17 spaces:
each bridge's own space (WhatsApp, Instagram, LinkedIn: every chat of that network, with only
Rami and the bot as members and no `io.element.functional_members`), and 14 WhatsApp
communities (spaces the bridge serves as rooms, each holding 1 to 5 groups; 12 of them sit inside
the WhatsApp space). MatrixCore lists every joined space but the bridges' own as a community
(`Communities.swift`), with its chats from the sdk's space graph (each chat's parent spaces, up
through nested ones). A space of Matrix (no bridge) is a community too. The sheet shows them after
the networks, by name, each with its picture (a rounded square) and its unread chats; choosing
one narrows the list as a network does (`community` state, kept across launches; choosing a
network or a list clears it).

**Acceptance criteria:**
- [x] The sheet lists the communities after the networks, by name, with pictures and unread
  counts; a bridge's own space is not listed; a space with none of the account's chats is not.
- [x] Choosing one shows only its chats (and its pinned chats); the title is its name; the
  capsule shows its picture (or the people symbol).
- [x] A new device lists a space once its first sync has brought it (on the real account, 300 chats:
  about a minute; before that 12 of the 14 showed).
- [x] At the accessibility text sizes a row's count goes under its name, so a long word
  ("WhatsApp") no longer spills (it did since B4). A list preview with one long word (a sender
  shown by its id) breaks instead of covering the count.

**Verification (2026-11-03):**
- [ ] MatrixCore: `CommunitiesTests` (the bridge-space rule, the order, the filter and counts, the
  space graph, and a space of `@test1`'s on a new device), and the whole suite.
- [x] A read-only drive on the real account (no chat opened, signed out at the end): 14 communities, the 3
  bridge spaces left out; Jiu Jitsu Canada lists its 2 groups; `check` clean in dark, light and
  the largest text size.
- [ ] `verify ios`.

Seen on the way (not this task): a WhatsApp group's last sender without a name shows as its id
(`@whatsapp_lid-…:ramimaalouf.com`) in the list's preview, on the real account.

**Dependencies:** B4. **Scope:** S

### L3 Requests and New Space in the filter sheet

**What Beeper shows (report, topic 03 and the "small things" list):** the sheet's rows are Inbox,
Archive, Create Label, Reminders, Send Later, **Requests** ("message requests"), Low Priority,
the networks and the communities; under them a gear, **"+ New Space"** and Edit. The video opens
neither, so what they do inside Beeper is not seen.

**What our server has (read only, 2026-11-03):** the real account has no invites (331 rooms joined, 4
left). The three bridges keep a `message_request` flag on each portal (WhatsApp 279 portals,
Instagram 34, LinkedIn 21): none is set today. Each portal's `com.beeper.room_features` says a
message request is accepted "with a button" (`accept_with_button`).

**Design:**
- **Requests** is two things. (1) A Matrix invite: someone asked this account into a chat. The
  sync has it (`Membership.invited`); Accept joins, Decline leaves. Built now. (2) A network's
  message request (Instagram, WhatsApp): the bridge makes the portal and flags it. Not built:
  none exists to look at, and how the bridge shows the flag to a client (and takes the accept)
  needs a spike when Rami gets one. Until then such a chat shows in the inbox as now.
- **New Space** is a private Matrix space, approved by the coordinator on 2026-11-03:
  a required name and optional picture, created from the filter sheet. Empty spaces remain
  visible. Chats can be added from their long-press menus or a scrollable row on their info
  pages. Only editable spaces are offered; adding a chat changes no state in the chat itself
  or on its bridged network.

**Built (Requests, 2026-11-03):**
- [x] The sheet's Requests row (after Send Later, as Beeper orders it) counts the invites and
  opens the Requests screen: each invite's chat, who invited, Decline and Accept; "No Requests"
  when there are none. Accept joins (the chat shows in the list at once), Decline refuses.
- [x] MatrixCore `requests()`, `accept(request:)`, `decline(request:)` (`Requests.swift`). The
  room list's filter takes invites too, so an invite that arrives or goes tells the app.
- [x] Found on the way: two MatrixCore sources asked at once at launch (the list and another)
  each started the sync, and the sdk's room list crashed (`EXC_BAD_ACCESS` in
  `entries_with_dynamic_adapters`; 3 crashes in 5 launches with Requests). Another lane fixed it
  the same way at the same time (`startSync` is one start that every caller waits on); the merge
  keeps that fix. With it: 6 launches, no crash. `RequestsTests` asks three sources at once.
- [x] `scripts/invite-test-user.sh`: `@test2` invites `@test1` to "Multiplexer request drive"
  (taking `@test1` out first if an earlier drive accepted), from a short-lived device.

**Verification (2026-11-03):**
- [x] MatrixCore: `RequestsTests` (`@test2` invites `@test1`: a request with its inviter, not in
  the list; declined; invited again and accepted: in the list), and three sources asked at once
  on a new device. Focused Communities/Requests run: 8 passed, 0 failed (2026-11-03).
- [x] Drive as `@test1`: the row counts 1; the screen; Decline empties it; a new invite, Accept:
  the chat is first in the list. `check` clean in dark, light and the largest text size (there
  the half-height sheet scrolls to the buttons).
- [x] `verify ios` clean.

**New Space built and checked (2026-11-04):**
- private space creation uploads the optional picture first, then creates the space in one
  request; selecting Create shows the new empty space immediately.
- the picker checks one chat's memberships and lists only spaces this account can edit.
  repeated additions are harmless; an added row shows a checkmark.
- the name form and picker use native grouped sheets; the name is required, saving disables
  submission, and a failed save retains the form for retry. compressed upload copies are
  removed when the request finishes.
- the create/add drive passed as `@test1`. Light, dark and largest-system-text forms and the
  info-page picker were inspected. The largest-text context-menu drive hits known Exact
  finding 52; the info-page entry provides the same action in a scrollable list.
- `verify ios`: clean, 7 tests passed, no findings in either appearance or at the largest
  text size. Focused core tests: 8 passed after awaiting permission sync, including the optional
  picture and membership on another device.
- review found a late creation could replace a screen opened after dismissal; completion now
  belongs to the initiating navigation entry. Space-only sync changes are watched too, so
  permissions and membership can refresh without a chat message arriving.
- current-main integration: Add to Space expands a merged chat to its underlying rooms.
  Community filters include the merged row when any constituent belongs and count it once.
  An interrupted addition keeps successful children, reports failure and can be retried;
  the picker marks Added only when every constituent belongs. Focused tests cover mixed
  membership, a newly added child surviving an invalid later child, and retry completing the remaining child.
- verification note: the first current-main run passed the 10 existing tests and exposed a
  bare merge-ID versus `merge:<id>` list-ID mismatch in the two new tests. Corrected;
  the mixed-membership and partial-failure/retry tests both passed on the final
  lock-held run (2026-11-04). An intermediate simulator shutdown raced the queued run's start,
  killing its end-to-end process without an assertion; it was rerun with the simulator kept on.

**Dependencies:** B4, L2. **Scope:** S (Requests); M (New Space).

### L4 Room member names in group previews

**Reproduced read-only (2026-11-03):** a fresh device of the real account loaded 315 chats;
29 group previews used opaque WhatsApp sender IDs. A targeted read of each sender's
`m.room.member` content found a nonempty display name in all 29 rooms. Both read-only
devices signed out; no message or receipt was sent.

**Cause:** the inbox uses only the SDK latest event's `ProfileDetails`. Its fallback is the
sender ID until that profile is ready. Opening a timeline fetches members, so chat messages
can show names while the unopened room's preview still has an ID. The preview has never
looked up the sender through the room itself.

**Approved fix (coordinator, 2026-11-03):** when a group's incoming preview has no usable
profile name, resolve the sender with the room member's display name. Preserve the raw ID
only as the final fallback. Keep Matrix details inside MatrixCore.

- [x] Resolve the room member when the latest event's sender profile has no name; a nil, blank
  or failed lookup retains the raw ID as the final fallback.
- [x] Core test as test users: a room-specific member display name appears in the preview on
  a fresh device, before opening the chat. Two focused tests passed, including blank-name fallback.
- [x] Prior authorized read-only after-drive: 315 chats, no raw group sender IDs. 28 of the
  29 affected previews matched the recorded room member name; the remaining chat received a
  new message and sender. Devices signed out. Cold list query 2.042 s; later mostly under 0.5 s.
- [x] Pre-integration iOS verification: 7 tests passed, no findings. Full-ID preview wraps at
  the largest system text size in light and dark; test account signed out. The UI lane’s
  break opportunities after colons and dots are preserved.
- [x] Integrated `03fec0f` and `cebda48`, preserving `chooseLabel` and Settings wrapping. Tested code head
  `1a38b7c`: `verify ios` clean (7 tests, 9 largest-text screens, 173.9 s); Select Chats raw-ID display
  screenshots and checks clean in both appearances at the largest system text size. Test account signed out;
  text size restored and only this lane's simulator shut down. No fresh real-account drive.
- [x] Reviews completed: New Space's route-entry completion guard and the preview's blank-profile fallback
  findings fixed; merged-space review found no actionable defects. Core coverage: 10 existing focused tests
  passed on the integrated code, then both corrected merged-space tests passed. Logs:
  `/tmp/mx-later-integrated-core.log`, `/tmp/mx-community-merge-final.log`, `/tmp/mx-later-final-verify.log`,
  `/tmp/mx-preview-select-dark-row.log`, `/tmp/mx-preview-select-light-final.log`.
- integration handoff: New Space `149843c`, preview `dc70b9a`, compatibility/main integration `840eea5`,
  UI-main integration `1a38b7c`. Main untouched; coordinator owns serialized integration. Main advanced to
  `316e116` during this verification; not incorporated at the coordinator's request. Preserve its push/shared-store
  migration in `Matrix.swift`, `SessionKeychain` and `SessionStore` when combining. Only the three preexisting
  generated Cargo path files remain dirty and are excluded. Physical camera and bridge-specific Requests
  limitations remain recorded in L1/L3; the forced late-native-completion race was reviewed, not reproduced.
- coordinator integration (2026-11-04): complete Later head `e93aa0e` combined with main `316e116`.
  Shared-store migration is preserved. Combined `verify ios`: 7 passed, light/dark clean,
  9 largest-text screens without overflow (186.9 s; `/tmp/mx-main-later-push-verify.log`).
  Lock-held combined MatrixCore selection: 25 passed, no failures or skips, covering
  Communities, Requests, preview senders, Push and SessionStore (224.2 s;
  `/tmp/mx-main-later-push-core.log`, xcresult `Test-MatrixCore-2026.11.04_11-50-02--0500`).
  Labels remains separate while its review fixes are verified. Entitled migration, physical
  camera, bridge-specific requests and the live late-completion race remain unproved.

## Phase 3: push notifications (M3)

Detailed 2026-11-02 from a read-only research (Exact at `ed43ad09a0`, the SDK bindings 26.10.27,
the playbook at `e3929968b8`). Order (Rami): after the inbox tasks B1 to B8, before the chat
details. M3: a WhatsApp message wakes Rami's locked iPhone with the sender and the text.

What the research found:
- **Exact has no remote push yet** (LLP 1133.004 section 9: "Nothing of it is built here"). The
  app's module can register for push, but Exact's app delegate has no token callback, so the module
  adds it at run time (`class_addMethod`; a guess until P3.1 proves it). Permission and the badge
  are built (`@exact/notifications`: `requestNotificationPermission`, `setAppBadge`).
- **Exact cannot build our notification extension, and cannot sign the app for push or an App
  Group** (it adds those entitlements only for its own widgets and Live Activities). A script of
  ours adds the extension after Exact's device build and signs both. The biggest unknown: P3.1.
- **The SDK has what we need:** `Client.notificationClient(processSetup: .multipleProcesses)`,
  `getNotification(roomId:eventId:)`, memory-constrained stores, a cross-process lock, `setPusher`
  with `PushFormat.eventIdOnly`. The SDK store must move into an App Group so the extension can open it.
- **The server:** the playbook installs Sygnal (v0.17.0, arm64 image). It needs Rami's APNs key and
  its own name, `sygnal.ramimaalouf.com` (Synapse accepts only the path `/_matrix/push/v1/notify`).
- **TestFlight stays blocked** (Exact's archive check refuses `registerForRemoteNotifications`);
  development builds on Rami's iPhone are not checked, so M3 is not blocked.
- WhatsApp chats are not encrypted, so M3 needs no decryption; Matrix encrypted rooms need the
  shared crypto store and the lock.

### P3.0 The Apple setup (Rami)

**Applied 2026-11-07 with Rami's explicit approval:** sandbox/topic-specific APNs key
created, verified in Keychain and installed through the playbook. Both App IDs and the
shared group are configured. Both decoded development profiles include the phone and
this Mac's signing certificate; the app includes development push. DNS-only CNAME is
published. Public DNS, the server and the Mac's system resolver reach it. Production
needs a separate credential and remains disabled.

**Description:** push and an App Group need explicit App IDs and profiles; the team wildcard
profile grants neither. Rami can do this now, while the inbox tasks run.

**Acceptance criteria:**
- [x] App Group `group.com.ramimaalouf.multiplexer` exists.
- [x] App ID `com.ramimaalouf.multiplexer` has Push Notifications and App Groups; App ID
  `com.ramimaalouf.multiplexer.notifications` has App Groups (the same group).
- [x] An APNs key (`.p8`) is in the Mac's Keychain as base64 (service `multiplexer-apns`, account
  `key`), with its Key ID (account `key-id`). Never in chat or git.
- [x] A development profile for each App ID, with the iPhone `00008140-0002155C01F3001C`, is
  installed on the Mac.
- [x] Cloudflare: `CNAME sygnal -> matrix.ramimaalouf.com`, DNS only.

**Verification:** `security cms -D -i` on each profile shows `aps-environment development`, the
group and the phone; `security find-generic-password -s multiplexer-apns` finds the key.

**Dependencies:** none. **Scope:** XS (Rami)

### P3.1 Spike: a notification extension inside the Exact app

**Device proof, 2026-11-07:** signed development app and extension installed on the
connected iPhone. Strict signatures, application identifiers, shared Keychain group,
App Group and the app's development push entitlement all verified. A direct APNs test
returned 200; Rami confirmed its "New message" banner on the locked phone. A second
generic test through Sygnal returned no rejected pushkeys. No real chat was read or sent.
Device extension log extraction was refused by CoreDevice's container access policy;
physical extension memory/timing and fetched message text are not claimed.
The post-build script now escapes the App Group plist key path and reuses the original
signer's certificate fingerprint. Earlier transient signing errors disappeared after a
fresh build. A later Exact build still needs this script reapplied.

**Description:** the biggest unknown. Prove that the app ships a notification service extension,
signed for push, on Rami's iPhone. No Matrix code yet: the extension only changes the text. The
push goes from the Mac straight to APNs, so no server is needed.

**Acceptance criteria:**
- [ ] `scripts/build-ios-device.sh`: Exact's device build with `--no-install` and `EXACT_PROFILE`;
  compile `apps/multiplexer/extensions/notifications/NotificationService.swift` into
  `PlugIns/MultiplexerNotifications.appex` (Exact's share extension is the pattern:
  `host/apple/extensions.mjs`); sign it; sign the app again with `aps-environment development`, the
  App Group and the Keychain group; install with `devicectl`. (2026-11-03: written as
  `scripts/add-notification-extension.sh --sim|--device <udid> <app>`, run after Exact's build.
  `--sim` done on the Simulator: the extension (MatrixCore and the sdk compiled in, 36 s, cached;
  73 MB) is in `PlugIns/`, the system registers it, and the app's simulated entitlements get
  `aps-environment` and the App Group. `--device` is written, not run: it waits for P3.0's profiles.)
- [x] The app asks for permission (`@exact/notifications`, grant `device.notifications`), then
  registers; the module adds the token callbacks to Exact's app delegate; a development build logs
  the token. (2026-11-03, the Simulator: it asks after sign-in; Settings has a Notifications row
  with "Turn On" when not asked yet; the token arrives through the callbacks added at run time,
  `modules/apple/PushRegistration.swift`.)
- [x] `scripts/send-test-push.sh` sends a push to APNs sandbox, signed with the `.p8` from the Keychain.
  (2026-11-03: written; `--dry-run` signs with a throwaway key and checks the signature. The real
  send waits for P3.0's key. It works for the Simulator too: the Simulator has a real sandbox token,
  so the extension can be proved on the Simulator before the iPhone.)
- [x] The locked iPhone shows the text the extension wrote (Rami confirms once).
  (2026-11-07: generic APNs "New message" on the locked phone; later a natural WhatsApp
  message showed sender and text.)
- [x] A phone drive after the script still runs the app with the extension, or the gap is written down.
  (2026-11-03, the Simulator: a drive keeps it, as the script patches Exact's build in place; an
  Exact rebuild drops it until the script runs again. 2026-11-07: the entitled device build with
  the script applied stayed installed through permission grant and locked-phone delivery.)
- [x] After 3 failed rounds: stop, write down the blocker, and decide whether to wait for Exact.
  (Not needed: device delivery succeeded.)

**Verification:** `codesign -d --entitlements -` on the app and the extension; the extension logs
one line per push into the App Group.

**Dependencies:** P3.0. **Scope:** M

### P3.2 Spike: MatrixCore in the extension, with the sender and the text

**Live Simulator proof, 2026-11-07:** real Synapse -> Sygnal -> APNs delivery with the
app terminated showed chat, sender and text for a plain message and an encrypted event.
The encrypted event's server timestamp matches the extension's successful log entry.
An APNs replay of that event was visually captured at `.exact/push-live/encrypted-banner.png`.
Measured extension processing: 120 to 227 ms, peak 17 to 19 MB; these are Simulator
figures, not physical-phone metrics or end-to-end latency. The focused core test passed
in 76.578 s (encrypted fetch 2.14 s; plain fetch 2.30 s). An earlier run failed at the
fresh-store fixture's default 30 s first sync. The fixture now waits for its initial
sync with the existing test-device 120 s budget; no product timeout or assertion changed.
Artifacts: `/tmp/multiplexer-push-core-20261107{,-retry}.log` and matching `.xcresult`.
The native test account signed out; its pusher count returned to zero and the owned
Simulator was shut down. Cleanup used the shared helper only around each drive.

**Description:** the plan's high risk. The extension restores the session from the shared
Keychain, opens the store in the App Group, fetches one event, and shows the chat, the sender and
the text. Memory and time are measured on the iPhone.

**Acceptance criteria:**
- [x] A public `PushContent` in MatrixCore, plain types only: roomId, chatName, senderName, body,
  network, isDirect, isNoisy, hasMention, threadId. (`matrix-core/Sources/MatrixCore/Push.swift`, with eventId.)
- [x] The fetch builds a memory-constrained client (`systemIsMemoryConstrained`, `.multiProcess(holderName:
  "notifications")`, `.one(roomId:)`, `.multipleProcesses`), then `getNotification`. The body uses
  the chat list's word for each message kind. (`MatrixPush.content`. A multi-process lock needs
  session delegates: `SessionStorage`, backed by the Keychain item in the app and the extension.)
- [ ] The app's store moves once into the App Group (Rami does not sign in again); the app's
  client takes the lock as `"app"`; `SessionKeychain` uses the access group
  `3V2UU7RRK9.com.ramimaalouf.multiplexer`; the agent keeps its own folder. (2026-11-03: the lock
  as `"app"` and `SessionKeychain.accessGroup` done; the app's items are already in that group, its
  default. The move is implemented in `0939ebc` (preparation below); proving it on an entitled
  device still waits for P3.0's App Group.)
- [ ] The extension sets `threadIdentifier` to the room id and the badge from `unread_count`.
- [ ] On an error, a timeout, or before the first unlock after a reboot, it shows "New message";
  never an empty or raw payload. (Both written in `extensions/notifications/NotificationService.swift`;
  they need a real push to run: `send-test-push.sh` with P3.0's key.)
- [ ] `@test1` on the locked phone, `@test2` sends: chat, sender and text within 5 s, in a plain
  and in an encrypted room. The app open on a chat at the same time keeps working.
- [ ] Peak memory and the time from push to banner are written in `matrix-core/NOTES.md`.

**Verification:** a MatrixCore test (`testAPushShowsTheSenderAndTheText`): a second client built as
the extension builds it reads `@test2`'s message in a plain and an encrypted room; then the phone test.

**Dependencies:** P3.1. **Scope:** M (L if the store move is hard)

**Preparation, 2026-11-04:** shared-store code is implemented in `0939ebc`, with
`SessionStoreTests` (11 passing filesystem tests) and push/search/sign-out regression checks
(15 passing tests). Legacy metadata defaults to data; an interrupted move finishes its metadata
write on retry; an unavailable group retains the session and refuses replacement sign-in;
agent sessions never use the group. Sign-out removes only its resolved store. Keychain writes
update existing items in place. The extension opens only a published group store.
Integrated into main from `86d3a80`. Conservative limitation: when both the group is
unavailable and legacy data is absent, the app retains the session and refuses replacement
login. This also affects a genuinely deleted legacy store, because it cannot distinguish that
case from a move completed before its metadata was saved.
The entitled App Group is live on the phone (2026-11-07). Fresh sign-in after install
proved delivery; a no-relogin migration from a pre-group install remains unchecked.
Physical extension memory/timing stay unclaimed (CoreDevice refused container logs);
Simulator figures are recorded above.
After incorporating main cebda48, `verify ios` passed all 6 tests, light/dark checks and
8 largest-text screens (75.2 s; `/tmp/mx-store-migration-logs/integrated-verify.log`).
Settings matches cebda48. Test sessions signed out; MX main shut down.
P3.6 badge semantics and WhatsApp mute policy still need decisions; P3.7 still needs
the documented Exact notification activation/presentation integration. Neither is claimed done.

### P3.3 Server: Sygnal (server conversation)

**Applied 2026-11-07:** adapted the prepared branch to the new sandbox-only key,
installed with `install-sygnal,install-aux,install-traefik` (35 ok, 7 changed, 0 failed),
and started only Sygnal/Traefik through the playbook. Key is 0600 and matches Keychain.
HTTPS `/health` is 200, certificate validated, and an all-zero token probe reached APNs
and returned `BadDeviceToken` through the gateway. A later valid phone-token probe
through Sygnal returned no rejected pushkeys; locked-phone delivery is confirmed.

**Acceptance criteria:**
- [x] Rami's OK, and the DNS record from P3.0. (Explicit key creation and deployment approval,
  2026-11-07; the key and DNS record now exist.)
- [x] Through the playbook (invariant 6): `matrix_sygnal_enabled: true`; APNs app
  `com.ramimaalouf.multiplexer.ios.dev` (`platform: sandbox`), with team `3V2UU7RRK9` and
  topic `com.ramimaalouf.multiplexer`; production stays disabled because the approved
  key is sandbox-only; the key from
  the Keychain into the gitignored `vars.yml`, then to the server with mode 0600
  (`aux_file_definitions`). Keep the default host name; no path prefix.
- [x] Sygnal answers from the Mac, and a test POST with the phone's pushkey reaches the phone.
  (2026-11-07: HTTPS health 200; phone-token probe accepted with no rejected pushkeys;
  Rami confirmed the locked-phone banner.)
- [x] No key in git; `server/README.md` names the Keychain item, never the key.

**Prepared (2026-11-03, branch `server/p3.3-sygnal`, not merged, not applied).** `config.yml`
turns Sygnal on with the two APNs apps above (`keyfile: /data/apns-key.p8`, the Key ID from
`vars.yml`) and `aux_file_definitions_custom` writes the key to `/matrix/sygnal/data/apns-key.p8`
(mode 0600, user `matrix`). `server/setup.sh` copies the key and its Key ID from the Keychain
(`multiplexer-apns`, accounts `key` and `key-id`) into `vars.yml` when they are there; without
them the playbook stops on an undefined variable, so it cannot install a Sygnal with no key.
`server/README.md` has a "Push (Sygnal)" section and the Keychain row. Checked on the Mac with a
throwaway key (not Apple's): the apps render as above, and the key file comes out identical.
Note: the playbook keeps a copy of `vars.yml` on the server (`/matrix/vars.yml`, mode 0660, user
`matrix`), so the key is there too, as the other secrets are.

**To apply, after P3.0 and Rami's OK:** `./server/setup.sh` (the note about a missing key must not
show); merge `server/p3.3-sygnal` into `main`; install; then
`curl -s https://sygnal.ramimaalouf.com/health` from the Mac. The last check needs the phone's
token from P3.1.

**Dependencies:** P3.0; the phone's token from P3.1 for the last check. Can run beside P3.1 and P3.2.
**Scope:** S

### P3.4 The pusher

**Acceptance criteria:**
- [x] After sign-in and at each launch (permission given, token known), the app calls `setPusher`:
  app id `com.ramimaalouf.multiplexer.ios.dev` for a development build, `.ios` later; pushkey the
  token in base64; URL `https://sygnal.ramimaalouf.com/_matrix/push/v1/notify`; format event id
  only; a default payload with `mutable-content` and "New message"; `append: false`. (2026-11-03,
  the Simulator as `@test1`: `scripts/list-pushers.sh` showed exactly that pusher. Our server takes
  it with no gateway running.)
- [x] A new token replaces the old one; Sign Out calls `deletePusher` first. (The pusher is kept in
  the Keychain item; after Sign Out, `list-pushers.sh` showed 0. `testAPusherIsSetReplacedAndDeleted`.)
- [x] A drive sets a pusher only for `@test` users, never on the real account. (`registerPush` checks
  `sendsReadReceipts` first; `list-pushers.sh` refuses any account but a test user.)

**Verification:** `scripts/list-pushers.sh` (like `list-test-devices.sh`) shows one pusher with
the right values, and none after Sign Out.

**Dependencies:** P3.1, P3.3. **Scope:** S

### P3.5 End to end: a message wakes the locked iPhone (M3)

**M3 met, 2026-11-07:** Rami opened the newly entitled build, allowed notifications and
locked it. APNs accepted the generic test, and he confirmed the banner. Plain/encrypted
sender/text delivery passed on the Simulator. With the phone still locked, a natural
WhatsApp message showed its sender and text; Rami confirmed ("Yes, sender and text
appear"). Agents sent nothing through his chats and did not drive the real account.
Remaining P3.5 phone-lab items (`@test1`/`@test2`, reboot, ten-trial latency) stay open.
P3.6 badge/clearing semantics and P3.7 remote activation/presentation remain follow-ups.

**Acceptance criteria:**
- [ ] `@test1` on the iPhone, `@test2` sends: chat, sender and text within 5 s with the app swiped
  away, in the background, and after a reboot and one unlock; also in an encrypted room.
- [x] M3: on Rami's iPhone, signed in as the real account for his own use, a WhatsApp message from another
  person shows its sender and text. Rami confirms. Agents send nothing as the real account.
  (2026-11-07: Rami confirmed sender and text on the locked phone.)
- [ ] The delay from send to banner over 10 tries goes into `tasks/plan.md`.

**Dependencies:** P3.2, P3.3, P3.4. **Scope:** S

### P3.6 Muted chats, mentions and the badge

**Acceptance criteria:**
- [x] A chat muted in our app (B7) gets no push; a mentions-only chat gets only mentions
  (`@test1`, `@test2`). (2026-11-04, without APNs: `PushRulesTests` reads what Synapse itself
  decides, `GET /notifications`, after a plain message and a mention from `@test2` in three rooms
  of `@test1`'s. Normal: both notify. Mentions only (the room rule with no actions that
  mautrix-go's `MuteRoom` writes): only the mention. Muted in our app: neither, and the mention
  still counts for the list's "@". Our mute's rules already do this; nothing to fix.)
- [ ] **Ask Rami:** WhatsApp mutes copy only when the bridge makes a chat's room
  (`mute_only_on_create: true`, the playbook's default): keep that, or follow WhatsApp's mute.
- [ ] **Ask Rami:** the badge counts chats (the server's default) or messages. The extension and
  the app show the same number.
- [ ] A chat read on another device lowers the badge with no banner.
- [x] Opening a chat removes its delivered account-scoped notifications. (2026-11-14,
  PR #29: injected enriched iOS 26.5 notifications disappear on inbox navigation,
  fresh banner taps and repeated same-chat taps. Other-room/account controls stay;
  already-read chat tested. Old unscoped banners are retained. Six focused native/TS
  checks pass; physical-device cleanup remains unverified.)

Cleanup evidence: `/tmp/mux-clear-after-manual.png`, `/tmp/mux-clear-after-tap.png`,
`/tmp/mux-clear-same-chat-center.png` (same-chat failure before visit identity),
`/tmp/mux-clear-final-same-center.png` (corrected replay). The current test session
was signed out. Reinstalling the packaged simulator build reopened signed out;
prior test devices may remain, and none were deleted on the
server. System Notification Center automation did not activate its existing rows;
fresh banner taps provided the end-user acceptance instead.
Final `verify ios` passed all 14 native tests, light/dark checks and 16 largest-text
screens in 144.5 s (`/tmp/mux-clear-verify-ios.log`). Its separate symbolic pass
delivered three authored scripts in full and one in part; Lean was unavailable.
No broader formal-proof or physical-device claim follows from the native result.
Cleanup diary sent with explicit approval: `bd01a39d-7eeb-49af-8aaa-4da06a4a6d4e`.
Only that diary was sent; command logs, attachments and other pending diaries stayed local.

**Dependencies:** P3.5, B7. **Scope:** S

### P3.7 A tap opens its chat; no banner for the open chat

2026-11-14 investigation: branch `fix/notification-tap-navigation` from main.
Reproduced a system banner tap restoring Settings instead of its chat on MX push
with `@test1`; a compiled probe of Exact's `Notify.swift` also observes no event.
The existing launch queue already handles initial data readiness. Proposed repair
is an account-scoped activation adapter before extension enrichment/fallback.
Rami approved the pinned activation format with tests on 2026-11-14. Native receiver,
service fallback and current-account resolver checks pass. Real sandbox APNs taps
open the correct chat from Settings, another chat and a terminated app on iOS 26.5.
The other-chat replay exposed a second bug: shared chat state read the first room
in the stack. `openChat` now saves the draft and replaces the previous chat stack.
Injected enriched fallback and different-account banners pass; the latter keeps the
inbox unchanged. No real-account access or physical-device delivery was exercised.
Build setup: refreshed the ignored MatrixCore copies after switching from the older
branch; the first compile correctly reported the missing `networkIdentifiers` method.
Evidence: `/tmp/mux-tap-after-click.png`, `/tmp/mux-notification-tap-probe/check`.
Final evidence: `/tmp/mux-tap-final-other-chat.png`, `/tmp/mux-tap-final-cold.png`,
`/tmp/mux-tap-fallback-success.png`, `/tmp/mux-tap-other-account-refused.png`.
Focused Bun/native fixtures: 35 passed, no skips. Full `verify ios`: 14 passed,
light/dark checks clean, 16 screens at the largest text size with no overflow,
relaunch passed; `/tmp/mux-tap-verify-ios.log`. The owned test account was signed out.

**Acceptance criteria:**
- [x] A tap on a newly processed notification opens its chat. Rami approved the pinned
  `userInfo["exact"]` adapter with tests on 2026-11-14; actual receiver, fallback and
  account checks plus warm/cold sandbox taps pass. Old delivered banners retain old metadata.
- [ ] With the app in front on a chat, its messages show no banner (needs Exact's `willPresent`).

**Dependencies:** P3.5, and Exact. **Scope:** S, plus Exact's part

### Later (not in M3)

- Sender pictures in notifications (communication notifications).
- Reply from a notification.
- Apple's filtering entitlement, to hide a push the extension cannot show.
- TestFlight (blocked by Exact's archive check).
- Ask Rami: turn off Element X's and Beeper's notifications, to avoid double notifications.

Exact feedback to record when P3.1 runs (framework design questions, not doc PRs): no push
registration or token callback; the archive check refuses `registerForRemoteNotifications`; no way
to declare `aps-environment`, an App Group or a Keychain group; no app-defined extension; remote
notifications reach no app code (no `willPresent` / `didReceive` hatch).

## Phase 4: more networks (M4), rough

- Signal, Telegram, Instagram and Messenger bridges.
- Test each network from the cloud IP before we depend on it.
- Connect a network inside the app with the bridge login API. QR codes (`display_and_wait`) first, then `user_input`, then `cookies` (needs a WKWebView native view).

## Phase 5: Mac app (M5), rough

Spike (step 0) done 2026-11-08 on `feat/mac-spike`. Screens in `apps/multiplexer/.exact/mac/`
(gitignored, on the worktree that ran it).

- [x] Build matrix-rust-sdk's Swift bindings for macOS: `./scripts/build-matrix-sdk-macos.sh`
  (once per SDK version, about 5 min), then `./scripts/setup-matrix-sdk.sh` adds the slice.
- [x] Run the Exact app on macOS: `bun exact.mjs mac`, then `bun exact.mjs agent macos
  --size 900x700 --chrome platform ...`. Sign-in, the chat list, a chat, sending and Sign Out
  work as `@test1`. `bun exact.mjs test macos` passes, as `test ios` does.
- [x] Send approved diaries: receipt `d4e3cf84-6906-40a6-8113-9d12066c2420`.
- [x] Open Exact fixes: [#1603](https://github.com/ccheever/exact2/pull/1603)
  documents the Mac commands and verify limitation; [#1604](https://github.com/ccheever/exact2/pull/1604)
  separates module logs from drive replies. Neither is merged or integrated here.
- [x] Fix the enabled Mac Sign In toolbar button ignoring clicks: Exact local
  `9a78f32cd9`, integration `afac7b1370`, 24 HeaderMacTests pass after a red regression.
  Return from the password field worked around it in the running app. Corrected
  build completed; current process remains on its original binary until relaunch.
- [x] Work around the Mac send SIGTRAP: omit the composer's glass group on macOS,
  keep iOS grouped. Three removal-control sends and five final-build sends survived;
  final messages inspected in light/dark captures. All Mac authored and 13 TypeScript
  tests pass. Test account signed out. Underlying Exact finding 157 remains open.
- [ ] Fix the underlying AppKit glass-layout SIGTRAP in Exact (finding 157).
  Reproduced again with the test account on 2026-11-08, signed out afterward.
  Isolated animated/tinted glass swaps pass in manual drives. The saved authored
  test crashed with SIGTRAP in 1 of 2 consecutive runs. Intermittent reduction:
  `tools/mac-glass-probe/`. Next capture its debugger stack and compare with the
  full app before claiming a shared mechanism.
- [x] Visual faults seen at 900x700: the chat's header shows a Back button ("< 11") inside the
  split and lies over the messages; the composer covers the newest message and is cut at the
  window's bottom; the sidebar's bottom bar overlaps the list, with a stray sidebar button.
  Desktop in-flow header/composer/bottom bar and separate phone offsets verified in light/dark
  at 900x700 and narrow at 700x600. Sidebar controls no longer cover the final list rows.
- [x] MatrixCore tests on macOS (no Simulator): opt-in local adapter and combined
  XCFramework; 27 auth-free XCTest cases pass, including SDK link smoke. Default iOS
  dependency/test selection preserved. Commit `5cd0b8c`; `/tmp/mx-mac-core-green.log`.
  Authenticated Mac core coverage remains outside this runner.
- [x] Desktop input: Enter sends, Shift+Enter adds a line, Cmd+K opens existing
  conversation search; Escape closes it. Hover and right-click controls verified.
  A real text-file drop staged an attachment and Send delivered the file/caption as `@test1`.
  Native IME behavior remains unverified.
- [x] Cmd+N starts a new direct conversation: dedicated contact picker, account filter,
  Matrix full-ID selection, discovered bridge contacts/search and explicit room reuse/create.
  Sidebar retained; normal composer opens. Review availability findings fixed with regressions.
  Core 42 passed/one credential skip, separate authenticated DM test passed, Bun 38/38,
  Mac authored 13/13. Test-account message confirmed sent; Cmd+N/Cmd+K, Cancel/Escape,
  light/dark and narrow screenshots inspected; test account signed out. Connected bridge
  contact/DM runtime and shared iOS runtime remain unverified. No Group/Blast/Join controls.
  Evidence: `tasks/evidence/mac-new-conversation.json`.
  Main `04905bb` integrated before merge: core 42 passed/one skip, Bun 43 passed,
  Contract/TypeScript `[]`; only additive planning text required manual resolution.
- [x] Local notifications from live sync, global unread Dock badge and `keepRunning`.
  A hidden-window drive received a test message, recorded one delivered notification and
  badge 12. Notification-click routing passed signed in; a saved click after signout
  opened no room. Test account signed out and the badge cleared. Agent intercepts OS delivery; actual system banner/permission presentation
  remains a manual check. Policy and delivery tests cover mute, merge, focus, startup,
  account resets and overlapping refreshes. Timestamp collisions/backdated messages
  remain silent because summaries do not expose an event identity.
- [ ] Ship: Developer ID, notarization, `.dmg`, auto-update.
  Preparation only is complete (`af9ddca`): `scripts/package-macos.sh` and
  `docs/mac-distribution.md`, refusal/dry-run checks passed. Blocked by no valid Developer
  ID Application identity and a development-trust bundle. Real signing/DMG generation,
  notarization, clean-Mac install and update delivery are unverified; updates stay disabled.
- Keychain on the Mac: the session went to the login keychain without a prompt in drives.
  Check again in a signed build.

## Phase 6: others can install it (M6), rough

- A guided setup from a new VPS and a domain to a working server.
- Oracle Always Free as one supported target among others.

Navigation tint follow-up: local finding 125 records the stale prominent header.
The reviewed logical-root candidate passes host tests, but cold light native DISPLAY still
shows the stale blue prominent button. Corrected valid-pair lifecycle tests pass 20/20;
the earlier malformed-fixture failure is preserved and is not lifecycle evidence.
The diagnostic observer now narrows the blue DISPLAY failure to below correct window/bar
tint propagation. Native prominent fill/foreground acceptance remains open; a public-API
item styling/invalidation correction needs source review and rendered verification.
`exact2-navigation` stays clean at `7529006ab9` for Inbox.


### Login help (2026-11-12)

- [x] Offer getting-started help directly from the signed-out form.
- [x] Explain account creation outside the app, Matrix credentials/server address, and
  the bridges required for other networks; link to the project and server setup guide.
- [x] Native large sheet with Done and interactive dismissal, preserving form drafts.
- [x] Focused native test passed; baseline drive refused the missing help target before
  integration. Full `verify ios` passed 13 tests, light/dark and 15 body-53 screens in
  153.1 s. Separate open-sheet and bottom-link body-53 captures/checks passed.
- [x] Task-scoped code review completed without findings; simplification removed one
  redundant component comment. No native module, SDK, sign-in or server changes.
- Evidence: `apps/multiplexer/.exact/login-help/` (baseline, light/dark, large text and links),
  `.exact/verify/`; review `/tmp/compound-engineering-501/ce-code-review/20261112-login-help/`.
- An initial verify run was invalidated by a comment edit during execution; final run
  used unchanged sources. A hand-written drag targeted an id without a testId and was
  refused; tapping the repository row then scrolled it into view for visual inspection.
- Rami approved preserving existing edits and committing only this task. The scoped commit
  excludes unrelated app, server, framework-feedback and diary changes.
- Physical iPhone and macOS verification were not run. No account was used.

- Feedback sent with Rami's approval: one generic diary and 13 command-log lines; receipt
  `8fbdbfd5-a50f-42b6-8faf-6a0277eaa0ed`. Other pending diaries and repository documents were excluded.

Public account-free crash probe: https://gist.github.com/rami-maalouf/670cc6083729abf9d089d5a938b38755 (intermittent, 1 SIGTRAP / 2 authored-test runs).


## Phone contacts and people search (2026-11-12)

- [x] Optional Contacts control with denied/limited/empty states and device-only address book.
- [x] Contact names for matched direct chats; account custom names win; original names remain searchable.
- [x] Saved people without conversations, unsaved bridge people, formatted-number search and separate multiple-number choices.
- [x] Network choice before looking up a local number; bridge people keep their account and identifier.
- [x] Regression coverage for ambiguous/cross-country numbers, LID identity, second numbers and partial bridge refreshes.
- [x] Publish feature PR #21: https://github.com/rami-maalouf/multiplexer/pull/21
- [x] Native verify: 13 tests passed, light/dark checks clean, no overflow across 15 largest-text screens; 38 TypeScript and 15 MatrixCore tests passed.
- [x] Authenticated Contacts UI: off/on, actual consent refusal, permission revocation, seven synthetic contacts, saved-person search and account choice verified under auth-drive. Native normal/largest light/dark captures inspected; test account signed out.
- [x] Integrate current main while preserving the original feature and main's login help, push, avatars and member pages.
- [x] Reproduce and fix a hidden second phone number through the live SDK search boundary; strengthen existing address-book proof coverage.
- [x] Reproduce HTTP-failure retry admission and add a 30-second delay that preserves cached values and explicit refreshes.
- [x] Replace the account-choice error/retry with a neutral prompt; fix Cancel overflow and the native field's magnifier overlap at real largest type.
- [x] Final validation: 25 focused core, 68 Bun (7 artifact skips), 14 native tests and 16 largest-text screens pass; 40 canonical core copies match. Earlier seven live search and one avatar checks passed.
- [x] Completed full review and its independent finding validation; fixed the retained finding. Follow-up source review and combined simplification pass have no findings.
- [ ] Physical connected-bridge acceptance and actual bridged room creation remain unverified; no real accounts were accessed. Saved-name/custom-name precedence and direct-room reuse were verified with synthetic bridge metadata and live dedicated Matrix users.
- [ ] True limited-contact selection remains unverified: the Simulator's contacts-limited grant returned full authorization.

Receipt: `tasks/evidence/contacts-pr21-integration-20261112.json`. The first combined native run
was interrupted by the author opening Contacts; the untouched rerun passed, followed by the
final 250.3 s clean run on all follow-ups. The first retry fixture used the wrong login id;
a corrected fixture then reproduced only the intended admission failures before the fix.
The integration diary adds evidence to known Exact findings 1 and 64. With Rami's explicit
approval, sent only that diary: receipt `8266a8d3-8d4c-4dbc-8932-0cfbef0edc0e`.
Zero command logs or attachments; other unsent diaries and the command cursor were preserved.
No main merge or AppDrop replacement is part of this PR readiness update.

The historical issue.mjs feedback checker is absent from the current framework checkout.
Feedback evidence was added to known findings 1 and 9. Rami approved sending this task's diary only: receipt `402f5667-525f-4a76-afca-aaf3e107a941`; no command logs, attachments or other diaries were sent.

Matching deliberately does not guess country codes from arbitrary national-number suffixes.
International numbers match exactly; ten-digit North American numbers also match +1 forms.
No real accounts, server configuration or real address books are used by verification.

## Bridge profile pictures (2026-11-12)

- [x] Reproduce a bridge-style direct room with a member avatar and no room avatar against the live test server: inbox avatar empty, download nil.
- [x] Resolve room avatar first, then the single other participant for one-to-one chats; exclude own/service accounts and groups.
- [x] Reuse that URL in inbox summaries, chat info and both download sizes.
- [x] Live regression passed on a fresh client with 24 outgoing events after the profile update, before visiting Members; explicit room-avatar regression also passed.
- [x] Inspect a synthetic purple profile picture in the simulator inbox and light/dark chat header; sign out test account.
- [x] Independent code review: no remaining confirmed findings (receipt `avatar-20261112-r2`).
- [x] 38 TypeScript tests passed.
- [x] Final native verify: 13 tests passed, light/dark clean, no overflow across 15 largest-text screens. Separate symbolic delivery skipped 10 unsupported scripts and Lean was unavailable.
- [x] Publish avatar fix PR #23: https://github.com/rami-maalouf/multiplexer/pull/23

The first history fixture hit HTTP 429; it now respects retry_after_ms with bounded retries.
An immediate first-frame cold assertion was replaced by a bounded eventual-image check;
normal membership sync can arrive after room classification. No real-account messages were accessed and no server configuration was changed. The existing historical feedback issue checker is absent in
the current Exact checkout; new build-cost evidence was added to finding 30. The approved generic diary was subsequently sent as recorded below.

- [x] With explicit permission, inspect Oracle bridge and Synapse avatar metadata read-only; verify source files and sample authenticated thumbnail responses. The real metadata matches the missing room-to-member fallback. No user login/session or chat mutation.
- [x] Send only this task's approved Exact diary, receipt `594fc919-b6ac-4b88-8a0d-52c99bc57f93`; no logs, attachments or other diaries.


### Main and AppDrop delivery (2026-11-12)

- [x] Preserve and commit pending work, integrate current main and exact heads of PRs #22/#23.
- [x] Resolve overlaps without regressing main's Mac, production gateway or setup documentation.
- [x] Contract/TypeScript check, 68 Bun checks, notification communication fixture, 14 native
  authored tests, light/dark and 16 largest-text screens pass. Seven initial Bun skips
  require a Simulator or release artifacts; the Simulator fixture was then run and passed.
- [x] Push integrated main and confirm both PRs are merged.
- [x] Build the complete notification preview IPA and update existing AppDrop revision 2 to revision 3 (build 6).
- [x] Verify the published revision/build and record signing/delivery limits.
- Integration correction: an initial conflict parser consumed too much across multiple
  conflict regions. Before pushing, restored the saved all-work commit and re-merged with
  line-bounded markers. File-size checks, exact production-source comparisons to PR heads,
  Contract compilation and the combined native run then passed. No erroneous merge was pushed.
- Collaborative preview snapshots timed out twice and alternate browser host was unavailable.
  The installed AppDrop CLI retains the existing management credential; it is not printed.

- Final local-main integration also preserves 11 unpushed member-page, voice-control and demo
  commits. Repeated native verification passes 14 tests and 16 body-53 screens in 157.7 s;
  all 21 demo-tool tests pass, as do the repeated 68 Bun checks. Five fresh archive tests
  pass; the distribution-export test remains out of this preview-only path.
- AppDrop publication: https://appdrop.app/d/nb2nfrv68c, revision 3, version/build 6,
  public API confirmed, no upload warnings. Receipt: `tasks/evidence/appdrop-main-20261112.json`.
- Existing AppDrop access/signing mode is unchanged. Owner-team setup, final AppDrop
  re-signing/install and physical locked-phone notification delivery remain unverified.
- The preview wrapper emitted four generated Swift module sidecars in the root; moved only
  those own build outputs into the temporary archive folder. Source worktrees remain clean.

- Release diary sent with explicit approval: `dc85afe6-72cc-4298-a4bf-635dc4e3d139`. One diary only;
  zero command logs, no attachments; all other pending feedback remained local.


### Group sender profiles (2026-11-12)

- [x] Reproduce direct avatar entry on native iOS: profile opens but chatMembers stays empty.
- [x] Load the selected sender independently of chat info, before the member preview limit.
- [x] Keep timeline name/picture while loading and preserve the composer draft on entry.
- [x] Native platform-touch open/close roundtrip and light/dark visual inspection.
- [x] Live route regression and 45 app TypeScript tests pass.
- [x] Wrap long member IDs at accessibility text sizes.
- Signed-out authored route coverage was removed: it cannot arrange authenticated native
  resources; verify correctly rejects the resulting refusals. The signed-in drive is the
  regression instrument, with two data-source tests retained.
- First broad verification hit ENOSPC. Removed disposable framework dev-profile artifacts
  using cargo clean (7.2 GiB), leaving source files unchanged, then reran verification.
- [x] Full iOS verify clean: 14 tests, light/dark checks and 16 largest-text screens.
- [x] Published PR #24: https://github.com/rami-maalouf/multiplexer/pull/24.
- Limits: no live bridged account or macOS verification. Test runner clears the kept drive
  session (feedback 132); the isolated test simulator is used throughout.

- [x] Sent only the group-profile diary with explicit approval; receipt
  `e584da31-3ea8-456b-bbc4-d3fda3238d90`. No command logs or attachments.

## Offline send status (OFF-01, 2027-01-01)

- [x] Distinguish recoverable sends from refusals in the transcript and focused replies. Keep the inbox preview receipt-free while local. Reuse SDK transaction identity on reconnect and protect queued deletion from retry and new sends.
- [x] Windows checks passed. Contract build reported zero errors, 100 targeted Bun tests passed, and the Swift syntax parser reported zero errors across six changed files. The Bun Contract harness needed LF checkouts on Windows. Native tests are pending.
- [ ] On the Mac, refresh the pinned SDK copy and run full Swift, iOS and Contract gates. Run synthetic text, rapid and long sends, replies, photo/file and voice, permanent refusal with Retry, offline close/reopen and kill/relaunch, reconnect with one delivery per transaction, and Delete while waiting. Verify the inbox preview through reconnect and close mid-send. For signing, confirm upgrade retains login, drafts and Spaces, and complete the send soak before recommending the build.

## Inbox delivery receipts (RCP-01, 2027-01-01)

- [x] Listen for bridge reports independently of open transcripts. Persist successful delivery evidence with its room and event, require a room service member to issue it, and keep public read receipts distinct. Use one mark per state in the inbox, conversation and focused replies.
- [x] Windows Contract build returned `[]`, 72 targeted Bun tests passed with LF Contract files, and nine Swift files parsed without syntax errors. The synthetic Swift closed-chat and restart tests are authored for the native gate.
- [ ] On Mac, refresh SDK copies, run the Swift and native iOS gates, and check shared receipt presentation on Mac. Exercise a synthetic delivery with the chat closed, then relaunch, open the same message, and compare Sent, Delivered and Read/Seen marks, alignment and VoiceOver. Run rapid, text, reply, photo/file and voice sends, refusal and retry, offline reconnect, and closing mid-send. Before signing, verify upgrade retains login, drafts and Spaces. Complete the applicable send soak before recommending the build.
- The SDK only supplies reports seen by an active subscription. A first-ever sync can miss events before a room is known. The old delivery cache omits room and reporter attribution, so existing bare entries are discarded. The recorded Signal comparison remains blocked by disabled bridge status events.
