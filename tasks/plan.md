# Mux: plan

Mux (formerly Multiplexer) combines many chat networks into one inbox on a server I own.

## Status

**Inbox and reply parity (2027-01-01, branch based on Build I).** A confirmed
send echo in an open timeline keeps its server time in the inbox. Pending
read receipts use distinct sync events to count new arrivals, with a ten-event
room-list window. Closing a focused reply leaves its draft in the room.
[Verification and remaining checks](todo.md#inbox-and-reply-parity-2027-01-01).

**Fork-only web notification pairing (2027-01-01).** One iOS Settings entry
confirms the account and gateway before Mux registers a separate event-only
pusher. It starts off. The setup key stays in native memory and the account's
Keychain. [Local server and iOS checks](todo.md#fork-only-web-notification-pairing-2027-01-01)
are pending.

**Fork-only app activation (APP-LINK, 2027-01-01).** The private iOS build claims
`muxsid` as an activation scheme. Exact discards the link before it reaches
navigation. The [device checks](todo.md#fork-only-app-activation-app-link-2027-01-01)
are pending.

**New Conversation search (2027-01-01, `w43/search-03`).** Compose uses Inbox
Search's local chat and people results alongside the directory. Existing matches open
the selected room. A phone-only contact goes through explicit account selection.
[Windows checks and Apple validation](todo.md#new-conversation-search-2027-01-01).

**Homeserver handoff (NET-01, 2027-01-01).** A signed-in restore and a return after five
minutes away check the account domain's HTTPS discovery document off the opening path.
Mux verifies the existing device at the proposed address, reopens the same stores, and
publishes the address and its fallback in one shared Keychain update. The rollout awaits
the [Apple checks and security review](todo.md#homeserver-handoff-net-01-2027-01-01).

**Chat relaunch (OPEN-01, 2027-01-01).** A timeline still filling could show a newly confirmed message without updating the copy used by the next launch. The room now saves the newer live end with the available history while it fills. The cached opening still precedes the live request. [Windows checks and native timing plan](todo.md#chat-relaunch-open-01-2027-01-01).

**Inbox delivery receipts (2027-01-01, `w43/rcp-01`).** Joined chats can receive delivery reports
through account sync with their transcripts closed. The inbox uses the resolved event ID, and the
inbox and chat use one mark per confirmed state. Current reports are persisted by room and event.
The Signal comparison still depends on its bridge emitting delivery events. [Windows checks and
remaining Apple gates](todo.md#inbox-delivery-receipts-rcp-01-2027-01-01).

**iPhone compose and group pictures (2027-01-01, INB-03c).** Compose requests a smaller symbol in its 44 pt glass button. Pins, rows and search share a collage when a visible group has no artwork and at least two thumbnails from current, joined members are in the local cache. WhatsApp group collages pause while any line is hidden because group receiver attribution is unresolved. Two-line pin text awaits a user preview privacy setting. [Windows evidence and Apple acceptance checks](todo.md#iphone-compose-and-group-pictures-2027-01-01-inb-03c).

**WhatsApp number visibility (2027-01-01, `w43/hide-01`).** Manage Numbers applies one
visibility rule to confirmed direct chats across inboxes, merged chat previews and automatic
routes. Bulk hides keep pins eligible unless Include pinned is selected. Restore preserves
the previous number rule and pin order. WhatsApp groups stay outside this rollout pending
reliable group receiver evidence. [Verification](todo.md#whatsapp-number-visibility-2027-01-01).

**Group replies (2027-01-01, TH-01 and TH-02).** The layouts already on `origin/main`
put the quote above the group reply in the same column and use a short chip while the
original is unavailable. A synthetic regression covers three consecutive unresolved replies
and the transition when one original loads. [Verification](todo.md#group-replies-th-01-and-th-02-2027-01-01).

**Live recording waveform (VOICE-02, 2027-01-01).** The pinned Exact Apple renderer positions each RMS window using its capture timestamp. It moves the rounded bars on display frames, holds when input stalls, and starts fresh on a new track. The recorder and public level read use the existing audio pipeline. The [checks](todo.md#live-recording-waveform-voice-02-2027-01-01) separate Windows source verification from the pending Apple and audio comparisons.

**iPhone inbox layout (2027-01-01, INB-03a).** The phone uses one title inset, a glass compose button, semibold names, hairline row dividers, inline preview prefixes and a wider bottom capsule. The 80 pt row minimum and 46 pt avatar diameter are retained. Contract and Bun checks ran on Windows. [Matched iPhone stills, scroll timing and the Mac preview check](evidence/inbox-parity/README.md) are pending.

**iPhone pin status (2027-01-01, INB-03b).** Pins use each visible inbox summary for unread counts, mentions and mute state. A live unread media preview uses a fixed label and clears when the chat is read or the latest message is ineligible. [Windows and pending Apple checks](todo.md#iphone-pin-status-2027-01-01-inb-03b).

**Article link cards (2027-01-01, branch).** LNK-02 puts the article card above authored text, including in the lifted copy. Matching article metadata is scoped to its message, and attached images use the Matrix SDK. ADS-01 is deferred until the deployed bridge and Telegram’s required display, reporting and view handling can be verified. [Windows and pending Mac checks](todo.md#article-link-cards-2027-01-01).

**Message menu and composer (2027-01-01, `w43/nf-mc`).** A message's actions are grouped, quick reactions show the account's own emoji, and lifted media shares the text preview's entrance. Scheduled messages use the reply bar styling. Holding Send gives feedback when it opens a menu. [Windows results and pending Apple checks](todo.md#message-menu-and-composer-2027-01-01).

**Read-only chat footer (2027-01-01, branch).** CHN-01 shows a footer after Matrix confirms that the current user lacks send permission in the open room. It follows changes to power levels and encryption while the chat is open. Drafts are preserved and existing replies remain readable. [Windows and pending Mac checks](todo.md#read-only-chat-footer-2027-01-01).

**Private contact links (2027-01-01, branch).** Explicit links and dismissals live in the account’s local device store. Suggestions require verified direct routes that match one authorized contact card. iMessage email matching preserves local-part case. New Conversation lists linked routes together, and the existing merge can still combine their inbox rows. See [Windows checks and Apple verification still due](todo.md#private-contact-links-people-01-2027-01-01).

**Legacy iMessage direct chats (2027-01-01, `w43/imsg-01`).** The inbox resolves the
bot from iMessage bridge state and matches that Matrix ID against the room's members.
The other participant supplies the generated title and counterpart, and the verified
chat gets the DM layout and iMessage badge. Numeric identifiers use the existing address-book
name match, and unnamed contacts can fall back to a number or decoded email. Push previews
also use the cached bridge identity after confirming membership in the notification sync. [Checks](todo.md#legacy-imessage-direct-chats-2027-01-01).

**Spaces slice 2 review fixes (2026-12-30, `w43/sp-02-spaces-2`).** Private chat management opens from Space Settings. Network and shared-space rules read only the signed-in account’s overrides. The menu symbols and route allowlist match the authored sheets. [Verification](todo.md#spaces-slice-2-review-fixes-2026-12-30) covers the Contract compiler and Bun suites.

**Rich link labels (2026-12-30, `w43/lnk-01-a`).** Timeline anchors retain their labels, Matrix mentions stay inert, and empty formatted bodies fall back to plain text. Suspicious labels disclose their destination, and deceptive addresses require confirmation. The message menu can copy the destination. [Verification](todo.md#rich-link-labels-2026-12-30) covers Bun and the prebuilt Contract compiler.

**Incoming mentions (2027-01-01, `w43/mnt-01`).** Matrix user pills in conversations and replies resolve through room members and stay inert. Rendering distinguishes personal and room pings. Inbox and push previews use names from the local member store when available. Sending and autocomplete await a safe path for repeated edits with the pinned SDK. [Verification and open work](todo.md#incoming-mentions-mnt-01-2027-01-01).

**iPhone media panel (MEDIA-01A, 2027-01-01).** The existing attachment actions scroll within a bounded panel below the composer. The toolbar reserves the panel's space while the keyboard returns. [Windows evidence and pending iPhone checks](todo.md#iphone-media-panel-media-01a-2027-01-01).

**Search, composer and file label candidate (2026-12-30, `w43/ship-split-vcf`).** Search backfill waits for the inbox list and cancels when the login ends. Preview names and receipts use the store while the list settles. Login expiry cancels active preview-name requests and blocks queued and fresh ones. Outgoing sends request background time, the composer is at least 48 points tall at medium text size, and wrapping file labels use an explicit body size. [Verification](todo.md#search-composer-and-file-label-candidate-2026-12-30) compares ordering and chat deletion with `c9bd7ba5`.

**Inbox slot review fixes (2026-12-30, `phone/jan1-a2`).** A missing community row starts a membership check against the homeserver before clearing its slot. The loaded label list can clear a deleted slot on the first launch after an upgrade. Scope selection and new spaces respect sign-out, and the inbox ignores a persisted scope that matches another account's slot. [Regression coverage](todo.md#inbox-slot-review-fixes-2026-12-30).

**iPhone build 20 (2026-12-25).** Settings > Storage shipped from main at `0844987`. The [main AppDrop](https://appdrop.app/d/nb2nfrv68c) serves revision 18 with recipient signing. The paired iPhone 16 Pro received an in-place update from the same archive. CoreDevice reported build 20 under the original bundle ID. Mux stayed closed on the phone. [Release checks](todo.md#iphone-build-20-2026-12-25).

**Local media storage (2026-12-20).** Settings > Storage measures the device's downloaded media and named share copies. Review by chat, cache category, media type and direction before clearing. Reopening a chat can identify previously untagged downloads. Shared and older files remain clearable without assuming a sender. Previews still load normally. Automatic originals are opt-in for the newest 20 messages, including on cellular. The default video threshold is 50 MB and a missing size requires a tap. An optional 100 MB to 10 GB budget removes older downloads first. Never use the SDK's general cache reset for this feature because it also resets conversation state. [Checks and scope](todo.md#local-media-storage-2026-12-20).

**iPhone build 19 and bridge notifications (2026-12-20).** The [main AppDrop](https://appdrop.app/d/nb2nfrv68c) serves revision 17 from `fbc4b3a` with recipient signing. The original installation on the paired iPhone 16 Pro now reports build 19 after an in-place update from build 18. The server filter is deployed. The iPhone clears alerts for the visible conversation on entry and return, and suppresses late ones while the reader is at the newest message. A per-sign-in marker covers fallback alerts even when the extension does not run. The [server filter](../server/README.md#suppressing-bridge-setup-and-imported-history) skips bridge setup and pre-existing history for Mux pushers on Synapse 1.164.0. Text sends narrow toward the right before opening back to the left in chats and focused replies. [Checks and rollout limits](todo.md#chat-notifications-and-curved-sends-2026-12-20) include a synthetic LinkedIn import and iPhone simulator recordings. The [two approved diaries](../docs/exact-feedback/README.md#sent-to-the-exact-team) were sent without command logs or attachments.

**iPhone build 18 (2026-12-17).** The [main AppDrop](https://appdrop.app/d/nb2nfrv68c) serves `bae7612` as revision 16 with recipient signing. It contains the message motion, focused replies and receipt changes below. The original Mux installation on the iPhone 16 Pro now reports 0.1.0 build 18. [Release checks](todo.md#iphone-build-18-2026-12-17) cover both packages and the in-place update. Neither signed-in app was opened.

**Send and receipt motion (2026-12-17, local).** The iPhone conversation and focused replies now move the previous messages, outgoing bubble and receipt together. A direct exchange keeps its own latest confirmed and explicitly read messages. When these differ, the clear gap after Read is about 16 points at standard text size in both views. [Simulator checks](todo.md#send-and-receipt-motion-2026-12-17) cover consecutive replies, long text, voice and the transition to a scrolling list. Shared distribution is unchanged.

**Focused replies and read receipts (2026-12-17, local).** A reference or a reply count opens the original and its linked replies over the blurred iPhone conversation. Tap the original to jump to its highlighted position in the full chat. Text and voice sends keep the exchange open. The last read message in a direct chat keeps its own timestamp, tail and space above the next outgoing run until the reader catches up. [Simulator evidence and remaining checks](todo.md#focused-replies-and-read-receipts-2026-12-17) cover the presentation. Counts reflect loaded replies. An older original can be fetched through the existing bounded timeline search. Shared distribution is unchanged. The Exact team received only the [approved reply diary](../docs/exact-feedback/README.md#sent-to-the-exact-team).

**iPhone message motion (2026-12-16, local).** The signed-in thread now carries text and voice notes from the composer to the message row. The latest confirmed outgoing receipt stays attached until the next send lands and the server accepts it. Incoming typing uses a room-scoped subscription. Swipe and the Reply menu share a focused composer with the selected message above the keyboard. [Checks and remaining device work](todo.md#iphone-message-motion-2026-12-16) include offline iPhone recordings, layout fixes for short screens and the limits of simulator coverage. The shared preview is unchanged. The Exact team received only the [approved diary](../docs/exact-feedback/README.md#sent-to-the-exact-team).

**Simplicity and performance review (2026-12-13).** The [audit of `1fbc7b2`](../docs/reviews/2026-12-13-simplicity-and-performance.md) prioritizes automated write restrictions, sync retry and room transitions. The clearest measured UI opportunity was a half-second wait before revealing history already in memory. The review records proposed changes and verification criteria. Build 17 is unchanged. The Exact team received only the [approved context menu diary](../docs/exact-feedback/README.md#sent-to-the-exact-team).

**Try Mux before signing in (2026-12-13, Exact 2 build 17).** The [welcome screen](../apps/multiplexer/welcome.contract) brings the two choices from the Mux 3 experiment to the original app. Sign in with Matrix opens the existing form and its account guide. Explore sample inbox opens twelve fictional conversations. The sample uses the regular pinned grid, inbox rows, chat bar, message bubbles and keyboard toolbar. [Sample state](../apps/multiplexer/sample-members.contract) lives only for this visit. Done clears replies, drafts, search and chat changes. An existing session still opens the regular inbox. The [shared iPhone preview](https://appdrop.app/d/nb2nfrv68c) serves build 17, revision 15, from `590375b`. The original iPhone installation also reports build 17.

The next candidates from Mux 3 are a read-receipt preference, importing audio into the existing voice draft for review, and copying the full Matrix ID from Settings. Keep the inline recorder. A receipt preference needs separate handling for local read state and public receipts. The existing native test-account guard also protects unrelated writes and must stay independent of this preference.

**iPhone media viewer and build 16 (2026-12-12).** Message photos, the chat media grid and profile pictures now open a zoomable iPhone viewer. Single tap toggles the controls. Double tap zooms at the tapped point or fits the image. Sharing uses the downloaded file. Photos and videos offer retry after a failed download. The [shared AppDrop](https://appdrop.app/d/nb2nfrv68c) served build 16, revision 14. The direct installation was also updated to build 16. See [verification and release checks](todo.md#iphone-media-viewer-2026-12-12).

**Scroll return verified on the affected iPhone (2026-12-12).** Two Mux installations had separate containers. The shared AppDrop updated one to build 15 while the installation with the reported freeze still ran build 13. After an approved in-place update of that installation to build 15, the user confirmed scrolling worked and the [new trace](todo.md#scroll-return-on-the-original-installation-2026-12-12) recorded movement on the first drag after four consecutive returns. The two gesture changes were delivered together on this installation. Use the [build-specific collector](../docs/install.md#iphone) for any future repro.

**iPhone build 15 (2026-12-12).** The [shared AppDrop](https://appdrop.app/d/nb2nfrv68c) serves revision 13 with recipient signing. A Home swipe beginning inside the bottom indicator strip stays outside content gesture handling across screens. [Simulator and release verification](todo.md#home-swipe-and-build-15-2026-12-12) passed. Physical verification followed on the original installation, as recorded above. The framework team received the [Home swipe diary](../docs/exact-feedback/README.md#sent-to-the-exact-team).

**iPhone build 14 (2026-12-12).** The [shared AppDrop](https://appdrop.app/d/nb2nfrv68c) served revision 12 with recipient signing. It includes the scroll changes and diagnostic improvements on the pinned host. See [release checks](todo.md#iphone-build-14-2026-12-12). The framework team received the [packaging diary](../docs/exact-feedback/README.md#sent-to-the-exact-team).

**Scroll return and Exact 3 (2026-12-12).** The local inbox uses passive glass around its controls. The [return tests](todo.md#scroll-return-and-exact-3-2026-12-12) isolate a window pan on Search and improve failure traces in the inbox and presented sheets. R03 still needs physical confirmation. The framework team received the [approved diary](../docs/exact-feedback/README.md#sent-to-the-exact-team). The [Exact 3 import check](../docs/exact3.md) stages all Contract sources separately. Missing device capabilities and differences in the Apple host keep the shipped app on the pinned integration.

**iPhone build 13 (2026-12-12).** The signed-in phone reports build 13 and the main AppDrop serves revision 11 with recipient signing. The bare WhatsApp sent check renders at 80% in both the inbox and the conversation. The [verification record](todo.md#whatsapp-sent-checkmark-2026-12-12) includes the measured screenshots and Exact feedback receipt.

**iPhone build 12 (2026-12-12).** The [main AppDrop](https://appdrop.app/d/nb2nfrv68c)
served revision 10 with recipient signing. The profile improvements and keyboard
fix shipped from `8e4db52`. See the [release checks](todo.md#iphone-build-12-2026-12-12).

**Composer focus (2026-12-12).** The pressable field around Send keeps keyboard
focus. A near miss stays in the draft. The button's hit area is unchanged.

**Profile pictures (2026-12-12).** Chat info and member profiles open a full-screen
picture from the cached preview. Only the viewer requests a larger Matrix image,
cached separately at up to 1440 pixels per side. See the [mobile UX review](todo.md#mobile-ux-review-2026-12-12).
The [feedback log](../docs/exact-feedback/README.md#sent-to-the-exact-team) records the profile picture diary receipt.

**Conversation position (2026-12-11).** Only the first displayed answer can
position a chat at its unread divider. A delayed live answer can still add the
divider without moving a cached conversation, including during manual reading.
Explicit search navigation takes priority. [Build 11](todo.md#iphone-build-11-2026-12-11)
shipped from `61c8e7e` on the [main AppDrop](https://appdrop.app/d/nb2nfrv68c) as revision 9. The [feedback log](../docs/exact-feedback/README.md#sent-to-the-exact-team) records the approved scroll diary submission.

**iPhone build 10 (2026-12-11).** The [main AppDrop](https://appdrop.app/d/nb2nfrv68c)
served revision 8 with recipient signing. The returning-session and chat cache
changes shipped from main at `508e006`. See [release checks](todo.md#iphone-build-10-2026-12-11).

**Returning to a chat (2026-12-11).** The iPhone waits for a session decision before
offering sign-in. Mux can show the last matching inbox and recent conversations from
the session store during sync. Each of up to 40 chats keeps its latest 40 messages
independently. Disk copies are eligible for 24 hours after validation. Read receipts
still require a live timeline. Device contact names stay in memory. See the
[verification notes](todo.md#returning-to-a-chat-2026-12-11). The warm-launch diary was sent with approval.

**Expo Observe (2026-12-09).** Mux uses its existing EAS project for startup and navigation metrics, feature events, fixed operational errors, Settings ratings and Apple fatal signals. A backport adds upstream feedback to the pinned Exact integration. The Apple and web exporters retain approved route templates and remove concrete paths, bound IDs, startup trace text and exception stacks before queueing records. A signed-out production simulator sent a startup measurement and a Getting Started event that were read back from EAS. Build 9 shipped with the conversation swipe-back fix on the [existing AppDrop](https://appdrop.app/d/nb2nfrv68c) as revision 7 with recipient signing. See the [verification record](todo.md#expo-observe-2026-12-09).

**Interactive conversation back swipe (2026-12-09).** The iPhone inbox now mounts
a window of chat rows. On iOS 27.2 with 180 synthetic chats, the median time from
touch-down to the first moving conversation frame went from 279 to 181 ms over
three slow edge swipes per build. The same gesture on a plain UIKit navigation
stack took 147 ms. The pinned Exact integration is sufficient for the change.
The Mac Contacts permission check now guards the iOS-only limited-access case.
The iOS verification was clean and all 14 Mac tests passed.
See the [per-run measurements](evidence/interactive-back-20261209.csv).

**Paste into the composer (2026-12-08):** branch `fix/composer-paste` adds a `paste` listener to
the composer on iPhone and Mac. A pasted photo, screenshot or copied file joins the tray as a
dropped file does; a text paste is unchanged. The contract compiles and the Bun tests pass. It is
not yet reproduced or verified in a signed-in chat, because no valid test password was available
on the Mac mini (`tasks/todo.md`). Do not merge or publish before that check.

**Outgoing receipts (2026-12-07):** the inbox and latest-message status share the same neutral
checkmark. A viewed message has a filled circle. Unseen messages have a dotted circle,
except WhatsApp shows the bare check until delivery is confirmed. The original double checks
and all six new WhatsApp/Signal states were observed on an iPhone simulator. Build 8
updated the original iPhone app in place and is available on the main AppDrop as revision 6.

**Shared iPhone releases (2026-12-07):** all testers use the existing main AppDrop link
`nb2nfrv68c` with the original Mux source bundle and recipient signing. Each tester keeps their
own Apple account. This stream updates copies installed from that link. The separate direct
install was updated from build 1 to 7. The publisher checks the drop before uploading and
verifies its revision afterward. A recipient-signed device update remains to be verified.

**KLIPY GIF search (2026-12-07):** the December 5 overscroll distribution receipt recorded an
empty default for the app key. Both trending and typed searches returned immediately without
a request. The Apple release build now checks the compiled module's setting before packaging.
Development builds still allow a missing key. A normally launched iPhone simulator with a
synthetic chat rendered live results for `cats`; selecting Dancing Cats staged its animated
image. Build 7's preview IPA contains the configured key and the notification extension.
The existing main AppDrop link serves it as revision 5, verified against the public API.

**Quoted reply from the unread inbox (2026-12-07):** the original iPhone 17 Expo
Simulator build showed the outgoing quote and bubble before the receipt. The UX
change shows `Sending…` while pending and the actual receipt during the flight.
The separate MatrixCore change wakes at the timeline's quiet deadline. Five
Swift samples put the 150 ms quiet wait at 212 ms before and 152 ms after at the
median. Five uncached chat opens per build measured 0.95 s before and 0.85 s
after at the median, with a slower 1.25 s candidate run. Warm full-flow times
were 18.80 s and 18.67 s at the median with overlapping ranges. The combined
cloud replay sent the quoted reply and the receiver verified its event relation.
75 Bun tests and 14 native iOS tests passed. See [recordings and raw data](evidence/quoted-reply-20261207/README.md).

**Overscroll lights (2026-12-05, branch `feat/overscroll-lights`):** Flint's overscroll effect,
in the logo's colors (turquoise, blue, lime from `docs/brand.md`). A native module view behind the
chat list follows the list's UIScrollView offset (key-value observing) in UIKit's scroll frame, so
a pull writes no per-frame state; a second instance in front draws only the 1-point strip over the
header's separator cover, so no line shows. The header drops its soft-edge material while the list
is pulled past its top (`roomsPulled`, written once per crossing). Exact limits: no scroll range
past a list's end and no scroll timeline on a `list` at the integration revision, so the rows do
not spread and nothing glows (findings 183 to 186). Verified on a Simulator with a local
sample-chat fixture (not committed); not on a phone or with a real account.

The daily-use stack review on 2026-11-18 found a delivery-cache write race, unnecessary
full-transcript work during inbox refresh, and a send animation that could start while
the destination was still off screen. The review fixes are grouped on the stack tip.
A local Bun microbenchmark alternating the original and revised inbox loader on the
same 411 synthetic rooms (200 measured calls per version) took 0.18 ms vs 0.16 ms at
the median and 0.54 ms vs 0.30 ms at p95. These timings cover JavaScript projection
with an immediate native fixture. Phone startup, sync and rendering need separate measurement.

**Daily-use fixes, a stack of five (2026-11-18, branches `fix/reply-quote-layout` ->
`feat/message-menu-motion` -> `fix/send-scrolls-to-end-first` -> `feat/delivery-ticks` ->
`fix/quiet-old-message-notifications`):** each fault was reproduced first on the owned
Simulator as `@test1`. (1) Reply: a long link ran under the close button; the reply bar and
the quote are now cards that cut with an ellipsis, and a tap on a quote pages to the quoted
message and marks it (`QuotedMessage.eventId`). (2) Message menu: it appeared complete in
its first frame; the blur, reactions and actions now animate in and the menu fades out. The
host places the lifted copy in one frame, so the bubble's own move is not animated (Exact
finding). (3) Send from higher up: `scrollIntoView` to the optimistic row did nothing, the
chat stayed and the flight faded; now the chat scrolls when the row exists and the flight
waits for the end (`flightHold`). (4) Ticks: one = sent, two = delivered, two tinted = read,
in the chat status line and the inbox. "Delivered" reads the bridges'
`com.beeper.message_send_status` events (`Deliveries.swift`); this replaces the 2026-11-03
"Sent, not Delivered" choice. The server option `matrix.message_status_events` is off on all
three bridges, so real WhatsApp ticks wait for Rami's yes to turn it on; Instagram and
LinkedIn bridges report no delivery. (5) Notifications: a bridge fills a new chat with up to
50 old messages and the server pushes each; the extension now shows a message more than ten
minutes old as a quiet notification and keeps one per chat (`NotificationAge.swift`). iOS
cannot drop a notification without Apple's filtering entitlement. Tap routing and removal on
open are already in main since PR #29; no defect was found by reading, and the phone was not
reachable, so its installed build is unknown (the last recorded install is 2026-11-12, before
PR #29). Limits: no physical-phone check; the quiet path has unit tests only, since a test
user cannot send a message with an old time; delivery reports arrive only while a chat is
open. See `tasks/todo.md`.

**Conversation notification cleanup (2026-11-14, PR #29):** opening a visible chat
removes its delivered, account-scoped notifications without waiting for sync or read
receipts. Injected iOS 26.5 notifications reproduced the original failure. Inbox
navigation and fresh banner taps now remove all matching siblings and preserve
other-room and other-account controls. A same-chat foreground tap exposed unchanged
resource arguments; including the visit identity fixes that replay too. Old unscoped
banners are retained. Six focused native/TS checks and 14 native iOS tests pass;
light/dark checks and 16 largest-text screens are clean. Physical delivery and
foreground suppression remain separate. The cleanup diary was sent with explicit
approval, receipt `bd01a39d-7eeb-49af-8aaa-4da06a4a6d4e`: one diary, zero logs or attachments.

**Notification tap routing (2026-11-14, `fix/notification-tap-navigation`):**
a new branch starts at main `f9fea095c95f30573420255064fde7d48d43ae5d`.
Reproduced a simulated remote banner returning to the previous Settings screen
on the owned simulator as a test user. A probe compiling Exact's actual native
receiver also fails: the room/event payload raises no activation event.
The extension omits the host activation entry. Rami approved a pinned-format
adapter with tests on 2026-11-14, overriding P3.7's prior team-consultation note.
The adapter attaches the account-scoped destination before enrichment. Native
receiver and fallback regressions pass. Real sandbox APNs taps on iOS 26.5 open the
destination from Settings, another chat, and a terminated app. The other-chat replay
also exposed shared chat state reading the first room in the stack; opening a chat
now saves its draft and resets the old stack. Injected fallback and different-account
banner taps pass. Full native verification is clean: 14 tests, light/dark checks,
and 16 screens at the largest text size. Physical distribution taps
remain unverified for this change. See `docs/notification-taps.md`.

**Installed-app links (2026-11-14, branch `fix/open-links-in-installed-apps`):** replaces PR #27's
site list. A tapped web link first asks iOS to open it only in an app that claims it (universal
links only); with none, the in-app browser opens. Any app Rami has (Google Maps, Google Photos,
Instagram, ...) works without a list. Mac links still go to the default browser.

**Member actions (2026-11-14, branch `feat/member-actions`):** "Message" on a member's page
works on every network: MatrixCore `directChat(with:)` reuses the `m.direct` chat, else asks the
person's own bridge (`resolve_identifier` takes a ghost's id; `create_dm` opens the DM). The 1:1
info page has "Open in <network>". Server: `ghost_extra_profile_info` on for all bridges (Rami's
ok), and `phone_numbers_in_profile` for WhatsApp and LinkedIn. Fact: bridgev2 stores identifiers
only while that option is on, so old Instagram ghosts had none; our patched Instagram bridge
(rami-maalouf/meta `ig-identifiers-deploy`, built on the server) publishes the stored usernames.
**Network links (2026-11-14, branch `fix/open-in-network-apps`, on PR #24's branch):** links
to network sites (Instagram reels, profiles, ...) now go to iOS `openURL`, so the installed app
opens them, as in Beeper; other links keep the in-app browser. The member page has "Open in
<network>": bridge identifiers from the profile (MSC4133 field `com.beeper.bridge.identifiers`),
else the WhatsApp phone or LinkedIn id from the Matrix id. Facts (read-only server queries): the
bridges store Instagram usernames but publish none, because `ghost_extra_profile_info` is off;
Synapse advertises MSC4133 stable. Live reels arrive as `m.video` and play in the app; backfilled
reels are images with `com.beeper.unresolved_media`. Both server steps wait for Rami (todo.md).
Test users only; no real account, no server change.
**Send velocity correction (2026-11-13):** native probes confirmed that the rise cap omitted
space below the bubble, moving the target another 24.4 points after the rise began. The cap
now includes the row suffix. Receipt heights settle immediately on all open-room rows during
flight, intentionally suspending their height springs for about one second so end-follow does
not restart. Template spring parameters and phase timings, Mux layout and delivery identities
are preserved. Short and multiline traces leave only a 0.8-point late correction; final native
recordings show the earlier continuous rise and aligned handoff. Verification: 49 TS tests,
14 native tests, light/dark and 16 largest-text screens clean. Scoped Claude review found no
runtime defects; documentation was updated. Physical iPhone pacing and Mac remain unverified.
Evidence: `tasks/evidence/2026-11-13-send-velocity.json`. Navigation now also clears stale composer focus: a saved-draft send keeps a closed keyboard
closed, confirmed in a fresh standalone recording. The new velocity diary is local and not approved to send.

**Send coordination revision (2026-11-13, validated):** Rami rejected the previous
motion and explicitly chose to retain Mux's composer and keyboard layout. Prior evidence
shows gradual list movement only, not visual equivalence to the template. The revision
uses an immediate optimistic row with an exact native presentation identity, coordinates
receipt space, and retains the template's flight phases around the existing toolbar.
Three live MatrixCore send tests, 49 TypeScript tests and 14 native iOS tests pass.
Light/dark and 16 largest-text screens are clean. Installed native recordings show concurrent
list movement and aligned single-line/multiline handoffs; physical iPhone pacing remains
unmeasured. Review completed without actionable findings. Evidence:
`tasks/evidence/2026-11-13-send-coordination.json`. Coordination diary sent with separate approval: `1fd77ab5-6f7b-4405-a4cb-7c2e74ce999d`; one diary, zero logs or attachments.

**Send-list motion follow-up (2026-11-13):** reproduced the abrupt list movement in the
previous standalone recording. The transcript now selects smooth automatic end-follow, with
`auto` under reduced motion, matching the template. The recorded preceding row now traverses
16 visible position updates over about 0.27 seconds instead of one sampled jump. Unread/search
keyed reveals keep their independent immediate behavior on the validated Exact integration.
14 native tests pass; light/dark checks and 16 largest-text screens are clean.
Evidence: `tasks/evidence/2026-11-13-send-list-motion.json`.
The follow-up diary was sent with separate approval, receipt `06db05a9-355a-474a-8e44-807ea1d18f0f` (one diary, zero command logs or attachments).

**Outgoing message animation (2026-11-13):** the Exact chat template's composer-to-bubble
spring flight now follows the actual queued Matrix message, including identical sends.
A session-scoped UIKit measurement supplies the displayed composer origin; no Exact source
changes are needed. Native recordings inspected takeoff, squash, rise, growth and handoff.
Drives cover multiline replies, rapid sends, newer draft retention, navigation cancellation,
reduced motion and sending from earlier in the conversation. Verification: 14 iOS tests,
light/dark checks and 16 largest-text screens clean; 45 TypeScript tests and 2 live MatrixCore
send identity/delivery tests pass. Mac tests could not build because this checkout lacks the
SDK's macOS arm64 slice; physical iPhone frame pacing is unmeasured. Both test sessions signed
out and the owned simulator shut down. Review completed with no actionable findings.
Feature branch `feat/message-send-animation` is based on main `fdbfa3c`; PR [#26](https://github.com/rami-maalouf/multiplexer/pull/26) is open.
The animation diary was sent with approval, receipt `2f4ff629-9277-4a43-a9c6-c6dbba6af9a6` (one diary, zero command logs or attachments). The comparison diary remains local.

**Group sender profiles (2026-11-12, PR #24):** avatar taps already use one network-independent
route, but direct entry never requested members and the profile depended on a six-person
info preview. Added an independent selected-member resource, native selection before the
limit/media downloads, and timeline identity fallback. Platform-touch iOS drive opens test2
with limit 1 and Close returns to the composer; light/dark screenshots inspected. The live
regression and 45 TypeScript tests pass. Full iOS verify is clean: 14 tests, light/dark checks and 16 largest-text screens. Live bridge-specific
accounts and macOS not exercised; no real account or server configuration modified.
The task diary was sent with approval, receipt `e584da31-3ea8-456b-bbc4-d3fda3238d90`
(one diary, no logs or attachments).

**Phone contacts integration (2026-11-12, PR #21):** current main is integrated without
losing login help, push, avatars or member pages. Saved people keep separate phone choices
even when one number has a chat; failed bridge refreshes retain cached values and wait 30 s
before retrying. Account choice is a neutral prompt, and the chooser wraps correctly at the
real largest native text size. Native display captures were inspected in light/dark.
The signed-in test-account drive verified off/on, system refusal, revocation, seven synthetic
contacts, search and account choice, then signed out. Final checks: 68 Bun passes (7 artifact
skips), 25 focused core passes, 14 native tests and 16 largest-text screens clean (250.3 s).
Eight earlier live search/avatar checks also passed. Review findings are resolved; the
follow-up source and simplification passes have no findings. Forty core copies match.
Physical and real connected bridge acceptance, true limited-contact selection and bridged
room creation remain unverified. Main/AppDrop were not changed by this PR update.
Receipt: `tasks/evidence/contacts-pr21-integration-20261112.json`.
Original contacts diary was sent with approval (`402f5667-525f-4a76-afca-aaf3e107a941`);
the integration follow-up diary was sent with explicit approval
(`8266a8d3-8d4c-4dbc-8932-0cfbef0edc0e`): one diary, zero command logs, no attachments.

**Main and AppDrop published (2026-11-12):** main `1686cd1` contains PRs #22 and
#23, login help, all pending work, and the 11 previously unpushed local-main commits.
GitHub confirms both PRs merged. Final verification: 14 native tests, light/dark and
16 largest-text screens clean; 68 Bun checks and 21 demo-tool tests pass. The separate
communication fixture and all five fresh archive assertions pass. Build 6 was published
to the existing AppDrop link as revision 3, confirmed through its public API; upload
returned no warnings. The IPA contains the notification service, shared access, production
push and communication configuration with matching symbols. Access/signing mode was not
changed: owner-team setup and final AppDrop signing, installation and locked-phone push
remain unverified. No TestFlight upload, real-account access or live server changes.
Receipt: `tasks/evidence/appdrop-main-20261112.json`.
Release diary subsequently sent with explicit approval: `dc85afe6-72cc-4298-a4bf-635dc4e3d139`
(one diary, zero command logs, no attachments).

**Main integration and preview preparation (2026-11-12):** at Rami's request,
combined current main, PR #22 (reliable push/distribution), PR #23 (bridged profile
pictures), the login help and all pending tracked work. Push and avatar production
sources match their reviewed PR heads; the only app-view delta from #22 is login help.
Contract/TypeScript passes; 68 Bun checks pass (7 artifact/Simulator-gated skips), and
the gated communication-intent Simulator fixture separately passes. Combined native
verification passes all 14 authored tests, light/dark and 16 body-53 screens in 268.4 s.
All 39 MatrixCore app copies match canonical sources. Main push and AppDrop publication
subsequently completed (receipt above). No real account or live server was modified.

**Login help (2026-11-12):** the signed-out form now offers "New to Mux? Start here".
A native, scrollable Getting Started sheet explains Matrix accounts, server/user/password
fields, and bridges, with links to the repository and server setup guide. Closing it keeps
the draft credentials. iOS verification passed all 13 authored tests and light/dark plus
15 largest-text screens; separate open-sheet and bottom-link captures passed light/dark
checks at body 53. No account or server was modified. Physical iPhone/macOS remain unchecked.
The task is committed locally without the pre-existing edits; those remain preserved in
the working tree. Feedback finding 166 was sent with approval (receipt `8fbdbfd5-a50f-42b6-8faf-6a0277eaa0ed`).

**Account privacy (2026-11-10):** public instructions use an explicit test-account
allowlist; private identities and lookup details live in ignored `.local/accounts.md`.
Tracked account references are generalized. Runtime behavior and existing git history
are unchanged; the local note is not included in commits.

**Self-hosted iPhone builds (2026-11-12, PR #22):** the owner install and
self-hosted forks use one Apple team/bundle/gateway configuration. A configure
command saves the ignored local settings and synchronizes the manifest; runtime,
session groups, pusher routes and all packagers derive the same identity.
Both development profiles are checked before building. The default phone build
was rebuilt and installed, with configured runtime metadata and strict app/service
signatures verified; no real account was accessed. A fresh production export and
all 74 Bun checks pass with no skips; 13 native iOS tests pass. Custom settings,
Swift runtime bundles and profile mismatches have fixture evidence, not a second
Apple team's live deployment. The public Exact base plus bundled MIT-licensed
integration patch reproduced the validated source tree exactly; full toolchain
provisioning on another Mac is not claimed. AppDrop credential sharing is optional
and was not enabled. Setup: `docs/iphone-self-hosting.md`.

**Push across distribution channels (2026-11-12, PR #22):** the published AppDrop
revision 2 reports `pushNotifications: false`, no extensions, and its downloaded
IPA has no notification service or communication activity type. Exact's share
command bypasses the post-build packager. `scripts/preview-ios.ts` now builds
through the production archive path and refuses incomplete notification bundles
before producing an IPA. A fresh release archive and Xcode distribution export
passed all artifact checks, including production APNs and communication grants
in the signed app/profile. Final combined Bun run: 64 passed, no skips. Both
gateway routes are active with the expected team/topic (read-only audit).
The preview replacement is prepared but not uploaded: AppDrop's owner-team
People you approve mode requires the owner's App Store Connect authorization
and creates an AppDrop App Manager API key. Existing preview mode remains
unchanged. No TestFlight upload or physical production delivery is claimed.
See `tasks/evidence/notification-distribution-20261112.json`.

**Sender photos in iPhone notifications (2026-11-12, PR #22):** notification
content now includes the actual sender identity and profile media URL. The service
extension fetches a static 160 px thumbnail through the authenticated homeserver
(no redirects, 2 s total deadline, 512 KiB cap), then donates an incoming message
intent for the native sender-avatar layout. Text is ready as the fallback before
photo work; missing/corrupt photos use a local initials image. First uncached and
terminated-app real sandbox banners showed the test sender's photo (497/452 ms,
18 MB). The final initials fallback was visually inspected.
Three focused thumbnail tests, two live plain/encrypted push tests, 13 native app
tests, the native intent fixture and 52 Bun checks pass; five distribution artifact checks skip
without artifacts. The device installer refuses old profiles before replacing the
working phone build. Communication Notifications is now enabled on the Apple app
identifier, and the regenerated development profile grants it. The avatar build
is installed on the paired iPhone; strict signatures, development APNs, shared
storage, device coverage and intent activity types pass verification. The initial
device connection reset; packaging and installation succeeded on retry without
launching the app. A real profile exposed a preflight JSON conversion bug with
certificate/date values: only the entitlement dictionary is now converted, with
a regression fixture. The final Bun run passed 57 tests, with five artifact skips.
Physical locked-phone avatar delivery still needs a natural incoming message
after Rami opens Mux once. No real account was accessed. The prior
approved diary was sent separately (receipt in the feedback index); new avatar
notes stay local. See `tasks/evidence/notification-avatars-20261112.json`.

**iPhone push reliability (2026-11-12, `fix/reliable-mobile-push`):** a fresh ordinary
Exact install lacked APNs/App Group entitlements and the notification extension;
`bun scripts/install-ios.ts` now builds, packages and reinstalls as one operation.
A native regression against main reproduced deletion of a working pusher before a
failed replacement. Replacement now sets first, preserves current session tokens,
guards session identity, and keeps failed disables retryable. Registration is
serialized, retried every 30 s after failure while visible, and refreshed on return.
51 automated tests pass (5 distribution-artifact cases skipped), Contract/TypeScript
returns `[]`, and all 13 native iOS tests pass. Real sandbox pushes showed sender/text
in the background and after termination; the final terminated banner was visually
inspected. Extension outcomes were 119-227 ms and 14-18 MB. The complete installer
built and installed on the paired iPhone; strict signatures, development APNs and
shared groups pass for app/extension. The phone app was not launched and no real
account was accessed: physical locked-phone acceptance still needs Rami to open
Mux once and receive a natural message. Gateway diagnostics were read-only; no
server configuration changed. Test sign-out returned the pusher count to zero.
Evidence: `tasks/evidence/push-reliability-20261112.json`.

**Bridge profile pictures (2026-11-12, `fix/bridge-profile-pictures`):** fixed the missing
member-avatar fallback for one-to-one rooms without `m.room.avatar`. Inbox, chat info and
small/full-size downloads share one resolver; explicit room avatars still win and groups,
own identity and service members are excluded. The live baseline reproduced empty names
and nil downloads despite a member image. Fixed coverage includes a fresh client after 24
outgoing messages, before opening Members, and a direct-to-group transition. Simulator
inbox and light/dark chat header screenshots were inspected with a synthetic image; the
test account signed out. With explicit approval, read-only Oracle inspection subsequently confirmed member-avatar
state, available source files and successful thumbnail responses for both networks, while
direct-room avatars were absent. No message contents were read or user session created. Notification
sender-photo work is owned by the separate push conversation / PR #22. Native verify passed all 13 tests, light/dark checks were clean, and 15 largest-text screens
had no overflow. All 38 TypeScript tests passed; the avatar fix is published in PR #23 (https://github.com/rami-maalouf/multiplexer/pull/23).


**Public documentation audit (2026-11-10):** source-checked the public entry points,
added docs/install.md, docs/README.md and CONTRIBUTING.md, and corrected stale Mac,
push and server-bootstrap claims. Documented the fixed maintainer push gateway,
plaintext bridge boundary, domain-specific operator scripts and the unpublished
Exact integration dependency. Removed public image links to intentionally private
captures, retaining timestamps and filenames. Updated website copy and bundled
font notices. This was a documentation audit, not a new native build or server
inspection; dated verification below keeps its original scope.

**License (2026-11-10):** at Rami's request, the project's original code is now
GPL-3.0-only. The root LICENSE contains the official GNU GPL v3 text; README.md
declares the scope and copyright, and app package/Cargo metadata agrees. There
was no root license before; Cargo metadata alone declared MIT. Third-party
licenses and asset attribution remain in force. No runtime behavior changed.

**Paired demo edit verified (2026-11-09):** final comparison is
`research/argent-demo/mux-vs-beeper-production-unblurred-r1.mp4`; matching native-resolution
Beeper-only cut is `research/argent-demo/beeper-demo-production-unblurred-r1.mp4`.
Both are 25.9 s, 60 fps, 1554 frames, silent and unblurred. Comparison: 1600 x 1440;
Beeper-only: 1206 x 2622. Whole natural flicks, profile open/close, recording, native glass
hold/drag, cancel and top-left back are retained. Long idle waits are cut; no acceleration,
interpolation, UI replacement or blur. Beeper's extra return-to-top flick is preserved;
short idle end holds align the panels. Elapsed recording timers differ because Beeper's
longer automation wait was cut, not because its UI was fabricated.
Edit source: `research/argent-demo/edit-production-r1.json`; existing compositor/frame
remain canonical. Profile and voice scene types stay private unless explicitly unredacted.
Twenty-one tooling tests pass. Corrected `.devin/flows/beeper-profile-voice.yaml` passes
one uninterrupted hardware replay: 27 actions/checks plus 5 echoes, zero failures/warnings.
Its fixture avatar id and portrait stop point are documented exceptions, not generic QA.
Original recorder file remains unchanged; it misidentified the cancel tap as underlying add
and has an unmet Stop-hidden wait because Beeper's AX tree retains stale recording nodes.
The correct Close target, restored idle placeholder and screenshot prove cancellation.
Inspected output profiles at 15 s, both glass expansions at 20.1 s and inboxes at 25.4 s.
Source capture limits remain OPEN: approved Mux full-r1 reported 2 drops; new Beeper full-r2
reported 24, both with zero writer skips. Neither is a zero-drop master; exports preserve
source gaps. Strict acceptance was not weakened. Evidence and hashes:
`tasks/evidence/2026-11-09-paired-profile-voice-production.json`.
Files contain real chats and contact details: local only, mode 0600, no publishing or push.
Raw media stays under mode-0700 private directory. Phone runner released; no sends, account
resets, sign-outs, app/framework changes, rebuilds or overwritten originals.

**Final paired production demo requested (2026-11-09, Beeper runner blocked):** Rami
approves continuing from the Mux preview he likes, wants the matching Beeper version,
then the final side-by-side comparison, not a Mux-only replacement. Preserve the approved
Mux full-r1 source and its disclosed two capture drops; keep the final unblurred and local.
Capture matching natural scroll, mom chat, profile open/close, voice hold/drag/cancel and
visible top-left back in Beeper before assembling the final. Do not substitute old Beeper
footage that lacks the new interactions. Aim for the original roughly 20-second pacing,
trim idle pauses only, preserve real gesture speeds and use the existing verified 60 fps
compositor. Beeper launches, but its accessibility runner failed with xcodebuild 65 /
Timed out while enabling automation mode. A single scoped cleanup/relaunch retry also
failed to log a runner port within 120 s. No Beeper gestures, audio or new video recorded.
Authoring attempt `beeper-profile-voice-20261109-r1` retains its unreadable wait, not a
failed UI assertion. Need iPhone awake/unlocked on Beeper and any automation prompt
approved before retrying; user has been asked. Final edit/export remains pending.

**Profile and liquid-glass recording interaction verified (2026-11-09):** physical iPhone
walkthrough and independent 17-step replay passed: open the same pinned mom conversation
(now locally named Mama; its profile still identifies the shared name Wafaa), open/close
profile, start recording, hold 600 ms and drag left over 1200 ms, then cancel and prove idle.
Inspected raw frames show the stop button growing and bridging into the waveform capsule.
No sends, app/framework changes, rebuilds or edits to previous media. `--voice` now includes
profile first and cancellation in a finally block; `--contact Mama` selects the current label.
Twenty tooling tests pass, including interrupted-gesture cleanup and rejected-capture status.
Full diagnostic preview: `research/argent-demo/private/mux-profile-voice-full-r1/source.mov`,
61.86 s, native 1206 x 2622, silent, untouched. Profile starts near 37 s; audio near 44 s.
NOT a clean accepted master: full r1 reported 2 capture drops, r2 reported 9; both retained
all received frames. Pilot reported 7 drops. An instrumented r3 finalized video but its
JSON failed on an invalid dropped-sample timestamp; omit that invalid timestamp in the
new diagnostics. Instrumented r4 retained 2230/2230 frames, zero writer skips/waits, but
reported 23 drops, all during 47.39-48.94 s in the voice segment, without Apple's standard
reason attachment. Root cause is unresolved; do not attribute it to app rendering or relax
the zero-drop guard. Need capture-path investigation or a native iPhone recording path.
Beeper remains deferred pending Mux review. Existing deprecated AVAssetWriter calls compile
with macOS 27 warnings; API migration is not part of this demo interaction change.

**Profile-before-voice demo requested (2026-11-09, phone locked):** extend the mom-chat
sequence with tap chat-header profile, show the profile briefly, close it, then start
voice recording, hold/drag the red stop control, and cancel without sending. The Mux
raw driver now accepts `--profile`: after chat scrolling it targets `chat-title` by exact
accessibility id, verifies `info-name` and `close-info`, taps the fresh Close control,
and verifies the profile is hidden and composer visible. Eighteen demo tests pass,
including rejection of a misleading label on a Send control and unverified Beeper
profile targets. No app/framework source or existing media changed. Live authoring
started before launch, but CoreDevice refused restart because the iPhone is locked
(10002 / FBSOpenApplicationErrorDomain 7); zero steps, no video or audio recorded.
Blocked take `mux-profile-voice-20261109-r1` was finished empty and is not a usable flow.
Only this phone's automation resources were released. Need Rami to unlock and leave
Mux open on USB, then verify/capture the profile and voice interaction. Audio automation
and the Beeper extension are not yet implemented or verified; do not claim a new raw take.

**iPhone updated in place (2026-11-09):** Rami requested the latest local build and then
confirmed, "Yep. It looks good to me." Built and installed development Mux with
`bun apps/multiplexer/exact.mjs ios --device --phone <phone-udid>`. Installer returned
success; the bundle remains `com.ramimaalouf.multiplexer`, team `3V2UU7RRK9`, and its
signature passed deep/strict verification. No uninstall, reset, sign-out or app-identity
change. Build included the existing uncommitted PushRegistration.swift change as-is;
no app/framework source was edited or committed for delivery. Automated pre-update
retention checks were blocked by the locked phone; record the user's acceptance, not
an independent audit of every pin or low-priority room. Scoped runner cleanup completed.
Audio-control hold/drag/cancel and Beeper capture remain future demo work; no recording
or sending was performed during this update. Receipt: `tasks/evidence/iphone-update-20261109.json`.

**Raw Mux take ready for review (2026-11-09):** Rami confirms normal finger scrolling
is smooth, accepted the natural-flick pilot as better, and requested the whole Mux flow first.
New raw master: `research/argent-demo/private/mux-raw-natural-r3/source.mov`, untouched
1206 x 2622, 45.373 s, 2114 frames, silent. No added blur, resize, compositing, retiming or
post-capture encoding. Inbox and conversation use 300-parameter momentum-enabled flicks
with settling time; back is a tap on the fresh accessible top-left `back` button. Inbox return
was verified. App/framework code and existing edited exports are unchanged. Phone runner released.

The first full natural take was rejected: its writer skipped 668 of 2153 received frames.
Recorder now waits briefly for encoder readiness instead of discarding a sample, times out
rather than hanging, and rejects recordings with reported frame loss. The final take wrote
2114/2114 samples with zero skips/drops and seven readiness waits. Fifteen tests pass, including
native readiness/timeout, flick timing and unique top-left-button tests. A transient cold-launch
error was recovered by normal launch; `--current-inbox` verifies the prepared state without a
cold restart. Source cadence still has gaps up to 100 ms during motion; do not claim perfect
60-Hz motion or blame app rendering. Rami must review the full raw take before Beeper or edits.
Legacy canonical YAML flows still describe the earlier choreography; the updated raw driver
and this take's private recorded flow use natural flicks and the button. Evidence:
`tasks/evidence/2026-11-09-natural-raw-mux.json`.

**Scroll-cadence follow-up (2026-11-09, export fix verified; upstream diagnosis open):**
Rami requested an unblurred preview and reported worse stutter in Mux. Earlier verification
covered privacy and format, not adequate motion-cadence acceptance. The 30-fps compositor
was discarding captured motion updates: one Beeper drag went from 31 visible updates to 20,
and one Mux drag from 10 to 7. Default export is now 60 fps with no interpolation; the same
original takes produce `research/argent-demo/mux-vs-beeper-unblurred-60fps.mp4` (20 s,
1600 x 1440, 1200 frames, silent). Those two windows now retain 31 and 10 updates.
Twelve tests pass, including a real alternating-60-Hz fixture that failed before the fix.
Masks remain the default, with explicit `--unredacted` options for the renderer and frame.
The 60-fps masked regression passed 1620 OCR checks; the legacy 30-fps export still passes.

The source still contains Mux pauses up to 183 ms. Instrumented repeat takes wrote every
received frame (Beeper 1023/1023; Mux 1583/1583), with zero writer skips or reported capture
drops. Incoming gaps vary across runs, so these recordings do not establish app-frame FPS
or prove a Mux rendering bug. The phone runner is released. Rami confirms normal finger
scrolling is smooth; next prove the raw natural-flick capture. No app/framework code changed,
no messages sent, and no public media upload. Evidence: `tasks/evidence/2026-11-09-scroll-cadence.json`.

**Paired Argent demo (2026-11-09, initial masked export):** both installed apps were driven by
Argent 0.25.2 on the same USB-connected iPhone 16 Pro. Argent cannot record physical
iOS video, so `demo/capture-phone.swift` captured the wired AVFoundation screen source
at 1206 x 2622 with original frame timestamps. Keeping the phone unlocked resolved the
no-frame capture failure. The approved workflow is inbox scroll, family conversation,
conversation scroll, back; no sends, reactions, deletions or deliberate read-state actions.
Both saved flows in `.devin/flows/` passed full replays. Beeper's pinned button has no
accessible name, so its saved flow uses the recorded family-avatar id and needs refreshing
if that picture changes; the capture script derives a fresh parent-button frame instead.

The final local artifact is `research/argent-demo/mux-vs-beeper.mp4`: 20 seconds,
1600 x 1440, 30 fps, 600 frames, no audio. Pauses are edited, not gesture speed.
Inbox content and transitions have coarse downsampling, strong blur and dark backing.
A safe initial native header is held over masked scenes because real scrolling rows
show through the glass header. Status chrome is hidden; the approved conversation
remains readable. Initial source headers were visually reviewed. The final contact sheet,
transition frames and full-resolution samples were inspected; English/Arabic OCR checked
all 405 masked frames on both sides (810 checks), with zero text findings. Ten Python
unit/integration tests passed. Evidence: `tasks/evidence/2026-11-09-argent-demo.json`.

Unredacted source copies are under `research/argent-demo/private/` (gitignored, local
only); probes and failed drafts also remain local and must not be shared. Only the final
linked export has passed the complete privacy check. Actual UI differences remain,
including Wafaa/Mama, link-preview layout and voice controls. No pixel-parity claim is made.

**Expo Exact migration (2026-11-09):** Mux now builds against the shared
`expo-exact` checkout on branch `local/mux-integration` (was
`exact2-multiplexer-integration`). App path rewrites landed in this repo; Mux's
local Exact fixes (scroll return, keyboard toolbar under glass, navigation tint,
recording levels, archive packaging, Mac toolbar click) are committed there as
`8536d208c`. The final app dependency paths use `expo-exact`; the initial
`update` omission of package file dependencies remains recorded as finding 46.
Verification on the new checkout: 38 Bun tests, contract
`[]`, iOS verify 13/13, Mac authored tests 13/13, framework caps clean, Mac
toolbar suite 25/25, and the targeted iOS Swift suites green (one XCTSkip for a
pre-existing window-release assertion that also fails on the old checkout).

**Mac merge preparation (2026-11-09):** integrated main `04905bb` into the Mac
branch, preserving the CLI and TestFlight updates. The only manual conflict was
additive plan/status text and the SDK risk entry; both build paths remain documented.
Combined verification: 42 core tests passed, one credential-dependent test skipped,
43 Bun tests passed, and the Contract/TypeScript gate returned `[]`.

**New conversation (2026-11-09):** Cmd+N now opens a dedicated contact picker;
Cmd+K retains existing chat search. The Mac sidebar stays visible, account filtering
includes Matrix and discovered bridge logins, and explicit selection opens a new or
existing direct room with the normal composer. Group, Blast and Join are outside
this direct-chat slice. MatrixCore owns discovery, contact search, identifier
resolution and room creation; native/UI replies remain bound to account and visit.
Bearer requests accept only the homeserver HTTPS origin and refuse redirects.

The completed review receipt `mux-new-conversation-20261108-quality` retained three
availability defects. All are corrected: discovery failure preserves Matrix,
individual bridge failure preserves other contacts with a warning, and identifier
404 becomes an empty search. Fifteen conversation fixtures and the full native core
suite pass (42 passed, one credential-dependent test skipped). The separate real
integration test passed self/peer DM creation-or-reuse, immediate reuse and m.direct
preservation. It does not force a fresh creation branch. All 38 Bun tests and 13
Mac authored tests pass. A test-account drive opened the picker, selected a full
Matrix ID, opened the composer, sent a server-confirmed message, verified Cmd+N,
Cmd+K, Cancel and Escape, and signed out. Light 900x700 and dark 700x600 captures
were inspected. No connected real-account bridge contacts or bridge DM creation
were exercised; those remain a runtime verification limit. Shared iOS runtime was
not rerun. Evidence: `tasks/evidence/mac-new-conversation.json`.

**Remaining Mac features (2026-11-08):** desktop Enter/Shift+Enter, Cmd+K
conversation search (Cmd+N superseded by the picker above), hover, context menus and staged file drops are implemented.
The header and bottom controls use Mac spacing without the phone's negative
insets; the header retains merged-network switching. The native module supplies
unfiltered live summaries for local notifications and the global unread Dock
badge, and the manifest enables `keepRunning`. Snapshot policy suppresses history,
outgoing messages, focused chats and muted children of merges. Pending delivery
survives ordinary refreshes and cancels on account/permission changes. Notification
clicks validate against the current Keychain account before opening a room.

Native auth-free MatrixCore tests pass 27/27 on Mac (commit `5cd0b8c`); iOS keeps
its default package selection. All 38 TypeScript tests and all 12 Mac authored
tests pass. A real test-account file drop and send succeeded. Light/dark and
700x600 screenshots were inspected. A hidden-window test received a new message,
reported one delivered local notification and a Dock badge of 12. Agent delivery
is intercepted; no actual macOS system banner has been verified. Final chooser
and merged-network screenshots were inspected in light/dark; the selector changed
the open test room from WhatsApp to Instagram. A notification click opened the
right room while signed in, and the same saved entry left a signed-out launch on
sign-in. The test account signed out and the badge cleared. App commit `fdce07a`. Latest normal bundle rebuilt and reopened; native window
inspected read-only at the inbox, with no real-account room opened.

Independent `ce-code-review` receipt: `mac-20261108-remaining`, completed in
`/tmp/compound-engineering-501/ce-code-review/mac-20261108-remaining`.
All three actionable findings have local fixes and regression evidence.
Distribution preparation is committed as `af9ddca`: a supplied production-bundle
wrapper and operator guide. This Mac has no valid Developer ID Application
identity; the existing app has development trust. Signing, real DMG generation,
notarization, clean-Mac installation and updates remain unverified. No upload,
notarization or update feed was configured. The underlying Exact glass fault
remains open; the app uses its verified ungrouped-composer workaround. Shared iOS
runtime and native IME composition were not rechecked in this Mac session.


**Mac send-crash workaround (2026-11-08):** after a normal-app Send closed Mux,
the crash report confirmed main-thread SIGTRAP in AppKit layout. Removing only the
composer glass group survived three test-account sends. The final implementation
asks the native module whether composer glass can be grouped: false on macOS,
true on iOS. A slot wrapper shares all composer controls and selects a grouped or
ungrouped row. Contract/TypeScript checks and all Mac authored tests pass; all 13
TypeScript tests pass. Five consecutive sends on the final Mac build appeared in
the test chat, then the account signed out. Light/dark captures inspected at
`.exact/mac/send-fixed-{light,dark}.png`; existing Mac chrome overlaps remain.
The framework's underlying glass fault (157) stays open; this is an app workaround.
The iOS branch keeps spacing 8 but has no new native runtime verification this turn.


**Mac sign-in click (2026-11-08):** reproduced an enabled toolbar button ignoring
clicks in the normal Mac app. Return from the password field signed in; the running
user session is left open. Root cause: AppKit forwards item.action changes to the
custom NSButton, replacing its specialized handler on toolbar sync. Exact local
commit `9a78f32cd9` restores the button target/action each refresh, integrated as
`afac7b1370`. The native regression failed before the fix; all 24 HeaderMacTests
pass afterward, and caps passes. Corrected app build completed; no upstream PR or
feedback send for this new finding (159).


**Mac follow-up (2026-11-08):** Rami approved sending the three diaries and opening
Exact fixes. Sent 3 diaries/19 command records, receipt
`d4e3cf84-6906-40a6-8113-9d12066c2420`. Public Exact PRs #1603 (Mac command docs)
and #1604 (reserve stdio replies before native modules start) are open. Carrier
regression failed before the change; driver tests pass 49 with 1 browser test
skipped, the full Mac host builds and a live state drive passes. Caps passes.
The full app still traps after Send as the test account; signed out afterward.
An account-free composer probe crashed with SIGTRAP in one of two consecutive
authored-test runs; manual drives passed. `tools/mac-glass-probe/` preserves the
intermittent reduction. Its stack and shared root cause are still unproved; no
glass fix is claimed. Finding 157 and daily-Mac readiness stay open.


**Mac spike (2026-11-08, branch `feat/mac-spike`, Phase 5 step 0, Rami's yes):** the
iPhone app runs on the Mac with Exact's AppKit host. Signed in as `@test1`, it listed 74
chats, opened a chat, sent 5 messages and signed out. The inbox and the chat show side by
side with no layout work (Exact's list-detail split). Blocker: every send ends with a
SIGTRAP in AppKit's glass layout (Exact finding 157). Mac push: local notifications only,
while the app runs (Rami, 2026-11-08). Full Mac work waits for Phase 2 and Phase 4.

**Agent CLI, read and guarded write commands implemented (2026-11-08, `feat/cli-c0`):**
Swift `mx` shares MatrixCore and the macOS SDK. Added JSONL read/search, foreground watch,
stdin recovery, confirmed text/reaction sends, explicit read receipts and Send Later.
All writes require an external exact account/room policy; dry-run and durable local audit
are built in. Reactions add only. One process owns the SDK store; stop watch before another
command. No daemon or MCP is needed for the scripted acceptance. Cold first-list order still
changes during SDK hydration; attempted readiness barriers did not prove completion and were
removed. Recovery lacked credentials in the first run; the expanded test fixture now verifies
it without resetting an existing backup. Real-account checks remain unverified. Results are in
`tasks/todo.md` and `tasks/evidence/cli-acceptance-20261108.json`. No real account was accessed.
Final review corrections passed 50 live checks and three unit tests. Audit records block
writes after an incomplete tail; postaccept audit errors cannot report a refused send.
Name resolution uses visible rows; search reports its bounded index scan. Rich attachment
and reply metadata remain a documented output limitation for follow-up.
Integrated current main `f6169a8`: additive plan/task conflicts retained both sides;
combined release build, three unit tests and 51 live acceptance checks passed.
The requested coverage expansion now passes 58 XCTest entries (57 substantive plus one
subprocess helper) and 18 named live scenarios, zero blocked. Valid recovery, encrypted
confirmed sends, merged reads/search, independent receipt observation and unscoped watch
are now verified on the test accounts. Fractional-second scheduling and postaccept output
failure reporting have regression fixes. `docs/cli-test-coverage.md` maps each command to
proof and retains the cold-order/watch-delivery/real-account limits.
Final reviewed suite: 58 XCTest entries, five Bun policy-backup tests, 19 live scenarios
(zero blocked) and the legacy smoke suite all pass through `scripts/test-cli.sh`. A real
closed-pipe regression exposed SIGPIPE termination after acceptance; explicit signal handling
now produces the output-failure warning. Test policy has a private on-disk recovery snapshot.

**TestFlight build 4 uploaded (2026-11-08):** archive built with Exact tip
`ba8256a4a8` (mx-testflight + archive-refusal scope), notification extension packaged,
and App Store Connect upload succeeded (`Mux.ipa`). Extension Info.plist now carries
`DTPlatformName`, `DTPlatformVersion` and `UIRequiredDeviceCapabilities` (`arm64`) so
distribution export accepts it. ASC is processing the build for TestFlight.

**Main merge (2026-11-08):** PR #16 (`fix/release-readiness`) merged to `main`
(`2f5a35a`). Product fixes from #12 and #13 landed with it; #14 closed as
superseded. Exact archive-refusal scope is open as ccheever/exact2#1602 (clean;
needs Exact maintainer merge — no push on that repo). Next: TestFlight archive
build 4 with that Exact fix applied locally if upstream is not merged yet.

**R03 read-only phone recheck (2026-11-07):** with Rami's OK, scrolled the signed-in orbit
Mux inbox on the paired iPhone only (no chats opened, nothing sent or marked read). Home
put the app in `runningBackgroundSuspended`; after reopen, two more scrolls each changed
the visible rows. Freeze did not reproduce under automation. R03 stays open until a real
finger freeze is gone or a proved fix lands. Evidence `/tmp/mx-ready-r03/`.

**Release readiness continuation (2026-11-07):** branch `fix/release-readiness` holds
TestFlight push packaging (`90736ae`) and the production push gateway with a separate
scoped key (`7fcb305`). Controlled APNs probes for both environments returned the expected
rejection for invalid tokens. RoomKinds now retries failed bridged-kind lookups (unit tests
6/6 pass; uncommitted). Full MatrixCore run: 129 tests, 2 skipped, 1 failure
(`testANewLineFurtherBackThanTheChatLoads`, unread stayed 24). Self-host guide is in
`docs/self-hosting.md`. App PRs #12–#14 remain open and mergeable. Branch not pushed yet.

**Exact validation continuation (2026-11-07):** recovered the newer original-thread
checkpoint: Rami saved export compliance and build 2 showed Ready to Submit, assigned
to Teammates, which contained only its invited owner. The prior browser blocker below
is historical. App PRs #12, #13 and #14 and Exact #1560 are linked to this thread.
Exact text fade retiming sampled the clock twice, shifting the calculated endpoint
when execution was delayed between samples. Local commit `a7ae7d07b0` uses one sample
for progress and the layer clock origin. All 35 TextPlace iOS cases passed, including
the hosted pixel comparison; the existing endpoint assertion is unchanged. The endpoint
test also passed 100 consecutive repetitions, and caps passed. Feedback receipt:
`ac9481f6-814f-49b1-bbc1-33193c87b718` (one diary). This does
not resolve the separately observed fade-completion callback timeout. Earlier tracing
edits remain uncommitted and were present during this run. Navigation, menu and surface
candidates remain local. Broad prerequisite validation was stopped for disk pressure;
Cargo cleaned the disposable dev artifacts, recovering 24 GB free. No upload or shared
Exact integration was performed.

**Teammate-testing resumption (2026-11-07):** app fixes are committed in PR #14
(`fix/members-composer-groups`, stacked on #13). Recorded drives show matching group
counts, the composer mounted during first-open loading, corrected two-person bridged
groups, and the restored staged unread badge. Focused verification passed: 12 iOS,
13 app and 15 core tests. The full core run finished with 129 tests, two skipped and
two failures (unread count stayed 22; recovery first sync timed out). Both failed
cases passed together in isolation in 191.625 s; the full suite is not claimed green.
No product code or timeout was changed during resumption. The owned MX demo Simulator
is shut down. Remaining Exact work is committed locally in `exact2-rm-{expect,largetitle,menu,menusurface}`;
its broad native validation still contains failures, so those fixes were not published
or integrated. The drive CLI's 49 tests pass under pinned Bun 1.4.2; caps passes.
Browser snapshots timed out, including on a fresh tab, and the fallback browser host
is unavailable. TestFlight build 2's current compliance/installability is unverified;
Rami previously chose to answer France himself. PR #14 is not in build 2. Export
metadata remains unchanged pending that answer. The remaining diary was sent with
Rami's prior authorization: receipt `be9ec5d7-b554-4bc1-8762-38bedae7bf5a`.

**Push setup applied (2026-11-07):** after Rami's explicit approval, created a sandbox-only
APNs key restricted to `com.ramimaalouf.multiplexer`, stored and verified it in Keychain,
and deployed it through the playbook (0600, matrix:matrix; hash matches Keychain).
The App Group, both App IDs and two development profiles are configured; decoded profiles
cover the connected phone, shared group and this Mac's signing identity; the app grants
`aps-environment: development`. Cloudflare's DNS-only Sygnal CNAME is published.
Sygnal runs with only the sandbox app; HTTPS health is 200 with a valid certificate,
and an intentional invalid-token probe reached APNs and returned `BadDeviceToken`.
Production remains disabled. DNS now resolves through the Mac's system resolver too;
normal HTTPS health is 200 without address overrides or disabled verification.
The fresh app and extension are signed and installed on the connected iPhone; strict
signature verification and exact App Group/Keychain entitlements pass for both. Fixed
missing/dotted entitlement insertion and selected the existing signer's fingerprint.
Earlier signing errors did not reproduce after rebuilding the artifacts removed during
a pause; their precise cause remains unknown.
Rami opened the phone app, allowed notifications and locked it; APNs returned 200
and he confirmed the "New message" banner. A generic push through Sygnal also
returned no rejected pushkeys. On the Simulator, terminated-app plain and encrypted
notifications displayed sender/text, with 120 to 227 ms extension processing and
17 to 19 MB peak footprint. The focused core test passed in 76.578 s after aligning
its fresh-store initial-sync bootstrap with the existing 120 s test-device budget.
M3 is met (2026-11-07): with the phone locked, a natural WhatsApp message showed
its sender and text; Rami confirmed, and agents sent nothing through his chats.
P3.6 (mute/badge decisions) and P3.7 (tap routing / foreground suppression) remain
open. The test account signed out, its pusher count returned to zero, and the owned
simulator is off. No agent drive of the real account was performed.
Other feature lanes remain outside this authorization.

**Website and README (2026-11-06, `feat/mux-website`):** a root `README.md` (what Mux is, why,
how it works, how it was built; no other product named) and the production site in `website/`:
static HTML and CSS with a Three.js scene of the glass plane (three streams converging into its
nose), bundled with Bun; the scene loads after first paint and holds still for reduced motion.
Rami asked for Three.js and very little text, so it replaced the first version, an Exact site
(Exact findings 137 to 142 came from that one). Live at `mux.orbitlabs.studio` (Vercel project
`mux`, `website/deploy.sh`). A setup guide for others is the next document.

**Mux identity (2026-11-06):** Rami selected the three-fold glass paper plane and
named the app Mux. Visible app copy, manifest names, new Matrix device/push display
names, and voice-file vendor metadata now use Mux. The approved PNG is packaged
through the manifest's icon array; `docs/brand.md` records the artwork and palette.
Rami authorized sending only this session's Exact diary; receipt
`a83c1989-e345-4828-8cb5-60c983aeb0df` confirms one diary, zero commands and no
attachments. The 41 older unsent diaries and the command-log cursor were preserved.
Installation, Keychain, App Group, push and storage identifiers remain unchanged.
Native verification passed: 12 tests, light/dark checks and 14 largest-text
screens, clean in 124.4 s. The installed Home Screen icon and Mux label were
visually inspected, as were both sign-in appearances. Receipt:
`tasks/evidence/mux-branding-20261106.json`. Physical iPhone installation was not
part of this run. This authorization covers branding
only and does not reopen the halted feature queue below.

**R03 / capsule tabs (2026-11-07, `fix/r03-scroll-and-tabs`):** phone log still points at
`_UIFlexInteractionPanGestureRecognizer` (finding 151). An Exact `isEnabled` release workaround
did not fix the freeze on device and was reverted (`4251663c25`). R03 remains open. Capsule
Inbox↔Archive no longer re-keys `roomList` (`scopedInbox` + `inChatList`): kept. Exact tip
`4251663c25`.

**Daily chat chrome (2026-11-06, `fix/daily-chat-experience`):** mid-scroll keyboard rise
fixed in Exact (`KeyboardToolbarIOS` shifts offset when not at the end;
`exact2-multiplexer-integration` `ae8946aca0`). App: recording capsule has no stroke, Stop is
glass with a light red wash, draft cancel stays an X. Chat and inbox tops: the bottom bar's
recipe mirrored (dark material in dark mode, `chat.edge-bottom` tint), 85% through the status
bar, then an eased fade with no corner; always drawn; UIKit's own scroll edge effect off on the
inbox list and the transcript (it ended in a line at the status bar's foot). Rami: "barely
noticeable" on the iPhone (`.exact/edge-fix/line-d*`).

**Media drafts (2026-11-06):** picking a KLIPY GIF no longer sends it: it joins the composer
tray like photos (caption, remove, stack more); Send posts. Photos picker also accepts
videos into that tray. Proven on Simulator (`.exact/media-draft/`).

**New user-recorded iPhone feedback documented (2026-11-05):** reviewed the 3:58
Beeper/Multiplexer comparison, extracted 41 local-only source frames, and catalogued 12
requirements/observations with timestamps and acceptance criteria. The highest-priority
items are whole-list horizontal drift, missing row swipe actions, scrolling frozen after
foregrounding, and visible chat loading. Material requirements cover both inbox edges,
chat header/status area, composer field/actions and keyboard context. Keyboard parity is
reference-only until Multiplexer is captured with its keyboard open; link previews and
density are secondary observations. See `tasks/reviews/20261105-iphone-video-feedback.md`
and `tasks/evidence/iphone-feedback-video-20261105.json`. Private illustrated comparisons
live at `research/iphone-feedback-20261105/report/index.html`. This authorization was
analysis/documentation only: no agents or implementation resumed. Previous narrow test
passes do not close the newly recorded physical-phone defects.

**Separate user-requested iPhone delivery (2026-11-05):** the current integrated app
at `7ae795e`, framework `d0d66b1`, was built and installed on the paired iPhone 16 Pro.
Development executable `998edc18` is signed and its provisioning profile covers the phone;
the installation inventory matches its returned installation URL. The app was not launched
and no account was accessed. A preceding release attempt failed only at native-module roster
qualification for the target-only browser Swift package; preserve that failure separately.
Receipt: `tasks/evidence/iphone-build-20261105.json`. This request reopened only phone delivery,
not the halted feature lanes. Build and install resources were released afterward.

**Work halted early (2026-11-05, 07:30 UTC):** all related lanes and delegated tasks
are idle; no queued/running child appeared in the project inventory. All five owned MX
simulators are Shutdown and auth/core locks are absent. Both deadline alarms are disabled
after verified early stop. No implementation, review, build or test resumes without fresh
user authorization. Remaining work below is a handoff, not an active queue.

**User hard deadline (2026-11-05):** stop feature work and wind down all lanes at
07:44:48 UTC (02:44:48 Toronto); all related agents must halt by 07:49:48 UTC
(02:49:48 Toronto), 90 minutes after the user's request. Persistent coordinator alarms
are scheduled for 07:44:48.167Z and 07:49:48.089Z. Cancel delegated children, finish
owned-resource cleanup before the deadline, preserve incomplete evidence and do not
resume from late notifications without fresh user authorization. Disable both alarms
after the one-time stop. This deadline overrides the work queue below.

| | |
|---|---|
| Current phase | Phase 0 and initial iOS work complete; iOS preview, native Mac development and agent CLI implemented. See docs/install.md for public availability and limitations. |
| Beeper parity | Tasks B1 to B22 in `tasks/todo.md` ("Beeper parity"), from Rami's walkthrough (`research/beeper-walkthrough/report/index.html`, local only). Every question of the report is answered (decision log, 2026-11-02). Order: B1, then photos and files (B10, B11 with T2.12), then the rest of the inbox (B3 to B8), then push (Phase 3), then the chat details. Rules: D9 (Beeper's features, Messages' feel; dark mode first), D10 (GIFs from KLIPY), D11 (Send Later on our server). |
| Next task | Public native-build reproducibility still needs the validated Exact integration patches published or upstreamed. Mac signing/notarization and clean-install checks, TestFlight delivery proof, and open phone defects remain separately scoped work. |
| Blocked on Rami | Public preview access, Mac release credentials and remaining mute/badge decisions need maintainer input. Oracle billing is still unconfirmed. No server or credential changes are part of this docs audit. |
| Project | `/Users/rami/Documents/code/multiplexer` (own git repo, own T3 project) |
| Exact | expo/exact local/mux-integration at 8536d208c40f97be3f132ea266d5029e2e3c10ba atop 94b8671f70fe2e25b307a40e7fce66dc27c9f802. The validated integration commit was not available from public upstream at the audit; see CONTRIBUTING.md. |
| License | GPL-3.0-only for original project code; third-party licenses retained. |
| Last updated | 2026-11-12 |

Update this table at the end of every work session.

### Conversation assignments (2026-11-04)

Rami's next daily-use report is assigned to four existing conversations, all on GPT-6 Astra
or GPT-6.1 Sol, starting from integrated main `a09a33d`. Push owns unintended horizontal
inbox movement; Later owns cached chat opening; Exact/UI owns intermittent interactive
swipe-back layout corruption; Labels owns outgoing preview receipt icons. Reproduce the
gesture and loading defects before fixing them. Receipt indicators must distinguish actual
seen evidence from unavailable status. The coordinator integrates tested lane commits on
`fix/daily-chat-experience`; no lane independently merges main or publishes feedback.
Authenticated drives share `/tmp/mx-auth-drive.lock`; core tests retain their existing lock.
Each lane uses its own simulator and shuts it down when idle. All feedback stays local.

Additional appearance requirements from Rami: Settings offers arbitrary custom accent colors
with convenient presets and a reset to default blue; the choice persists and updates the app.
The former Bookmarks conversation now owns this feature on GPT-6.1 Sol. Exact/UI owns chat
header and composer materials; Push owns compact inbox header and inbox bar materials, each
after its gesture fix. Replace overly opaque black surfaces with actual backdrop blur/glass
that shows scrolling content behind controls, with readable light/dark and accessibility
fallbacks. Coordinate shared tint and material choices before integration.

Measured findings: sideways row drags activate navigation on release rather than overflowing
the inbox width (shared Exact finding 124, owned by Exact/UI). Cached rows were usable in
3 ms but first native reply waited 1,178 ms; repeat opens also clear the UI resource briefly.
The receipt SDK product `a2513d51` passed its locked host check and all 13 focused tests,
including the final redaction and cancellation controls. Separate tooling `b50927bd` fixed
the missing packaging destination parent; the official arm64 simulator build then passed.
Generated Swift bindings and a separate public-import smoke module compile and link. The
first isolated XCTest host build failed because its library search path omitted the SDK dylib
directory. The isolated path correction then built and passed one auth-free XCTest exercising
generated initialization and real Rust ClientBuilder construction/destruction; loaded and signed
embedded SDK hashes match. Actual Room methods, receipt callbacks, eligibility, merged-preview
and app integration proof remain pending. No production SDK pin changed.

The first Stage B runtime stopped at its HTTP login response guard before SDK restore:
the harness used the account domain instead of the discovered homeserver. The response
status/body was not retained, so its exact failure is unknown. Coordinator queried Synapse
read-only for the single requested test-device ID and found zero device and access-token
rows, resolving the cleanup uncertainty without another login or deletion. Discovery and
safe response diagnostics must be corrected before another Stage B run; no callback proof exists.

Stage B follow-up: discovery correction passed 12 injected Python tests and six auth-free
Swift endpoint tests. The corrected real boundary test then passed (12.440 s): exact preview
identity/readers, receipt-only Rust-to-Swift notification with unchanged preview, cancellation,
listener release and a fresh live control. The distinct-event comparator exercised -1/+1.
Both created test devices logged out and their tokens returned 401; independent device absence
was not queried. This supersedes the missing callback proof, not the preserved first failure.
MatrixCore eligibility, merged-preview identity and UI integration remain pending; source-only
adapter work is assigned to the receipt lane, with Cache coordinating shared-file ownership.
Adapter checkpoint `cbc2a5ee` remains nonshipping: 25 authored tests have not run, and full
member materialization, non-atomic eligibility reads and unbounded resident order scanning
remain open. Separate SDK source work is authorized for bounded cached membership evidence,
indexed receipt candidates and coherent evidence revisions; the validated SDK stays frozen.
The isolated state-store units now pass 15 exact offline host tests (five Memory, ten SQLite)
at `70280f77`, after preserving test-name and pinned enum-conversion compile failures.
Both receipt indexes remain. These tests establish their selected budget, revision, alias,
rollback and query assertions, not general planner/write-cost bounds. Comparator review
withheld approval over lease loss and unbounded retained-guard writer impact; high-level
composition remains paused pending a sound redesign.
Writer audit found that raw/legacy writers bypass proposed event revisions, while detached
persistence and resident publication lack an exact persisted baseline. New SQLite distinct-event,
stored and custom ordering therefore remain unsupported; no broad epoch/migration repair is
authorized. The next source design is bounded exact-identity receipt evidence using coherent
state/session checks. Only an eligible public receipt matching the preview's physical room and
exact event can establish Seen. Other cases remain unknown. This is limited positive coverage,
not full feature acceptance; the existing validated API and SDK artifacts stay unchanged.

Appearance app commits `dbff982` and `01b070d7` are integrated on the coordinator branch.
The follow-up fixes incoming-link contrast without changing chosen outgoing fills. Independent
review resolved its finding with no new actionable defects; the lane's exact final head passed
12 native tests and 14 body-53 screens in 124.7 s. The navigation-root header tint defect is
still open, so this is app source integration rather than full appearance acceptance.

Exact navigation lane: actual checkout `multiplexer-older`, branch
`fix/interactive-back-layout`, app base `a09a33d`. T3 still binds the thread to
`work-exact-gaps` at detached `9da752c`; that checkout remains untouched. A first
native cancelled/reversed Back and completed Back passed visually; intermittent
corruption remains unproven and needs keyboard/repeated-transition coverage.
Push's controlled native horizontal row drags confirmed a distinct release-time
link activation bug, tracked locally as finding 124. Its host regression builds in
isolated `exact2-navigation` on `local/interactive-navigation` at `ed43ad09a0`;
baseline runtime failed as expected (three drag activations). The isolated row-only
candidate passed 77 focused host tests with six scene-dependent skips. Partial
native replay passed left/right cancellation, vertical scrolling, ordinary tap,
reply/cancel and one keyboard-visible edge Back. The remaining named-store drive proved reversal cancellation (zero pushes), a
2 pt movement tap (one push), and native menu-button drag-out/back. The isolated
framework fix is committed as `7529006ab992ff021f790291fedd05b189250e81`; its diff
hash matches the tested candidate. Initial invalid attempts and capture provenance
remain recorded. Native Sign Out cleared the session; no exact server device ID
was captured, so server absence is not claimed. Normal
framework sources are unchanged. Normal exact2 and the `befb32d3cd` separator
experiment remain preserved. Chat material work follows navigation as a separate
change; the inbox lane owns home-only header/list composition. The lane holds no
auth lock and its simulator is off.

Labels progress: integrated `8904255` into `work/labels` (`673efb5`), preserving communities,
network-aware selection labels and SessionStore migration. The earlier integrated iOS verification
passed 8 tests and light, dark and largest-text checks. Four review findings are fixed in source:
pin metadata, bulk placement actions, stale picker membership and concurrent account-data writes.
The scoped follow-up review found no new actionable defects. Combined runtime tests passed 38/39,
including all ten Labels tests. The archive test failure was reproduced on isolated main `8904255`
and the Labels snapshot: inbox membership did not establish arrival of the exact prior own event,
so that event could arrive after re-archiving and remove the mark before the muted message.
The reply-preview timeout separately assumed a queued send was acknowledged. The test now checks
remote event identity and send acknowledgement, preserving archive behavior and wait limits.
Twelve corrected repetitions passed in 147.522 s; the exact worktree focused test passed in
99.199 s. The test-only correction is committed as `af5c49e`, with a clean scoped review.
Authenticated UI checks covered rename, duplicate validation, assignment/removal, filtering and
deletion preserving chats, including dark mode and largest text. The test user signed out.
Final iOS verification passed in 93.6 s after shortening the picker action to New Label:
9 tests, light/dark checks and 11 largest-text screens (`/tmp/mx-labels-final-verify2.log`).
Coordinator integration of complete head 2b55caf passed all 39 combined core tests with no failures or skips (1062.9 s). The integrated app/core sources match that head; the contract gate is clean and its 9-test iOS verification and screenshots remain applicable. See /tmp/mx-main-labels-2b55caf-core.xcresult and .log. This supersedes the earlier 38/39 run without erasing its diagnostic evidence.

Labels storage uses independent account-data fields and permanent deletion tombstones. A fresh
device discovers existing fields once; the SDK-local change marker invalidates cached reads after
changes. There is no recurring HTTP discovery timer, second sync cursor or local durable state.
Legacy documents remain readable and are not rewritten. Same-field writes follow server order;
simultaneous duplicate-name creates both survive. Bulk assignment can partially succeed on a
transport failure and is retryable. Older builds do not understand the new field overrides. If field writes succeed but their change marker fails, another device may keep cached data until another marker or a new session; the initiating write reports failure and can be retried.

Rami lifted the pause and requested GPT-6 Astra and GPT-6.1 Sol for the continuing conversations.
Labels (`work/labels`) and Later (`work/later-camera`) use GPT-6.1 Sol; the Exact/UI lane uses
GPT-6 Astra. The push lane uses GPT-6.1 Sol, preserves its duplicate Labels work in
`work/labels-finish`, and returns to push readiness without owning Labels. Completed lanes stay
closed. Any new delegated work in these lanes uses only these two models. Integrations into
`main` are coordinated here, one at a time, after each lane reports its tested commit.

## Goal

Own my messaging. One app on my iPhone (later my Mac) shows all my chats:
WhatsApp, Signal, Telegram, Instagram and others. Messages go through a server
that I control. No company can lock features behind a plan or close the code.

- **User now:** Rami only.
- **User later:** other people who run their own server (Phase 6).

### Non-goals (for now)

- Voice and video calls.
- iMessage (it needs a Mac connected to the server).
- Android, Windows, Linux clients.
- An installer for other people.
- Bridges that run on the phone (Beeper's "On-Device Connections").

## How to use this plan

1. Read **Status**, then the current phase in `tasks/todo.md`.
2. Work only on the current phase. Later phases are rough on purpose. We detail
   a phase at the checkpoint before it, with what we learned.
3. Before you choose work, check it against the **Decision rules**.
4. At each checkpoint: answer its questions, update **Status**, add to the
   **Decision log**, and get Rami's review. If a checkpoint fails, stop and
   change the plan before more work.
5. When a fact below is wrong or old, fix it here and say so in the log.

## Milestones

Each milestone is a thing Rami can see work. Each one is small and can fail.

| | Milestone | Proof |
|---|---|---|
| M0 | **Server proof** | A WhatsApp message sent to me shows in Element X on my iPhone, through my Oracle server. My reply from Element X arrives in WhatsApp. No code of ours. |
| M1 | **First own screen** | Our iOS app (Exact) in the Simulator lists my rooms and shows the last messages of the WhatsApp chat. Read only. |
| M2 | **Daily reading and sending** | On my physical iPhone: live updates, send text, unread counts. I use it for one week. |
| M3 | **Push notifications** | A WhatsApp message wakes my locked iPhone with the sender and the text. |
| M4 | **More networks** | Signal, Telegram and Instagram work. I connect a network from inside the app. |
| M5 | **Mac app** | The same app runs on my Mac. |
| M6 | **Others can install it** | A person can go from a new VPS to a working server with one guided setup. |

## Architecture

```
 Chat networks             Oracle server (aarch64)                    iPhone
 ─────────────             ───────────────────────                    ──────
 WhatsApp     ◄──────►     mautrix bridges (one per network)
 Signal, ...                     │
                                 ▼
                           Synapse + PostgreSQL   ◄── Matrix ──►      App (Exact UI)
                                 │                                      │ native module
                                 ▼                                      ▼
                           Sygnal (push gateway) ──► APNs ──►         MatrixCore (Swift)
                                                                        │ wraps
                           Traefik (TLS: 80, 443, 8448)                 matrix-rust-sdk
                                                                      Notification
                                                                      Service Extension
                                                                      (Phase 3, uses MatrixCore)
```

### Parts and their limits

| Part | Folder | Knows | Does not know |
|---|---|---|---|
| Server config | `server/` | The matrix-docker-ansible-deploy inventory: Synapse, PostgreSQL, Traefik, bridges, Sygnal. | Anything about our client. |
| MatrixCore | `matrix-core/` | Matrix, through matrix-rust-sdk: sign in, sync, rooms, messages, send, encryption. | UI, Exact, Expo. |
| App | `apps/multiplexer/` | Screens (Contract), data (`app.ts`), one Swift native module that calls MatrixCore. | Matrix protocol details. It sees only MatrixCore's API. |
| Notification extension | `apps/multiplexer/extensions/notifications/` | Uses MatrixCore to fetch and decrypt one event. | UI. |

### Invariants

These must always be true. A change that breaks one needs a decision log entry.

1. Chat synchronization uses our homeserver through Matrix, without direct messaging-network API calls from the app. GIF search calls KLIPY directly with search terms and the client IP (D10). iPhone push registration selects the fixed maintainer Sygnal gateway; the event-id-only push path also uses APNs. See docs/install.md for the infrastructure boundary.
2. Only MatrixCore calls matrix-rust-sdk. The app and the extension call MatrixCore. This keeps the UI framework choice reversible (Expo is the fallback).
3. MatrixCore's public API uses plain types (strings, numbers, records). No SDK type leaks out.
4. No secret goes into git: passwords, access tokens, the APNs key, `vars.yml`.
5. We can rebuild the server from `server/` plus the secrets on a new VPS.
6. Every server change goes through the playbook. Manual commands on the server only read.
7. The agent works on the Mac. It reaches the server only over SSH (`Host oracle`).

## Decision rules

Use these to check that we work on the right thing.

1. **Prove before build.** Start each milestone with the smallest test that can fail.
2. **Biggest unknown first.** If two tasks are ready, do the one that can kill the plan.
3. **Use what exists.** The playbook, Element X and matrix-rust-sdk come before our own code.
4. **Thin slices.** Each task leaves something that works and that we can see.
5. **When Exact lacks something:** look in Exact's docs and LLPs first. Then use a native module in the app. Propose a change to Exact only if the app cannot do it.
6. **Three tries, then stop.** After three failed fix rounds on one problem, stop and write down the blocker.
7. **Rami decides** domain, names, deletions on the server, and anything that costs money.

## Decisions

| # | Decision | Reason |
|---|---|---|
| D1 | Bridges run on the server, not on the phone. | The server is always online. The client speaks only Matrix. On-device bridges need a Go runtime on iOS and special push work. |
| D2 | Homeserver: Synapse, installed by matrix-docker-ansible-deploy. | The playbook's default. Native sliding sync since Synapse 1.114, which matrix-rust-sdk and Element X use. |
| D3 | Client core: matrix-rust-sdk through `element-hq/matrix-rust-components-swift`, inside our own MatrixCore package. | The SDK that Element X uses. Apache-2.0. Has sync, encryption and a notification client. |
| D4 | iOS UI: Exact. Fallback: Expo, reusing MatrixCore. Confirmed at M1 (2026-10-27). | Native Mac app later from the same code. Chat UI work exists in Exact (`chat-thread` recipe, `apps/messages`, Excord). At M1, every screen used Exact's own parts and needed no change to Exact. |
| D5 | Element X is the client until our app is usable. | It works with our server from the first day. |
| D6 | First network: WhatsApp. | QR login (`login qr`). Simple to test. Confirm with Q3. |
| D7 | Work from the Mac. Manage the server over SSH and Ansible. | The iOS build needs Xcode. The playbook runs from the local computer. Safer than an agent with sudo on the server. |
| D8 | Build the client against a practice account on matrix.org until our server is ready. Its password stays in the Mac's Keychain, never in chat or git. | Unblocks Phase 1 while Phase 0 waits for the domain. matrix.org cannot host our bridges: a bridge must be registered on the homeserver by its admin. |
| D9 | Beeper's features, Messages' feel. Take every feature from Beeper (the whole inbox, its chat top bar, "Reply on WhatsApp", the full message menu, chat info, voice notes, photos, GIFs, Send Later). Keep what Messages already gives through Exact's recipe (bubble tails, sender runs, the long-press overlay, the "Replying to" bar, reaction pills). Follow the iPhone's light or dark setting; design and check dark first. | Rami, 2026-11-02: "Take the best from Beeper and Messages. I care more about the features of Beeper. But the user experience of Messages is pretty good, and if it's already there from the recipe, let's keep that." "I'll predominantly be using dark mode." |
| D10 | GIFs come from KLIPY. The phone calls KLIPY directly, the one exception to invariant 1. Rami makes the account; the key stays out of git. | Rami, 2026-11-02. Beeper uses KLIPY; Google shut down Tenor's API on 2026-06-30; KLIPY's test key is free (100 calls an hour), its production key is asked for with a form and has no published price, its ads can be turned off; KLIPY requires calls from the user's app, not through a server. GIPHY's production key has a fee. |
| D11 | Send Later: hold the Send button, as in Slack, and pick a time. The message waits on our server (Synapse's delayed events, MSC4140), so it goes with the phone off. Turning them on is a server change: Rami's OK first. | Rami, 2026-11-02. iOS does not promise to wake an app at an exact time; the SDK's bindings cannot send a delayed event, so MatrixCore calls the Matrix API itself (to check). |
| D12 | Agents reach the account through `mx`, a Swift command line on the Mac that links MatrixCore. Not a desktop app first, not Rust or TypeScript, not on the server. | Rami, 2026-11-08 ("go ahead"). Exact has no production door for agents (`exact agent` is development only; its MCP plan, LLP 1111, is parked). One copy of the chat logic: the app's own state (archive, merges, labels, ...) is account data that only MatrixCore reads and writes. The macOS SDK build also serves M5. On the server it would need the access token there (invariant 7). Fallback after 3 failed tries: Rust with matrix-sdk. |

## Facts we rely on

The infrastructure observations below began on 2026-10-27. Current source paths
were reviewed on 2026-11-10; old disk sizes, utilization and service observations
are historical, not a live host audit. Recheck before operating the server.

**Server (`ssh oracle`):** Ubuntu 24.04.5, aarch64, 4 CPUs, 23 GiB memory, 96 GB disk with 30 GB used (62 GB on 2026-11-03), Docker was initially disabled; since T0.5 the playbook runs it, enabled at boot. Ports 80, 443 and 8448 now serve the configured deployment; the inventory's free-port result was pre-install. Details: `server/notes/inventory.md` (T0.1). No host firewall is active (`iptables-persistent` was removed on 2025-08-11, so `/etc/iptables/rules.v4` is not loaded); Oracle's security list is the only firewall. No public IPv6. Time sync: `systemd-timesyncd`.

**Mac:** arm64, Xcode, Docker, uv, Homebrew, gh. Ansible 14.5.0 (ansible-core 2.21.5) through `uv tool`, installed by `server/setup.sh`. `just` is not needed.

**Oracle Always Free** ([docs](https://docs.oracle.com/en-us/iaas/Content/FreeTier/freetier_topic-Always_Free_Resources.htm)):
- The page lists 2 OCPUs and 12 GB of A1 as free. Our instance is larger, so check billing (Q5).
- Oracle can reclaim an instance if, over 7 days, CPU (95th percentile), network and memory use all stay below 20%.

**Playbook** ([matrix-docker-ansible-deploy](https://github.com/spantaleev/matrix-docker-ansible-deploy)):
- It runs from the local computer. It supports Ubuntu 18.04 or newer.
- It "somewhat supports" ARM. Only amd64 is fully supported. A component without an arm64 image is built on the server, if that component supports self-building.
- Ports: 80/tcp, 443/tcp and udp, 8448/tcp and udp.
- DNS: an A record for `matrix.<domain>`. The base domain delegates to it with `/.well-known/matrix/server`.
- It has no release tags. We pin a commit in `server/setup.sh` (`e3929968b8`, master on 2026-10-27).
- Install: `./server/playbook.sh --tags=install-all,ensure-matrix-users-created,start`.
- Check: `./server/playbook.sh --tags=self-check`.
- Add a user: `./server/register-user.sh <user> <keychain service> [admin]` (the playbook's `--tags=register-user`, with the password from the Keychain).
- The self-check requires the base domain's well-known files to equal the ones it generates. Its check of `/.well-known/matrix/client` does not follow redirects by default (`config.yml` turns that on).
- Its Docker role replaces `/etc/apt/sources.list.d/docker.list` with `docker.sources` (same repository) and turns Docker on at boot.
- Let's Encrypt needs no e-mail address (`traefik_config_certificatesResolvers_acme_email` stays empty).
- It puts Ketesa's settings into `/.well-known/matrix/client` even when Ketesa is off; `config.yml` turns that off, so the file is `m.homeserver` only.
- On aarch64, all 7 images of a Synapse-only install are pulled for arm64; nothing is built (`server/notes/install.md`).
- WhatsApp: `matrix_bridge_mautrix_whatsapp_enabled: true`. Double puppeting needs the Appservice Double Puppet service.

**Matrix homeserver domain:** you cannot change it after install.

**WhatsApp bridge** ([docs](https://docs.mau.fi/bridges/go/whatsapp/authentication.html)): send `login qr` to `@whatsappbot:<base domain>`. If the phone is offline for more than 2 weeks, linked devices disconnect.

**matrix-rust-components-swift** ([repo](https://github.com/element-hq/matrix-rust-components-swift)):
- Swift 5.9, iOS 16 minimum, Apache-2.0, iOS and the iOS Simulator only.
- Product `MatrixRustSDK` (Swift bindings over the binary SDK). The binary target `MatrixSDKFFI` is an XCFramework downloaded from GitHub. Version 26.10.27.
- New releases are frequent, so pin the version.

**Exact** (`/Users/rami/Documents/code/exact/expo-exact`, `local/mux-integration`):
- New app: `bun scripts/exact.mjs new <path> --name <Name> --bundle-id <id>`. Set the name and the id before the first build.
- Only `docs/start-here.md` is required reading.
- A native module is `modules/apple/*.swift` or `*.xcframework`.
  - An `ExactModule` subclass answers `call` (on main, within 100 ms) and `later` (from any thread).
  - `context.changed("key")` asks every answer that called `native.watch("key")` again.
- Rust data sources hand all I/O to the host, so matrix-rust-sdk cannot run in one.
- Local notifications are built. Remote push is designed (`subscribePush()`, LLP 1133.004 §9) but not built.
  The app adds the token callbacks to Exact's app delegate at run time, and a script adds the
  notification extension and the push entitlements after Exact's build (2026-11-03).
- The iOS Simulator (26.5): `simctl push` runs no notification service extension; the Simulator
  gets a real APNs sandbox token once the app has `aps-environment` (`matrix-core/NOTES.md`, "Push").
- There is no notification extension target. The WidgetKit `.appex` build is a pattern for one.
- A general web view is out for v1.
- `docs/recipes/chat-thread.md` is the transcript and composer pattern.
- An app made by `exact new` runs `bun exact.mjs feedback status` at the start and keeps a diary in `.exact/diary/` (`docs/diary.md`). Nothing is sent without Rami's yes.

## Risks

| Risk | Impact | Mitigation | Found by |
|---|---|---|---|
| Something on the server already uses Docker or ports 80/443. | High | Inventory first. Rami decides what stays. | T0.1 |
| A component has no arm64 image and cannot self-build. | High | Note each image. Change the component, or move to an amd64 VPS. | T0.5, T0.6 |
| Exact cannot link matrix-rust-sdk. | High | A spike before any UI. Stop after 3 rounds. Fallback: Expo with the same MatrixCore. | T1.2 |
| Oracle reclaims an idle instance. | Medium | The server rebuilds from `server/`. Back up PostgreSQL. Check usage at the M0 checkpoint. (2026-11-03: the 7-day use meets all three idle conditions; the backups are on the same disk, and the original off-server gap was closed on 2026-11-03. Since 2026-11-03 the Mac pulls the dumps, media and signing key every day: `server/README.md`, Backups.) | M0 checkpoint |
| Unexpected Oracle charges for 4 CPUs and 23 GiB. | Medium | Rami checks billing. | Q5 |
| A network blocks logins from cloud IP addresses (not verified). | Medium | Test each network before we depend on it. | Phase 4 |
| The notification extension runs out of memory or fails to decrypt. | High for M3 | Test early in Phase 3. | Phase 3 |
| matrix-rust-components-swift is iOS only. | Low (was High for M5) | Retired 2026-11-08: `scripts/build-matrix-sdk-macos.sh` builds the app macOS slice from the pinned commit with matching Swift bindings and headers. The CLI uses `scripts/setup-cli-sdk.sh`. | Phase 5 |
| SDK API changes often. | Medium | Pin the version. Only MatrixCore touches the SDK. | Always |
| The bridges see message text, so a server breach exposes chats. | High | SSH keys only, few services, updates. End-to-bridge encryption is optional. | Phase 2 |

## Open questions

| # | Question | Blocks |
|---|---|---|
| Q1 | Which domain? User IDs become `@<user>:<base domain>`. Does the base domain already host a website? (That decides how we serve `/.well-known/matrix/server`.) Answered 2026-10-27 (Rami): `ramimaalouf.com` (Vercel site; well-known files on the website's branch `matrix-well-known`), Synapse at `matrix.ramimaalouf.com`. | T0.5 |
| Q2 | ~~App name and bundle id~~ Answered 2026-10-27: Multiplexer, `com.ramimaalouf.multiplexer`. | T1.1 |
| Q3 | Is WhatsApp the right first network? | T0.6 |
| Q4 | ~~Which Apple Developer team signs device builds and owns the APNs key?~~ Answered 2026-10-27: `3V2UU7RRK9`. | Phase 2, Phase 3 |
| Q5 | Is the Oracle account Always Free or Pay As You Go? Is the 4 CPU / 23 GiB instance free on it? | Cost |
| Q6 | ~~Answered 2026-11-03 by the coordinator: Way A, default kept with the merge (Rami may override).~~ Merge Chats (todo.md, "Later"): a merged chat as one row that opens a switchable chat, with the networks as tabs in the chat bar (recommended: about two days, every chat feature keeps working), or Beeper's single combined timeline (several days, and every message action must follow its own network)? Should the default network follow the account to its other devices (Beeper's does not)? Recommended: the switchable chat first, the default kept with the merge. | Merge Chats |

## Decision log

| Date | Entry |
|---|---|
| 2026-11-10 | Public documentation audited against main source. Current entry points distinguish preview availability, Mac development, bridge plaintext, fixed push infrastructure and unpublished Exact integration. No new native/server validation claimed. |
| 2026-10-27 | Plan created. D1 to D7 recorded. Rami is the only user for now. |
| 2026-10-27 | Project moved out of the `exact` folder to `/Users/rami/Documents/code/switchboard` and registered as its own T3 project. The Exact framework is only a dependency, used by path. |
| 2026-10-27 | Pulled the latest Exact. Its `main` history was rewritten on the remote, so local `main` now matches `origin/main` (`65577096ed`). The old local `main` is kept in exact2 as `backup/main-before-2026-10-27-rewrite`. The facts above still hold. |
| 2026-10-27 | Named the app **Multiplexer** (Rami). Bundle id `com.ramimaalouf.multiplexer`, following `com.ramimaalouf.openmulticam` and `com.ramimaalouf.opensplit`. Folder and T3 project renamed. Alternatives considered: Estuary (no messaging conflict, warmer), Switchboard, Braid, Hearth, Patchbay, Weft (each already used by a chat or social product). |
| 2026-10-27 | T1.2 passed: an Exact native module calls matrix-rust-sdk on the iOS Simulator (approach A: the release's xcframework and Swift bindings in `modules/apple/`). Exact refuses symlinks in the app, so `scripts/setup-matrix-sdk.sh` copies them. Cost to watch: each module edit recompiles 2 MB of bindings (about 40 s). Details in `matrix-core/NOTES.md`. D4 (Exact) stands. |
| 2026-10-27 | D8: Rami chose to build the client against matrix.org for now. The domain (Q1) is still needed for Phase 0. |
| 2026-10-27 | T1.3 passed on matrix.org with `@rami-m-test:matrix.org` (password in the Keychain, service `multiplexer-test-account`). MatrixCore builds as a Swift package with the pinned SDK and inside the Exact app. The WhatsApp part of T1.3 waits for T0.6. |
| 2026-10-27 | T1.4 passed on the practice account: sign in, an alert that names why a sign-in failed, the session kept across launches, and Sign Out. The session is in the Keychain (`SessionKeychain` in MatrixCore, this device only, readable after the first unlock for the later notification extension). The SDK's store is a folder in the app's data; a Keychain session whose folder is gone (a reinstall) counts as signed out. The app's tests run on iOS only: the web has no Matrix SDK. |
| 2026-10-27 | T1.5 passed on the practice account: a plain room list (name, time, 2-line preview, newest first) and a read-only chat (the last 20 messages, opened at the newest, `chat-thread` bubbles). Fixed a race in MatrixCore: `settle()` could read the timeline before a pagination's diffs arrived. The authored tests cannot sign in, so drives check these screens. |
| 2026-10-27 | Checkpoint M1 (without its WhatsApp part, which waits for Phase 0): Rami chose to continue with Exact (D4). Exact now has a feedback flow for the app's diary (`bun exact.mjs feedback`); keep the diary for each task. Phase 2 written in detail. |
| 2026-10-27 | Pulled the latest Exact. Its history was rewritten again (a transcript purged on purpose), so local `main` now matches `origin/main` (`cee509ac82`). The old local `main` is kept as `backup/main-before-2026-10-27-rewrite-2`. |
| 2026-10-27 | Sent the app's Exact diaries with Rami's yes (receipt `4c8a0a07-60a8-466e-ae9a-bef9a0b29f82`; `bun exact.mjs feedback delete <receipt>` takes it back). |
| 2026-10-27 | T2.1 passed: a session whose store is gone, or whose Sign Out could not reach the server, waits in a second Keychain slot and is signed out on the server in the background. Tests and drives no longer leave devices on the practice account. |
| 2026-10-27 | T0.1 done (read only): ports 80, 443 and 8448 are free; Docker is disabled; old n8n and Postiz images (13 GB) and volumes (294 MB) remain; T3 Code and Syncthing run and do not conflict. Rami decides what stays. |
| 2026-10-27 | T2.2 passed: MatrixCore watches the room list and keeps one live timeline per opened chat; the module passes changes to `app.ts` as `context.changed` topics. A new message shows in 1 to 2 s, and a reader scrolled up keeps their place. |
| 2026-10-27 | T2.3 passed, except the offline case (needs a device, T2.7): the composer sends through the room's send queue; a message shows at once, dimmed, then sent; a failed one shows "Not Delivered" with Try Again and Delete. |
| 2026-10-27 | Rami: keep the old Docker data on the server; set up the server now. Phase 0 runs in a second conversation, in its own worktree on the branch `server/phase-0`, merged into `main` by the app conversation. The proposed account ID is recorded in local `.local/accounts.md`; Rami confirms it before the install. |
| 2026-10-27 | T2.5 passed: photo messages show at their ratio, download through the sdk into the app's cache, and open in a full-screen viewer. |
| 2026-10-27 | T2.8 added and passed: scrolling up a chat loads 20 older messages at a time, to the room's first message, and keeps the reader's place. A test sign-in now signs out in a teardown, so a failed test leaves no device on the account. |
| 2026-10-27 | Rami keeps the two leftover test devices on the practice account (`B7E9i45YI2`, `fzw1iUkJqS`). Do not remove them. |
| 2026-10-27 | T0.3 done: Ansible 14.5.0 on the Mac; the playbook pinned at `e3929968b8`; our inventory reaches the server as `oracle` and answers `pong`. The settings are in `config.yml` (in git); only the two secrets are in the gitignored `vars.yml`, written from the Keychain (service `multiplexer-server`), so the server can be rebuilt from `server/` plus the Keychain. |
| 2026-10-27 | Found in T0.3 (read only): the host firewall blocks nothing (`rules.v4` is not loaded since `iptables-persistent` was removed), so T0.4 needs no host change. The T0.1 inventory said otherwise; corrected there. From the Mac, TCP 80 and 443 pass Oracle's security list and 8448 does not. |
| 2026-10-27 | The website's well-known files are ready on the portfolio repo's branch `matrix-well-known` (commit `80e243a`, not pushed): `server` and `client` in `public/.well-known/matrix/`, served as JSON, `client` with CORS. matrix-rust-sdk sets no redirect policy, so Element X and our app follow `ramimaalouf.com`'s 301 to `www`. |
| 2026-10-27 | T2.6, first part: encrypted chats show new messages as text, and a message without its key shows "Waiting for this message". The practice account has no recovery set up; the recovery key waits for a test user on our server, so the practice account Rami also uses in Element keeps no new encryption identity. |
| 2026-10-27 | T2.9 added and passed: pictures (or initials) in the chat list. The list now uses the room list service's order instead of sorting by the last message's time, which was empty for a room whose newest event is no message. |
| 2026-10-27 | T0.2 done. Rami confirmed the server name `ramimaalouf.com` (user IDs `@name:ramimaalouf.com`, Synapse at `matrix.ramimaalouf.com`; it can never change), and that the playbook may replace `docker.list` with `docker.sources`. Cloudflare has `A matrix -> 192.18.154.172`, DNS only. |
| 2026-10-27 | T0.5 install done: Synapse 1.164.0, PostgreSQL 18.6 and Traefik run on the Oracle server, all arm64 images. `https://matrix.ramimaalouf.com` has a Let's Encrypt certificate and password sign-in. The real account (admin) and users `@test1`, `@test2` exist; passwords only in the Keychain. The self-check waits for port 8448 and the website: with Rami's yes, the website commit `80e243a` went to its `main`, but Vercel's production deploy failed (cause not known yet). |
| 2026-10-27 | The website's Matrix files are live (`ramimaalouf.com/.well-known/matrix/{server,client}`, through the 301 to `www`). Its deploys had failed since Vercel dropped Node 20; with Rami's go-ahead to merge, the website moved to Node 24 with a small post-build script for the Astro 4 adapter's function runtime, checked on a preview deploy first. Upgrading the website to Astro 5 or newer would remove the script. |
| 2026-10-27 | T0.4 done: Rami added TCP 8448, UDP 443 and UDP 8448 to the Oracle security list (VCN `vcn-20250515-0038`, Default Security List). The playbook's self-check is all green, and matrix.org's federation tester finds `ramimaalouf.com` through the website's 301 (`FederationOK: True`). |
| 2026-10-27 | First messages: the real account (Element Web, through `www.ramimaalouf.com`) and his real federation account exchanged encrypted messages in a new room, both ways. Federation works. T0.5 now waits only for Element X on the iPhone. |
| 2026-10-27 | T0.5 done: Element X on Rami's iPhone signed in to the real account, was verified from Element Web, and sent an encrypted message. One hour after the install the server used 1.8 GiB of 23 GiB, load 0.08. |
| 2026-10-27 | T0.6, first part: the WhatsApp bridge (mautrix-whatsapp `v0.2610.0`, arm64 image) and Appservice Double Puppet run; Rami linked WhatsApp, and his chats and their history arrive in Element X. Bridged rooms are not end-to-end encrypted (the playbook's default). During the history sync the server's load rose to 2.35 and memory to 2.4 GiB. |
| 2026-10-27 | T0.6 done: WhatsApp messages flow both ways through our server, with double puppeting (Rami, in Element X). 265 of 267 WhatsApp chats became rooms with their history. The real account now holds Rami's real WhatsApp chats: a message sent there reaches a real person. |
| 2026-10-27 | The server conversation's review ("is the app ready for prime time?"): not yet. Turned into T2.10 (the real account, read only), T2.11 (WhatsApp message kinds), T2.12 (send photos) and Phase 3's parts. Rami: a read-only drive on the real account is OK; Q4 is team `3V2UU7RRK9`. Safety rule: tests send only as `@test1` or `@test2`; nothing is ever sent, reacted to, deleted or marked read on the real account from a test. |
| 2026-10-27 | T2.10 passed, read only on the real account (signed out after): 254 chats (269 rooms, 15 spaces hidden), a usable list 0.7 s after sign-in, 59 MB footprint. Fixed: spaces showed as chats; senders showed as raw ids until the chat loads its members. The MatrixCore tests now run as `@test1` on our server. M1's last item is done. |
| 2026-10-27 | T2.7 passed on Rami's iPhone 16 Pro (team `3V2UU7RRK9`, the wildcard development profile): it installs, signs in, relaunches signed in, shows chats and sends. Exact's agent drives the phone too (`agent ios --device --phone <udid>`). The offline check waits for Rami. |
| 2026-10-27 | T2.4 passed with `@test1` and `@test2`: unread counts in the chat list; opening a chat sends a read receipt. In a drive, receipts go out only for `@test` users, so a read-only drive on the real account cannot mark a chat read. `scripts/send-test-message.sh` now sends as `@test2` by default and refuses the real account. |
| 2026-10-28 | M0 passed, without the 48-hour wait (Rami: he uses it daily and sees a disconnect himself). Added a small daily database backup on the server (the playbook's `postgres-backup`: 7 daily and 2 weekly dumps, no monthly, a dump at each container start; first dump 42 MB, intact). It does not cover media or the loss of the server; an off-server copy waits for Rami. |
| 2026-10-28 | Rami asked for Instagram ideas in a separate chat (branch `connectors/instagram`, docs only). It tests the account and cloud-IP risks before any build; Phase 4 stays after M2 and M3. |
| 2026-10-31 | Rami: the app must look and work like Beeper's iOS app ("very native and intuitive"), most important first. His walkthrough video is analysed in `research/beeper-walkthrough/report/index.html` (local only; `research/` is gitignored because the video shows real chats): 18 topics with his exact words, clips, stills, what to build, 23 open questions and a proposed order. His top wants, in his words: filter by network ("what I care about the most"), the unread filter, pinned people, photos and GIFs ("the two most important"), then Send Later. Read-only checks: Exact supports 14 of the 21 UI patterns fully and 7 partly (a Swift view covers each gap); the SDK has an API for 19 of 24 features (gaps: writing custom tags for Archive and labels, forward, scheduled sending, search inside one chat, jump to a date). |
| 2026-10-31 | Rami: pull the latest Exact, and bring the chat parts of its sample apps (`apps/messages`, `apps/excord`) into our chat. Exact moved from `cee509ac82` to `1bc4c36cb7` (1,045 commits, a fast-forward; `git reset --hard cee509ac82` in exact2 takes it back). `exact update` refreshed the generated files; the app builds, its 3 tests pass, and a drive as `@test1` signs in and opens a chat. |
| 2026-10-31 | T2.13 passed: bubbles with tails and sender runs, swipe to reply with quotes, reactions, "Edited", and a long-press menu with Beeper's quick reactions. Exact feedback 23 to 27 recorded. |
| 2026-11-02 | Rami answered part of the Beeper report (in another conversation, which also reviewed the report against T2.13). Answers: filter by network in a sheet from the bottom bar, as in Beeper; the sheet has exactly Beeper's list; communities later ("whatever is easiest"); no dashed slot in the bottom bar; a dot on an unread pinned picture, as in Messages; remove "(WA)" and show a network logo (the server change waits for his OK at that time); follow the iPhone's light or dark setting with Beeper's layout, dark first ("I'll predominantly be using dark mode"); a reply keeps the chat visible with the "Replying to" bar (built in T2.13). New decision D9: Beeper's features, Messages' feel. Still open: archive-rule, preview-read, labels-meaning, search-scope, gif-provider, send-later, poll, voice-pause, speed-scope, transcribe, bookmarks, expiry, remind-me, merge-chats, push-order, and the unclear quote at 4:35. |
| 2026-11-02 | The review's corrections to the report: topics 10, 17 and 18's "our app today" predate T2.13; a message's menu is the app's own overlay, not Exact's native menu (no reactions row: Exact finding 27; the newest Exact, `ed43ad09a0`, changes none of the 7 partly supported patterns); the reaction bar has Beeper's six fixed emojis; every message load marks a chat read today (a fix is in progress in another conversation); "(WA)" also shows above sender runs, in quotes and in the reply bar; MatrixCore tests prove reply, reactions and reading "Edited", not yet sending an edit, deleting a sent message, recent emojis or "Seen by". The report's proposed order became tasks B1 to B21 in `tasks/todo.md`, the inbox first. The review's suggestions (photos earlier, the top bar with the info page, "Reply on WhatsApp" after the network work) are not approved yet. |
| 2026-11-02 | Chat fixes from a read-only review against Exact's sample chat apps (`apps/messages`, `apps/excord`), each reproduced first in a drive as `@test1`: each chat keeps its own draft and reply (a reply started in one chat had gone out in another, quoting a message there: a message's id names a message only in its own chat); leaving a chat closes its long-press menu; a chat is marked read only once its newest message has been in view for a second, or when the reader leaves from there (the load no longer marks read; `markRead` is its own request; `sendsReadReceipts` unchanged); the swiped bubble springs back, with one haptic. The bubble already followed the finger: the 2026-10-31 note that it cannot was wrong (Exact finding 28). Drafts last until the app quits. |
| 2026-11-02 | Pulled the latest Exact: `1bc4c36cb7` to `ed43ad09a0` (339 commits, a fast-forward; `git reset --hard 1bc4c36cb7` in exact2 takes it back). No app code changes: `exact update` refreshed `AGENTS.md` (a new `feedback note` command) and `Cargo.lock`; `lock` said no changes (finding 15 again). `test ios` 3 passed, `verify ios` clean, drives clean in light and dark. Finding 21 (`rem` inside `min()`) is fixed there. origin has newer commits than `ed43ad09a0`; not taken. |
| 2026-11-02 | Rami answered every open question of the Beeper report. Preview of a held chat: does not mark it read. Archive: a new message brings a chat back, unless it is muted. Labels: a named group of chats, later ("not a requirement"). Search: chats, then messages, then links. The + panel: photos from the library and files first; a built-in camera later; no polls for now. Voice notes: tap to start, tap to finish, listen, send; no pause. One playback speed for voice notes only, not videos. Transcribe: later. Bookmarks: in each chat's info page and in one list. Message expiry: kept, last. Remind Me and Merge Chats: later. Delete a chat: from our app only, WhatsApp keeps it. Push notifications: after the inbox tasks (B1 to B8). First task: B1, then photos and files. GIFs: KLIPY (D10). Send Later: hold Send, as in Slack, kept on our server (D11); this also answers the unclear quote at 4:35. `tasks/todo.md` updated: the order, each task's answers, and a "Later" list. |
| 2026-11-02 | B1 passed and merged (agent in worktree `multiplexer-network`): each chat's network comes from the bridge bot named in `io.element.functional_members` (the SDK returns no `m.bridge` state), and its logo shows on the chat's picture. Rami's real account, read only: 292 chats, 259 WhatsApp, 30 Instagram, 3 Matrix. Rami allowed read-only drives on any account ("u can use any acct"); writes stay on the test users. Parallel work: one worktree and one simulator per agent (`multiplexer-<name>` beside the main checkout, so Exact's relative paths hold; simulators "MX <name>", iOS 26.5). A `target/` copied from another checkout fails the build (Exact finding 30): build each worktree fresh. `scripts/test-matrix-core.sh` needs `SIMULATOR="<name>,OS=26.5"` when a name could match several iOS versions. Exact feedback 30 to 32 recorded. |
| 2026-11-02 | Phase 3 (push) detailed from a read-only research into tasks P3.0 to P3.7. Exact has no remote push and cannot build or sign a notification extension, so a script of ours adds the extension after Exact's device build (P3.1, the biggest unknown); the SDK has the notification client and `setPusher`; the server needs Sygnal under `sygnal.ramimaalouf.com`. TestFlight stays blocked by Exact's archive check; development builds are not. Rami's part (P3.0) can start now. |
| 2026-11-02 | Merged into `main`: the inbox's floating bar, filter menu (All, Unread, Unanswered, DMs, Groups) and pinned chats (B3, B5, B6), and sending photos and files from a "+" panel (T2.12, B10's "+", B11). Each branch was merged with `main` in its own worktree first and tested there (`verify ios` clean; the network, inbox, photo, file and reply tests pass), then `main` moved forward to it. Rami's real account, read only: the filters and the bar work on 292 chats; no chat is pinned there. Open: the iOS edge effect under the bar (Exact finding 35); a pin on the real account may pin in WhatsApp too (ask Rami first). Exact feedback 35 to 41 recorded; the chat-fixes conversation sent the pending diaries (receipt `f63c011a`) with Rami's yes. |
| 2026-11-02 | Fixed the chat bugs found on the way in T2.13 (each reproduced first as `@test1`): a reply's quote stayed empty (MatrixCore asked the sdk with the quoted message's id instead of the reply's); a reply started low on the screen ended under the keyboard; scrolled messages showed through the reply bar and the composer (they now share one bar in the page's colour); drafts were lost when the app quit (now kept per chat in the account's store, with the message a reply answers). This session builds and drives on its own Simulator ("MX fixes", `EXACT_SIM`), because parallel sessions shared the default one (Exact finding 43). Exact findings 43 to 45. |
| 2026-11-02 | B4 merged: the filter sheet from the bottom bar's up-down button, with Inbox, Matrix and one row per network, each with its unread chats' count; the choice combines with the filter menu and persists. Merged with `main` (drafts, reply arrow) and tested in its worktree first. Exact feedback 48 to 50 recorded. |
| 2026-11-03 | B7 and B8 merged: a chat's long-press menu (Archive, Move to Low Priority, Pin, Mark as Unread, Mute, Delete), muted rows with a bell and grey counts, and Archive and Low Priority lists in the bar and the sheet. Archive and Delete live in one account data event, because the SDK cannot read a custom tag's current value; Delete never leaves a bridged room (with mautrix's `bridge_matrix_leave` on, it would leave the WhatsApp group). Nothing of this reaches WhatsApp except Mark as Read. Exact feedback 51 and 52. |
| 2026-11-03 | B9 and B10 merged: the chat's own top bar (Back with the inbox's other unread chats, the picture with its network logo and the name in a glass capsule, "..." with Pin, Mark as Unread and Mute), which also ends T2.13's sharp bar above the long-press blur; and "Reply on <network>" with the network's logo in the text field. Exact feedback 53 to 56. |
| 2026-11-03 | Fixed the app's open Exact findings in pull requests to exact2, each reproduced first on its newest commit (`880d4f8652`), as Rami asked ("well defined: make a PR"): #1329 (43: `ios --run` waits for a running drive), #1337 (38: a HEIC over 256 KiB showed empty), #1338 to #1340 (13, 17, 47: agent messages), #1341 and #1342 (9, 11, 24, 39: docs), #1343 and #1348 (37, 34: `verify`), #1344 to #1347 (23, 42, 46, 15: `update`, `ensureBun`, the patch check, `lock`), #1349 (36, 37, 41: compiler refusals). Then #1355, #1356, #1358 and #1359 (30, 22, 7, 9 and 10). Design questions stay feedback, which waits for Rami's yes. New findings 57 to 59, first numbered 51 to 53 (host tests need the Metal toolchain and run all 318 classes; `caps` counts one more line than `wc -l`). |
| 2026-11-03 | B15 merged, with T2.11's videos: a "New" line (a chat with many unread messages opens there, as in Beeper), a jump-to-latest button with the unread count, "Seen by" in groups and "Seen" in DMs, one header per day or gap ("Today 9:41 AM"), large emoji and stickers with no bubble, tappable links (Safari's in-app view), and videos with a poster that play full screen. A quote showed its sender's raw id when the chat loaded before its members (the SDK copies the quoted sender without a profile); MatrixCore now names it. Exact feedback 60 to 63; another conversation's 51 to 53 became 57 to 59 (the numbers were taken). |
| 2026-11-03 | B14 merged: the full message menu (Reply, Share, Forward to several chats with search, Copy, Mark as Unread, Edit and Delete for your own), long press on every kind, and the emoji sheet with the account's own frequent emojis (shared with Element). A drive refuses react, edit, delete, forward and Reset on any account that is not a test user. After a merge that adds a package (B15's in-app browser), run `bun install` in `apps/multiplexer` before building `main`. Exact feedback 64 to 68. |
| 2026-11-03 | B16 and B17 merged: voice notes play with a drawn waveform and one app-wide speed; record with tap to start and finish, a draft to play or delete, and Opus sent as `m.audio` voice events. Exact feedback 69 to 72. |
| 2026-11-03 | B21 merged: the inbox draws its own "Inbox" title row with a pull-down menu (Select Chats and Merge Chats greyed, Settings), because Exact's large title cannot open a menu; the title no longer shrinks on scroll. Settings: account, voice note speed (the same setting as the chip), Sign Out, version. Exact feedback 73 to 76. |
| 2026-11-03 | B20 built on branch `work/b20-chat-info` (not merged): the chat info page zooms out of the chat bar's capsule, with the picture, name, network and member count, Search (disabled until B19), Archive or Unpin, Low Priority, More (Pin, Mark as Read, Mute, Delete), the newest photos and videos, members, Edit Group Info (name and picture), Customize for Me (a name only you see, in global account data `com.ramimaalouf.multiplexer.names`: the SDK cannot write custom room account data), and Add Member for plain Matrix groups only. Bookmarks wait for B14's bookmarks; Jump to Date has no SDK call. |
| 2026-11-03 | B20 merged: the chat info page. Exact feedback 83 to 85 (B18 holds 77 to 82). |
| 2026-11-03 | Rami: "all suggestions ok". Filter sheet: the Matrix row stays first, numbers count unread chats. A pin stays in our app and never pins in WhatsApp. A deleted chat that comes back shows only its new messages. Your own message brings an archived chat back. A mention in a muted chat shows "@" with no push. WhatsApp mutes show the bell. Mark as Unread inside a chat goes back to the list; Back's count leaves out muted, archived and Low Priority. A chat opens at the "New" line. Your own message says "Sent", not "Delivered" (our server has it, not WhatsApp). Links open in Safari's in-app view. Typing indicator: later. Mark as Unread marks the whole chat; no "Forwarded" label; Edit and Delete hide after WhatsApp's limits; no skin tones. Info page subtitle uses "·"; Add Member hidden in bridged groups. The inbox keeps its own "Inbox" title row; Select Chats and Merge Chats stay greyed. Still waiting (not suggestions): removing "(WA)" (server), the KLIPY account, delayed events (server), Apple setup for push, erasing 4 old simulators. |
| 2026-11-03 | Rami's choices built on branch `work/choices-followup` (not merged): "Sent" instead of "Delivered"; in a WhatsApp chat Edit hides after 15 minutes and Delete after 48 hours (mautrix-whatsapp declares both; other networks keep no limit); "·" in the info subtitle; a deleted chat that comes back shows only the messages after the delete (it showed its whole history: the delete's time now stays in the chats account data event as `cleared`); our own message brings an archived chat back, a muted one too (an unmuted one already came back). Exact feedback: one new finding (no unit test for a contract `fn`) and new evidence for a known one. |
| 2026-11-03 | B18 merged: search all chats from the bottom bar (field and close in the app's glass bar; recent chats and searches; Images, Videos, Links, Files; results in the order chats, messages, links; a hit opens its chat at the message). A local, encrypted search index (key in the Keychain). Exact feedback 77 to 82. |
| 2026-11-03 | B19 built: search in one chat from its info page's Search, which turns the page into it in place (as Beeper's). Words come from the search index, kept to the chat; Images, Videos, Links, Files and Audio come from timelines of the chat filtered by message type, so a photo, file or voice message is found by its type, not its file name. Exact feedback in its diary entry. |
| 2026-11-03 | B14 and B15's media criteria built: swipe to reply on photos, videos, stickers and files, and Copy for a photo (a PNG, through Exact's `@exact/clipboard`). The failing frequent-emoji test is fixed in its own conversation (branch `fix/frequent-emoji-test`). Exact feedback 87 to 91; the 2026-11-03 send (17 entries) is recorded in the feedback README. |
| 2026-11-03 | B13 Send Later built (Rami's OK for delayed events, 1-year maximum, on the server through the playbook on `server/phase-0`). Hold Send for set times or a picked one; the message waits on Synapse (MSC4140) and goes with the phone off; a chat bar and a list (filter sheet row) with Send Now, Change Time, Cancel. Not in end-to-end encrypted chats (a delayed event cannot be encrypted). The WhatsApp check on the real account passed (13:14, with no device signed in). Exact feedback 93 to 95. |
| 2026-11-03 | B12 built: GIFs from KLIPY in the + panel ("Search KLIPY"): trending, then a search after a pause; a tap sends KLIPY's largest GIF under 4 MB as an animated image; animated GIFs play in the chat. The app key comes from the Keychain at build (`scripts/setup-klipy-key.sh`). Still to check: a GIF sent from the app plays in WhatsApp (needs Rami's account and OK). Exact feedback 92. |
| 2026-11-03 | Fixed the failing MatrixCore test `testFrequentEmojisCountReactionsAndReset`: the frequent-emoji counts were right; the test took reactions back while the sdk was still sending them, and the server's copy showed again for about a second. The test now waits for each reaction to be on the server; MatrixCore counts a reaction from the sdk's answer. Details in `tasks/todo.md` (B19, "Known failing test"). |
| 2026-11-03 | B15's last criterion built: the jump button counts the unread messages below the view (it falls as you scroll), and the "New" line shows when the first unread message is further back than the first page (the chat pages back to the read receipt). |
| 2026-11-03 | M0 rechecked with 7 days of data (read only), and the server branch `server/phase-0` merged into `main` (it held M0's close, the backup, Instagram, LinkedIn and delayed events). Both directions work: 99.6% of WhatsApp messages arrive within 10 s; all 6 messages sent from Matrix reached WhatsApp. No logout; 24 websocket drops in the bridge's journald log, with no sign of a gap in messages after any of them. CPU p95 4%, memory p95 14%: under all three of Oracle's idle limits, whose scope for Pay As You Go is still not confirmed. Backups run and are intact, but on the same disk. B6: a pin in our app cannot reach WhatsApp (Synapse sends no account data to bridges). B2 and P3.3 prepared on branches, not applied. |
| 2026-11-03 | Exact gaps: four pull requests to exact2, each reproduced in a minimal app first: #1406 (B9: a drive can already edge-swipe with `tap root drag 320 0 from 2 <y>`; the refusal now names it), #1407 (B1: a labelled image counts in its link's spoken name), #1410 (B21: a large title opens when a route with no bar gets one), #1411 (T2.8: a loading or start line is a marker item put first by a `derive`). No PR: finding 19 (not reproduced), 35 and 50 (design questions for the Exact team). New findings 97 to 101. |
| 2026-11-03 | L1 built ("Later"): Camera in the + panel. A full-screen camera (`@exact/camera` over `@exact/media-capture`) with Flash and Switch Camera; the shutter's photo joins the tray as a picked photo and goes with Send. Photos only: Exact has no video recording (a native module would be needed; not asked for). Proved on the Simulator with the agent's camera as `@test1` (a photo with its caption sent); the real camera needs Rami's iPhone (`tasks/todo.md`, L1). Exact findings 102 to 105. |
| 2026-11-03 | T2.6: the recovery key opens the account's key backup in Settings (Encryption), so a new device reads older encrypted messages. Proposed for Rami: end-to-bridge encryption stays off (todo.md T2.6 gives why). |
| 2026-11-03 | T2.8 done: a row above the oldest loaded message shows a small spinner while older messages load and "Start of the chat" at the room's first message (one more row of the transcript's list, Exact finding 20). Fixed with it: a chat that opens at its "New" line never loaded older messages (the list asked once, while the line was placed). B9 done: a real edge swipe over the messages goes back with no reply started. |
| 2026-11-03 | Transcribe built ("Later"): a voice message's long-press Transcribe, on the iPhone with Apple's recognizer; the text shows under it and is kept. Rami checks one real voice note on his iPhone. |
| 2026-11-03 | Rami on M0's, B2's and P3.3's questions: "do whatever you think is best". Applied: a daily pull of the dumps, media and signing key to the Mac (`server/pull-backup.sh`, launchd; no cost); the Instagram bridge back to warn; B2 with all three suffixes removed (the app shows each network as a logo, B1); the two unused Instagram images and our build's cache deleted by hand, because the playbook's prune tools would also delete other projects' stopped containers on the machine. Sygnal installs when P3.0 is done. Details: `server/notes/install.md`. |
| 2026-11-03 | B2 done: a read-only drive on the real account saw 0 WhatsApp suffixes in 189 chats; Instagram names change on each contact's next update. The drive found two app bugs (todo.md, B2): a group whose newest events are all member events opens empty on a new device, and a preview shows a raw user ID as sender. |
| 2026-11-03 | Remind Me built (B7, B20, "Later"): a reminder to answer a chat, from the long-press menu or the info page's More, with Send Later's times (`LaterSheet`). Kept in the account's data (`com.ramimaalouf.multiplexer.reminders`), so other devices see it; this iPhone notifies "Reply to <chat>" at the time (`@exact/notifications`), and a tap opens the chat. The filter sheet's Reminders row lists the chats until you answer or clear. |
| 2026-11-03 | Bookmarks built (B14's menu row, one list from the filter sheet, the info page's row, B19's kind). Storage decision: one global account data event, `com.ramimaalouf.multiplexer.bookmarks`, as the names only you see. Matrix has no bookmarks, and the SDK cannot write custom room account data. Account data reaches only the account's own devices: Synapse 1.164.0 sends a bridge room events, receipts and typing, to-device messages, key counts and device lists, never account data (checked on our server, read only), so no bookmark reaches WhatsApp. Each bookmark keeps the chat, the event, the sender, the text (500 characters at most) and the kind, so the list shows without opening a chat; an edit or delete later does not change it. Fixed on the way: a crash at launch when several parts started the sync at once. |
| 2026-11-03 | Merge Chats designed, not built (todo.md "Later", plan Q6): Beeper's feature read from its help page; a merge kept in account data is sound with Matrix; a switchable chat is recommended over Beeper's combined timeline, which would make every message action follow its own network. Waits on Rami. |
| 2026-11-03 | Message expiry built (the last "Later" item): the info page's Disappearing Messages row sets WhatsApp's timer through the bridge's room state. Also fixed: a chat whose newest events are mostly hidden (tonight's renames) opened empty; it now pages back to its messages. |
| 2026-11-03 | B22 Select Chats done: the title menu starts selection; a chat's long press starts with that chat selected. Rows and pinned pictures share selection marks. Archive or Unarchive, read status, mute, priority, pin and Delete act on every chosen chat. A pending spinner disables edits; success ends selection; failure keeps it and offers retry. The title is opaque so scrolled chat text cannot show through. Proved by two-device MatrixCore testing and iOS drives, with light, dark and the largest text size checked. The previously queued merged timeline suite passed 21 enabled tests, with one intentional skip and no failures. Labels remains next. |
| 2026-11-03 | Push without P3.0, on the Simulator "MX main" (branch `work/push-prep`). MatrixCore: `PushContent` and `MatrixPush.content` (the extension's memory-constrained client on the app's store, lock `notifications`; the app's client takes it as `app`), and `setPusher`, `deletePusher`, `pushers()`. A multi-process lock needs session delegates: `SessionStorage`, backed by the session's Keychain item. `testAPushShowsTheSenderAndTheText` as `@test1` and `@test2`: the extension's client read the message in 2.35 s (plain room) and 2.76 s (encrypted room) while the app's client ran on the same store. The app asks for notifications after sign-in (and Settings has "Turn On"), gets a sandbox token through callbacks added to Exact's app delegate at run time, and sets the pusher (`...ios.dev`, `event_id_only`, Sygnal's URL; our server takes it with no gateway yet); Sign Out deletes it. `scripts/add-notification-extension.sh` adds the extension (73 MB, MatrixCore and the sdk inside) and the push entitlements after Exact's build. `simctl push` runs no extension, but the Simulator has a real sandbox token, so `scripts/send-test-push.sh` with P3.0's key can prove the extension on the Simulator before the iPhone. The App Group store move is planned (`matrix-core/NOTES.md`), not done. Exact feedback 117 and 118. |
| 2026-11-03 | Merge Chats: Way A, the switchable chat (one row; network tabs in the chat bar; the default network kept with the merge, so it follows the account). Decided by the coordinator under Rami's "continue as you see fit"; Rami may override (B, Beeper's combined timeline, was the alternative). Q6 answered so. |
| 2026-11-04 | B14's open risk closed (branch `work/account-data-safety`): every change of the account's own data (names, archive and delete marks, reminders, frequent emojis, bookmarks) starts from the store's event, else the server's, and throws if that read fails (`AccountData.swift`). The test failed before the fix only for a change made before the first sync (an emoji count); right after the first sync the store already had the data. Another device's bookmark now reaches the list in about 2 s through the account's data watch (also reminders); the minute's reload is gone. P3.6's first criterion checked without APNs: Synapse's own `GET /notifications` shows a muted chat notifies nothing, a bridge's mentions-only chat only mentions, a normal chat everything (`PushRulesTests`); our mute already does this. Also fixed on the push branch: a deleted chat hides every message its open timeline shows. |
| 2026-11-04 | The frequent-emoji test failed again, also on `main`, for a new cause: the sdk can replace a timeline item under a new id while the event stays the same (a message went from id 40 to 47), and `toggleReaction` returned silently for an id it could not find. The app had the same bug: a reaction tap could do nothing. `TimelineItems` now remembers each id's event and finds a replaced item by it; a message truly gone throws `MatrixCoreError.noMessage`. 3 failures in 3 runs before, 3 passes in a row after (branch `work/emoji-test`). |
| 2026-11-04 | UI faults, worst first: the chat bar fixed in the app (its backdrop sized by the bar, so no message shows behind the name); `check` is clean on it only with a local exact2 branch (`local/check-hidden-by`, not pushed) that tells the iOS host's check which opaque views cover an item. B3: the app draws the edge effect under the bottom bar. B4: no longer seen. B21: still open after three tries (trace in todo.md). |
| 2026-11-04 | Health check of `main` after five merges (branch `work/main-health`): the whole MatrixCore suite, one class at a time with the lock let go between classes (load 2 to 10, one spike to 27): 74 passed, 2 failed, none on the first sync. `VoiceTests.testAVoiceNoteReachesTheOtherWithItsLengthAndWaveform`: a test bug; it found the received note by length and size, which an earlier run's note shares (the same recording), and the newest match could be that note while this one was on its way; it now finds it by event id (2 of 2 after). `NetworkFilterTests.testTheNetworkFilterNarrowsTheListAndThePinsAlsoUnderUnread`: the test process was killed from outside ("signal kill") after 50 s, no assertion failed and no crash report; not reproduced in 3 runs. `test ios` 6 passed; `verify ios` clean. |
| 2026-11-04 | UI review resumed in work/polish (multiplexer-older; T3 binding remains detached work-exact-gaps). Select Chats explicitly speaks bridge networks; Settings Notifications wraps at largest text. Sender wrapping transferred to Later. Normal Exact ed43ad09a0 verification: 6 tests passed, light/dark checks clean, eight largest-text screens without overflow. Finding 49 remains open; local befb32d3cd experiment preserved, not required for app fixes. |
| 2026-11-04 | Integrated work/polish commits 7e05b02 and c56f5a2 into main. App changes match the UI lane’s verified files; retained the health-check history and coordinator assignments. Sender preview wrapping stays pending in Later; no local Exact experiment is included. |
| 2026-11-04 | Push readiness: duplicate Labels preserved on work/labels-finish at c2c72da and handed to its sole owner. Shared-store preparation committed as 0939ebc: optional session location, recoverable directory move before SDK restore, in-place Keychain updates, agent isolation and per-session deletion. Filesystem tests 11 passed; push/search/sign-out regression selection 15 passed; pre-integration verify ios clean (6 tests). Entitled migration and physical push remain blocked on P3.0. Main cebda48 incorporated in 0fbdf15, preserving Settings notification wrapping; integrated verify ios passed 6 tests, light/dark checks and 8 largest-text screens (75.2 s). Only existing Exact finding 1 received evidence; no new allocation or feedback send. |
| 2026-11-04 | Integrated push readiness head 86d3a80 into main with no code conflicts; refreshed the app’s MatrixCore copies. Missing legacy data without an available App Group remains conservatively unavailable: session metadata is retained and replacement login is refused until recovery, rather than risking a store moved before metadata persisted. Entitled migration and locked-phone delivery remain unverified. |
| 2026-11-03 | L2 built: the filter sheet lists the account's spaces after the networks (14 WhatsApp communities on the real account, read only), without each bridge's own space; choosing one narrows the list. L3: Requests (Matrix invites, with Accept and Decline) built; a network's message request is not an invite and waits for one to look at; New Space asks Rami (a Matrix space, the same as Labels, or none). Fixed on the way: two sources asked at once at launch each started the sync and crashed the sdk's room list. |
| 2026-11-04 | L3 New Space: coordinator approved a private Matrix space. Built required name and optional picture, empty spaces in filters, and chat membership from the menu or info page. Core community/Requests tests passed 8/8; iOS verification passed 7 tests with no findings. A review found and fixed a late completion navigating away after dismissal; the callback belongs to its initiating route entry. Space-only sync changes refresh the list too. |
| 2026-11-04 | Later ready for serialized integration: tested code head `1a38b7c` incorporates main `03fec0f` and UI main `cebda48`. New Space `149843c`; room-member preview resolution and fallback wrapping `dc70b9a`; merged-space compatibility `840eea5`. Ten existing focused core tests and both corrected compatibility tests passed; the latter proves new children survive a later failure and retry completes membership. Final `verify ios`: 7 tests, no findings, 9 largest-text screens. Signed-in Select Chats fallback wraps in both appearances at largest text; account signed out and own simulator shut down. Prior real-account 29-to-zero raw-sender evidence retained; no new real-account drive. Main `316e116` arrived during verification and is deliberately left for coordinator integration, preserving push/shared-store migration. No main merge by this lane. |
| 2026-11-04 | Integrated the complete Later branch e93aa0e with main 316e116, preserving shared-store migration. Combined verify ios: 7 passed, light/dark clean, 9 largest-text screens without overflow (186.9 s). Combined MatrixCore selection: 25 passed, 0 failed/skipped (224.2 s), covering communities, Requests, preview senders, push and session stores under the shared lock. Labels remains outside this integration pending review fixes. |
| 2026-11-04 | Integrated full Labels branch 2b55caf after the combined 39-test selection passed on main under the shared lock (no failures/skips, 1062.9 s). Preserved all earlier UI, Spaces, Requests and session-migration work. Contract build clean; app/core code identical to the lane’s final 9-test iOS verification, with light/dark and 11 largest-text screens clean. The archive fix changes only test event sequencing. Feedback remains local per Rami. |
| 2026-11-08 | D12: an agent CLI, `mx` (Swift, MatrixCore, macOS SDK built by us). C0 passed as `@test1`: sign in, chats (fresh, 0.3 to 0.5 s warm), parallel calls, sign out removed the device. A cold first run lists chats before the server's order arrives (not by recency); warm runs are in order. |
| 2026-11-07 | R04 changed for chats with no kept copy (branch `fix/demo-bugs`): such a chat now waits for its full first screen under the loading spinner, instead of answering on the timeline's first diff. Why: on a new device that diff holds only the newest message, which showed alone for about 0.35 s and then jumped up (seen in the demo recording). A chat with a kept copy keeps R04's early answer, since the copy covers the older rows. The older-messages row keeps one height in both states. The demo staging seats a third contact in its group: its bot is listed but never joins, so the app's member count (which subtracts listed service members, right for real bridges) read the group as a DM. |
| 2026-11-07 | DMs or Groups for a bridged chat (branch `fix/members-composer-groups`): `m.direct` decides first; a bridged room not marked direct with at most 2 people besides its bot is what its bridge's `m.bridge` says (`com.beeper.room_type` `dm`, else a group), read once per room from the server and kept; with no bridge state the count decides, as before. Why: the count cannot tell a group with one other person from a DM. A read-only audit of the real account (349 rooms) found every bridged DM in `m.direct` with room type `dm` and no bridged group there, so only a few rooms are asked. Also: the info page counts a service member out only when it has joined (the list's rule), and the chat's composer shows from its first frame. |
| 2026-11-08 | Rami said yes to a Mac spike now, and to local notifications only on the Mac (no APNs there). Spike result: the SDK builds for macOS from the pinned commit; the app builds for the Mac with `#if os(macOS)` branches in four module files; sign-in, the chat list, a chat and sending work. Exact findings 156 to 158. The risk "matrix-rust-components-swift is iOS only" is retired. |

### Appearance preference (2026-11-04)

Accent is a local persisted root setting, alongside playback speed. No account data or network
write is used. The exact six-digit sRGB fill is retained for outgoing bubbles and badges;
black or white foreground is selected by contrast. The app computes readable light/dark
control tints separately. The native iOS picker edits a draft: Cancel discards it, Use Color
commits it. Default/reset is blue (`#007aff`). Native tests and verify pass, but app-wide
acceptance remains open for the separately owned framework navigation-root tint defect.

Navigation tint follow-up: local finding 125 records the stale prominent header.
The logical-root candidate passed 19 host tests, but a rebuilt app still showed a blue
native Sign In button for persisted yellow in a cold light-mode DISPLAY capture. One dark
capture showed yellow with black text. A later host fixture initially failed because its
encoded color pair was malformed; corrected decoding preconditions and the valid pair pass
20/20 tests. That fixture does not reproduce the native pixel failure. A development-only
observer now reproduces the blue capsule in DISPLAY while root, window and navigation bar
all resolve the intended brown tint. Its traversal regression passed 3/3 host tests and the
driver control passed 16 assertions. Capture bracketing was stable, but public UIButton
configuration and unique item association were unavailable, so the specific native paint
cause remains unproved. An earlier brown capture remains negative reproduction evidence.
The retained-item prominent tint candidate now passes 43 focused host tests on iOS 26.5
(nine navigation lifecycle, 20 AppAccent, 14 BarFace; no skips). Earlier two failures were
strict RGB reads of unset test-window baselines before ownership operations; explicit dynamic
baselines plus a separate nil-restoration control passed. A test callback's off-main layer read
was corrected separately. Production QoS reports have no measured stall diagnosis yet.
Native DISPLAY fill/foreground acceptance and pre-26 execution remain open.
`exact2-navigation` remains frozen at `7529006ab9`.
The test-owned main-thread violation is corrected and AppAccent 20/20 passes without that
warning. Candidate native cold yellow/light and mounted orange/light captures are positive.
A reset capture after an unexpected system Save Password prompt shows qualitatively cyan
label ink rather than expected white. Native enabled/highlighted/dimming state at capture
was not recorded, so cause remains open. Dark and remaining navigation cases are unproved.
Three foreground reset controls now pass in the supported scene-bearing ExactTestHost
(3/3, no skips, iOS 26.5): no alert, completed alert, and disabled-alert/re-enable. Active
scene/window, presentation/dismissal, dimmed/restored mode and strict foreground properties
were exercised. The earlier bare-runner attempt failed presentation setup, not foreground
assertions. Hosted logs retain 38 selected-state UIKit warnings; no cause is assigned.
Public-property success does not resolve the native cyan pixels. The next native control
reproduced cyan-looking reset text without an observed alert, through a documented
disable/re-enable sequence. Enabled brackets passed; exact native state and cause remain
unproved. A premature cleanup notice was corrected before handoff, then no-opener/process/
shutdown checks and owner release completed. The next observation reuses the existing gated
diagnostic in the same binary to separate item attributes, public button facts and pixels.

Current validation limits: the shared-public-API unread control failed on unchanged
`a09a33d` (23/25) and the cache branch (19/25), with every sent event present on the
server and the reader's receipt still at its pre-batch anchor. The SDK contains an
upstream gappy-sync recount regression compatible with this behavior, but the executed
pipeline is not established. The isolated selected-room subscription pair passed all eight
cases, including its control, so it established neither a fix nor subscription necessity.
Historical cache native evidence showed an available row at 11 ms and source reply at 68 ms,
with cached content visible during the push. Video and source clocks do not establish an
absolute tap-to-row time. A fresh review then found four lifecycle defects: deferred older
work after reset, late unread positioning after search, empty-budget retry and final-page
delivery ordering. Three corrections are drafted; the fourth needs a sound SDK delivery
boundary. Neither TimelineStart, Idle nor a fresh listener snapshot proves pending cache
events reached Swift. Current source is unaccepted; old measurements remain historical.
Focused correction validation now includes two passing controlled core tests and eight passing
pure Contract fixture tests on a genuine development build. Separate timer controls passed
three cases and reproduced replacement-placement expiry at the old visit's deadline: at the
authored 801 probe, placing was false although the replacement deadline was 902. All production
inputs remained unchanged. Later failed-case assertions advanced mutation ticks, so no
absolute later send timing is inferred. The reviewed placement-operation correction now
passes all 16 controls: original eight, unchanged four timer regressions, and four new
same-visit/repeated-event/late-unread/readiness-reset controls (329 compiled steps). The prior
replacement RED is green. Authored boundaries verify queue retention, one deferred send and
no duplicate. The current producer emits no warnings; historical nested-read diagnostics
remain recorded, with no broader native/search acceptance inferred. Real search/navigation,
final-page delivery and deep-unread checks remain open.
Inbox's compact header failed native scroll inspection because
its material starts below the status band; a route/scroller-local paint-only extension is
being implemented in isolated source only. The proposed `backgroundExtend="safe-area-top"`
affects decorative material and solid backing, not layout or hit bounds; it is unbuilt and
not consumer-ready. No guessed inset or global viewport change is used.
Source resumption confirmed only schema/lowering/compiler-test scaffolding exists; no host
paint or lifecycle implementation has been validated. The next authorized source slice is
logical owner/clip/edge resolution with lifecycle fixtures on the tested framework base.
Material/solid projection, native display proof and inbox adoption remain later gates.
The full-root cached-search harness source is checkpointed at `cb97600` after two scoped
reviews. Its first producer-only attempt staged successfully, then composition rejected a
declared environment key absent from the wrapper entry point's static reads. No producer or
browser control ran. Cleanup verified owned descendants/openers and released the slot.
Source tracing confirmed Exact transforms environment reads only in root `app.ts`; imported
modules reject remaining reads. Failed-attempt evidence is preserved in lane docs commit
`0b95198`. A narrow test-artifact boundary is now authorized in source: retain and hash the
byte-identical production input, then use the pinned official `inlineSettings` transform with
an explicit empty synthetic key and a fresh descriptor directory without environment files.
The wrapper must enforce the same synthetic value, and later genuine producer settings must
agree with the transformation record. No manual replacement or unused dummy read is accepted.
This revises executable-byte equality to verified official-transform equality; it does not
change production code. Source review precedes any new staging, producer or browser run.
Environment correction `cb43e9f` now passes its separate bounded validation: 12 exact
environment controls, fresh staging, composition/TypeScript, normal development producer,
official artifact equality and actual compiled grant normalization. Normal Exact `ed43ad09`
and pinned Rolldown 1.2.9 remain this harness's toolchain, separate from root's native `d0d66b1`.
All 650 actual producer inputs match before/after; genuine receipt `76cd8545` and 285-file
bundle manifest `1959ec21` are frozen. Seventeen producer warnings remain recorded. Cleanup
released the scheduling lock at 07:09:41 UTC after process/openers/source checks. The three
browser cases now have a separate bounded handoff; they are not yet reported passed.
Coordinator initially compared the genuine receipt hash against its reformatted JSON copy
and incorrectly sent a handoff after that check failed. Launch was immediately held. Corrected
checks verified the genuine file, parsed copy equality, full bundle and cleanup before reissue;
the lane must confirm no prior launch. This was a coordinator validation-path error, not a
producer defect. Preserve `tasks/evidence/cache-environment-producer-validation.json`.
The first browser case then stopped during setup: the captured module URL correctly used
`/.exact/gen/<generation>/modules/index.js`, but the harness asserted `/modules/index.js`.
No controller connection or search/placement assertion ran; the other two cases were unstarted.
Cleanup released resources at 07:24:17 UTC with no source/product changes. A final bounded
source-only correction may validate the captured initial URL against the producer generation
and origin, retaining its identity. No further producer/browser run is authorized in this window.
The background owner resolver is frozen at source round 2 after attachment, equal-cover
reparenting and fixture corrections. Scoped review remains pending; applied geometry must be
acknowledged after deferred cover application, not inferred from cached cover values. No
material/solid projection or consumer readiness follows from this source slice.

Capacity recovery: builds stopped at ENOSPC with less than 200 MiB available. A fresh
check later found about 69 GiB free without coordinator deletion; the cause is not attributed.
The rejected `rm -rf` incremental-cache cleanup was not retried. Runtime and heavy build
windows remain serialized, with fresh capacity checks before resuming.

### Coordinator checkpoint (2026-11-05)

The prominent-item candidate now completes its bounded native appearance/Settings matrix.
The coordinator inspected dark-white, light-black and reset DISPLAY captures plus partial
and settled Settings edge-gesture frames. Dark-yellow proof is retained from the earlier run;
R3 selected white and black through the real picker with fresh display-to-point geometry and
exact saved-color gates. Plain native Back, one visibly cancelled edge and one completed edge
passed. Candidate executable `1ee10e7f` and four-file framework patch `3d944845` stayed unchanged.
The lane's durable receipt is `multiplexer-older` commit `c0f34f18`, file
`docs/exact-feedback/proposals/prominent-native-r3-receipt.md`. Product-only commit preparation
is authorized; framework integration and combined-app validation are still pending.
The product-only framework commit is now `40bafa7e`, directly atop row-cancellation fix
`7529006`. Coordinator independently verified its complete diff hash equals tested `3d944845`.
Regression routing remains a separate source-only follow-up: move extension tests into the
declaring class and mark the three scene-dependent entries for the supported hosted runner.
Diagnostics and the interactive UIKit visual reference remain excluded from the product commit.
Regression commit `d0d66b1` now follows `40bafa7e`; its complete two-file diff matches the
validated patch `a6be089d`. Reorganized tests passed 43 bare and three hosted cases separately,
with no failures or skips on iOS 26.5. QoS and selected-state warnings remain recorded; both
runs had no Main Thread Checker reports. The coordinator created clean framework worktree
`/Users/rami/Documents/code/exact/exact2-multiplexer-integration` at this head. Root app paths
remain unchanged: supported `update` also runs the Contract formatter/compiler, so dependency
refresh belongs to the next guarded integration build window, not source-only preparation.
That dependency integration now passed: official `update` changed six generated path/schema
files only, then the Contract/TypeScript gate returned `[]`. The new framework's declared Bun
dependencies were installed with the frozen lock; its tracked sources remain clean. App package
paths still use the normal checkout's identical package tree, and all 30 native MatrixCore copies
match canonical sources. Preserve the initial documentation-symlink preflight failure and stopped
gate before dependency setup. Receipt: `tasks/evidence/framework-dependency-integration.json`.
A fresh native build and combined-app verification now passed at app `6a333a41` with
framework `d0d66b1`. The no-install build took 383.132 seconds; its roster probe briefly
booted only MX main, then shut it down, with no app installation during that build.
Executable `88cdd9c2` and complete bundle manifest `8664c4c4` were verified before runtime
and after installation. Native verify passed all 12 authored tests in 122.8 seconds and
reported no findings on light/dark checks or spill across 14 body-53 screens. The coordinator
inspected saved light, dark and appearance screens. A later direct Device capture showed
SpringBoard because verify had closed the app; it supplies no additional live app proof.
The separate symbolic verifier delivered three scripts and skipped nine unsupported scripts;
that limitation is distinct from the 12 native test passes. Lean semantics was unavailable.
All 99 tracked runtime processes ended, large/light was restored and read back, MX main
was confirmed Shutdown, and the owner-checked scheduling lock was released at 06:56:39 UTC.
Receipt: `tasks/evidence/framework-integrated-native-validation.json`. This closes the bounded
dependency/build/auth-free integration check, not authenticated chat, status-band or cache proof.

Reset blue retains pale cyan/light native text. The existing observer recorded correct white
normal title attributes, and a UIKit-only hosted reference reproduced the qualitative hue
without Exact projection objects. Readable polarity passed the bounded matrix; neither literal
white raster output nor numerical contrast is certified. PNG transfer metadata is unspecified.
This evidence does not close intermittent authenticated chat corruption, pre-26 execution,
symbol/highlight/focus behavior, or the inbox status-band/material work. R3 cleanup first blocked
release while the simulator still reported Booted, then confirmed Shutdown and every owner/process
check before releasing. No premature handoff occurred in that run.

Cache placement is preserved as local checkpoints `6cf4151` and dependent `63c5d6e`.
The latter's 16 passing controls do not make its unfinished foundation merge-ready. Full real
search/navigation harness work is source-only; final-page delivery and deep unread remain open.

Bounded receipt capture at isolated `d7028a98` compiled successfully. Its first exact test
passed, but the runner rejected interleaved DEBUG output because it expected the test name and
`ok` on one line. The run stopped: 18 tests did not start. Preserve the raw failed runner receipt
and separate log-based first-test result. Matcher-only correction with offline parser controls
is authorized, without product edits or rerunning the passing test. Capture composition,
session revocation, FFI copy bounds and app integration remain unproved.
Continuation result: matcher correction `73a336e` passed eight offline parser fixtures.
The 18 unstarted selectors then passed once using the unchanged binary directly, with no
Cargo invocation. Together with the preserved first pass, all 19 distinct capture tests pass
on `d7028a98` / binary `91f1ab5f`; the original failed runner receipt remains unchanged.
Owned processes ended and target-openers checks passed. This validates the admitted Rust
capture subset, not allocator/latency bounds, FFI copies, session ownership or composition.
The next source-only plan maps exact-identity composition against the tested state primitives.
That source plan (`d9c68261`) passed five independent document-review lenses without findings.
The isolated Rust-only composition unit is authorized in source: shared operation budgets,
exact captured preview plus revision-checked eligibility, and terminal private session acceptance.
No build, FFI export, native lifecycle hook, advanced ordering or app integration is authorized
by this step. Implementation requires its own source review and later validation window.
Implementation `57fac7b5` passed the second scoped source review after test-only guard and
qualifying-envelope corrections. A separate bounded host window is now authorized against
manifest `a3247a4d`: one offline compile, then 31 exact direct-binary tests once if compilation
succeeds. Historical state/capture binaries must be preserved first. Stop on the first failure;
1200 seconds of work plus 120 seconds of cleanup must fit before the user's wind-down.
This is execution authorization, not a result. Pending timer expiry, actual gate contention,
SQLite composition, FFI and native lifecycle remain outside the selected proof.
Host result: the one compile and all 31 exact selectors passed on `57fac7b5`, binary
`3020ad05`, with no retry or ignored test. All owned groups ended and target-openers check
passed. The proposed managed-owner/foreign-transfer plan remains unaccepted; a custom string
packet versus bounded typed record needs an explicit design decision before implementation.

Public account-free crash probe: https://gist.github.com/rami-maalouf/670cc6083729abf9d089d5a938b38755 (intermittent, 1 SIGTRAP / 2 authored-test runs).

Avatar diary sent with explicit approval, receipt `594fc919-b6ac-4b88-8a0d-52c99bc57f93`; no other diaries, command logs or attachments were sent.

### Offline send status (OFF-01, 2027-01-01)

Recoverable SDK errors show **Waiting to Send**. The queue watcher uses the SDK's replay of
unsent transactions across a relaunch and resumes those transactions in place. Deletion pauses
the room before looking up the queued row. The Windows Contract and synthetic app checks passed.
Native send and release checks are pending in [the task list](todo.md#offline-send-status-off-01-2027-01-01).
