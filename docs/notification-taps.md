# Opening a chat from an iPhone notification

Push-capable builds attach a conversation destination in the notification service
extension. A tap uses the app's existing `notificationclick` handler to open that
room, including when it is not yet in the loaded inbox. This applies to development,
ad hoc and distribution builds that retain the packaged extension and push signing.

The extension captures the saved Matrix account before fetching or decrypting the
message. It attaches the destination before saving the initial fallback, so a timeout
or unavailable store can still produce a tappable "New message" banner. Sender-photo
styling preserves the same metadata. The app checks the account again when tapped;
signed-out or different-account notifications do not navigate. A signed-out tap is
not replayed after a later sign-in.

Opening a chat saves the current draft and resets the navigation stack to the inbox
before adding the destination. Chat state is shared across the stack; leaving an old
room underneath the new one would keep displaying the previous conversation.

Opening a conversation removes its delivered remote notifications from Notification
Center, even for an already-read chat. This runs again when live messages replace the
cached view, on returning to the newest messages and when the app becomes active.
Each notification tap starts a new visit, even if that conversation is already open.
Only the selected room of a merged conversation is visible.

The app checks the saved account and store before and after querying Notification
Center. Registration includes an opaque `mux_session` marker derived from the random
store identifier for this sign-in. A matching marker lets the app clear a fallback
push carrying only room and event IDs even if the extension never ran. A conflicting
marker or invalid tap destination disqualifies the push. Older enriched notifications
still match by account and room. Other rooms, accounts and reminders stay untouched.

While the live transcript is visible at its newest message, `ForegroundChat` wraps
the host notification delegate so a late push for that room cannot add a new banner,
sound or list entry. It forwards other alerts and tap responses to the host. Leaving
the screen, scrolling away from the end or focusing a reply restores the host delegate.

`NotificationActivation.swift` is a small adapter to Exact's private activation
format. Rami approved this dependency on 2026-11-14. It supplies the `main` session,
a cross-process identity, and JSON-encoded `notifications.notificationclick`
arguments. Exact owns launch-time queuing and duplicate callback suppression.
Do not replace this with an unscoped `navigate` URL: that bypasses the account check.

## Bridge setup and imported history

The [Synapse filter](../server/README.md#suppressing-bridge-setup-and-imported-history)
runs before the push gateway. Once deployed, it skips bridge setup invitations
and successful chat creation notices for Mux. It keeps bot warnings, login
requests and ordinary messages. It also skips an imported message when the
original timestamp is more than one minute before the verified bridge room
was created. A message that triggered creation can precede the room by a few
seconds. Imports within that minute can still alert. A gateway retry does not
change this decision. The conversation and its history remain available.

On a server without the filter, the iPhone extension can still make a bridged
message over ten minutes old passive and remove earlier passive entries for
that conversation. This fallback depends on reading the message in time.
It can leave an entry in Notification Center. A timeout can still show
“New message”. The app has no notification filtering entitlement.

## Regression checks

On the Mac, set `EXACT2` to the framework checkout used to build the app:

```sh
EXACT2=/path/to/exact bun test scripts/notification-activation.test.ts \
  scripts/notification-service.test.ts scripts/notification-age.test.ts \
  scripts/push-registration.test.ts apps/multiplexer/notification-target.test.ts
uv run server/test_mux_push.py
SIMULATOR=<owned-booted-udid> bun test scripts/communication-notification.test.ts
```

The receiver test compiles Exact's actual `Notify.swift` with the app's adapter.
Its source hash pins the private contract to the validated receiver. When upgrading
Exact, inspect changes to notification delivery and startup, rerun warm and terminated
app taps, then update the hash only after compatibility is established. The service
test compiles the actual extension with controlled session/SDK boundaries and proves
that initial expiration, store failure and signed-out fallbacks preserve their rules.
The receiver fixture also exercises a late foreground push, an unrelated alert and
tap, and restoration of the host delegate after leaving. It covers enriched requests,
raw session-marked fallbacks, stale markers and malformed destinations.

For manual acceptance, install with `scripts/install-ios.ts`, sign in with an approved
test account, and send a message from another test account. Tap a newly delivered
system banner while the app is on Settings, in another chat, and terminated. Confirm
the intended chat opens each time. Also check a fallback banner and an old-account
banner. `simctl push` does not run the service extension; use real sandbox APNs for
the complete delivery path, or clearly distinguish an injected enriched-payload tap
from an actual extension run.

For notification cleanup, deliver two notifications for one conversation and a control
for another. Open the first conversation from the inbox and inspect Notification Center:
both of its notifications should disappear and the control should remain. Repeat by
tapping a newly delivered notification. Include a different-account control and an
already-read conversation, since cleanup must not depend on unread counts. While the
same chat is still open at the newest message, deliver two more notifications.
Neither should appear. Tap another chat's banner to check routing still works.
Background the app and receive an alert for this second chat. Return to the app
without tapping the alert and check that the second chat's entry disappears.

Validated on 2026-11-14 with iOS 26.5 on an owned simulator and approved test users:
real sandbox APNs taps opened the destination from Settings, another conversation,
and a terminated app. An injected enriched fallback opened its room; an injected
different-account banner left the inbox unchanged. The native service fixture
separately verified creation of timeout and unavailable-store fallback metadata.
Physical-device and distribution-channel tap delivery were not rerun for this change.

Cleanup was reproduced and verified separately using injected enriched payloads on
the same simulator. Opening an already-read chat from the inbox, tapping a fresh
banner, and tapping while that same chat was already open removed its sibling
notifications. Other-room and other-account controls remained. The same-chat case
first failed without the visit identity and passed after adding it. Native request
fixtures cover matching, malformed and unscoped metadata; these cleanup checks do
not claim a new real-APNs or physical-device delivery test.

## Limits

Notifications already delivered by an older build retain their old metadata.
If iOS skips the extension or the shared Keychain is unavailable before the first
unlock, the fallback has no tap destination. A current session marker still permits
cleanup after unlock. A raw fallback from before pusher registration acquired the
marker has no trustworthy owner and remains in Notification Center. Taps open a
conversation without scrolling to a historical event.
