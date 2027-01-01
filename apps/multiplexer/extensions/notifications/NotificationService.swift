import Foundation
import UserNotifications

/// The notification service extension. A push from our gateway carries only a room and an event
/// id (`event_id_only`), with "New message" as its alert; this reads the message with MatrixCore
/// (compiled into this extension with the sdk, as in the app) and shows the chat, the sender and
/// the text. When it cannot (no session, the store not shared, the phone not unlocked since it
/// started, an error, the time running out), "New message" shows: never an empty or raw payload.
///
/// `scripts/add-notification-extension.sh` builds it into the app's `PlugIns/`, with its Info.plist
/// naming the App Group (`MultiplexerAppGroup`), the app's Keychain group
/// (`MultiplexerKeychainGroup`) and the session's Keychain service (`MultiplexerSessionService`).
@objc(NotificationService)
final class NotificationService: UNNotificationServiceExtension {
    private let lock = NSLock()
    private var handler: ((UNNotificationContent) -> Void)?
    private var fallback: UNNotificationContent?
    /// Is the account this push was read for still the one signed in? And what shows when it is not.
    private var stillSignedIn: () -> Bool = { true }
    private var withheld: UNNotificationContent?
    private var work: Task<Void, Never>?
    private let started = Date()

    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        let content = (request.content.mutableCopy() as? UNMutableNotificationContent) ?? UNMutableNotificationContent()
        let info = request.content.userInfo
        if content.body.isEmpty { content.body = "New message" }
        // the gateway sends the server's count of unread chats with each push.
        if let count = (info["unread_count"] as? NSNumber)?.intValue { content.badge = NSNumber(value: count) }
        let roomId = info["room_id"] as? String ?? "", eventId = info["event_id"] as? String ?? ""
        // capture identity before sdk work so offline and expired banners can still open their chat.
        let session: (container: URL?, keychain: SessionKeychain, stored: StoredSession)?
        var signedOut = false
        do { session = try Self.readSession() } catch {
            session = nil
            if case ExtensionProblem.signedOut = error { signedOut = true }
        }
        // a push can outlive sign-out: in flight, or from a pusher an offline sign-out left. never attribute it
        // to the next account, even when both accounts belong to the same room, and never alert for it.
        let marker = info["mux_session"]
        if signedOut || session.map({ marker != nil && marker as? String != NotificationScope.identifier(store: $0.stored.store) }) == true {
            Self.hush(content, info)
            contentHandler(content)
            return
        }
        content.userInfo = NotificationActivation.userInfo(info, userId: session?.stored.session.userId)
        // one chat's notifications group together.
        if !roomId.isEmpty { content.threadIdentifier = roomId }
        lock.withLock {
            handler = contentHandler
            fallback = content.copy() as? UNNotificationContent
            // sign-out, or another account, can happen during any wait below.
            if let session {
                let (keychain, read) = (session.keychain, session.stored)
                stillSignedIn = {
                    guard let now = try? keychain.read() else { return false }
                    return now.store == read.store && now.session.userId == read.session.userId && now.session.deviceId == read.session.deviceId
                }
                let generic = UNMutableNotificationContent()
                Self.hush(generic, info)
                withheld = generic
            }
        }
        guard !roomId.isEmpty, !eventId.isEmpty else {
            finish(content, outcome: "no room or event id")
            return
        }
        work = Task {
            do {
                guard let session else { throw ExtensionProblem.signedOut }
                guard let fetched = try await Self.read(session, roomId: roomId, eventId: eventId) else {
                    finish(content, outcome: "nothing to show")
                    return
                }
                let shown = fetched.content
                Self.fill(content, with: shown)
                // an old message a bridge filled in is not news: quiet, and one entry for its chat.
                if NotificationAge.isHistory(sentAt: shown.timestamp, network: shown.network, now: Date()) {
                    NotificationAge.quiet(content, userId: session.stored.session.userId)
                    lock.withLock { fallback = content.copy() as? UNNotificationContent }
                    await NotificationAge.removeEarlier(roomId: roomId, userId: session.stored.session.userId)
                    finish(content, outcome: "shown quiet, an old message")
                    return
                }
                // A channel post has no person to donate as a communication intent.
                if shown.senderName.isEmpty {
                    finish(content, outcome: "shown without sender")
                    return
                }
                // text is already ready if the optional image or system intent takes too long.
                lock.withLock { fallback = content.copy() as? UNNotificationContent }
                let avatar = await MatrixPush.senderAvatar(session: fetched.session, url: shown.senderAvatarUrl)
                guard !Task.isCancelled else { return }
                // nothing of a signed-out account is donated to the system.
                guard stillSignedIn() else {
                    finish(content, outcome: "signed out")
                    return
                }
                let communication = await CommunicationNotification.content(content, shown: shown, avatar: avatar)
                if !stillSignedIn() { await CommunicationNotification.withdraw() }
                finish(communication, outcome: avatar == nil ? "shown, no avatar" : "shown, avatar fetched")
            } catch {
                finish(content, outcome: "failed: \(Self.describe(error))")
            }
        }
    }

    override func serviceExtensionTimeWillExpire() {
        work?.cancel()
        if let fallback = lock.withLock({ fallback }) { finish(fallback, outcome: "out of time") }
    }

    /// Hands the content to the system once, and logs the push's outcome in the App Group.
    private func finish(_ content: UNNotificationContent, outcome: String) {
        guard let handler = lock.withLock({ () -> ((UNNotificationContent) -> Void)? in
            defer { self.handler = nil }
            return self.handler
        }) else { return }
        // checked here, so that every way out has it: done, failed and out of time.
        let (signedIn, generic) = lock.withLock { (stillSignedIn, withheld) }
        let current = signedIn()
        handler(current ? content : generic ?? UNMutableNotificationContent())
        Self.log("\(current ? outcome : "withheld, signed out") in \(Int(Date().timeIntervalSince(started) * 1000)) ms, peak \(Self.memoryMB()) MB")
    }

    /// A push for an account that is not signed in: nothing of it, no alert and no count.
    private static func hush(_ content: UNMutableNotificationContent, _ info: [AnyHashable: Any]) {
        content.title = ""
        content.subtitle = ""
        content.body = "New message"
        content.threadIdentifier = ""
        content.userInfo = NotificationActivation.userInfo(info, userId: nil)
        content.badge = nil
        content.sound = nil
        content.interruptionLevel = .passive
    }

    /// The session from the app's Keychain item, the store from the App Group, then the message.
    private static func readSession() throws -> (container: URL?, keychain: SessionKeychain, stored: StoredSession) {
        let bundle = Bundle.main
        guard let group = bundle.object(forInfoDictionaryKey: "MultiplexerAppGroup") as? String,
              let keychainGroup = bundle.object(forInfoDictionaryKey: "MultiplexerKeychainGroup") as? String,
              let service = bundle.object(forInfoDictionaryKey: "MultiplexerSessionService") as? String else {
            throw ExtensionProblem.notConfigured
        }
        let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        // the item is readable after the phone's first unlock; before, this throws.
        let keychain = SessionKeychain(service: service, accessGroup: keychainGroup, sharedContainer: container)
        guard let stored = try keychain.read() else { throw ExtensionProblem.signedOut }
        return (container, keychain, stored)
    }

    private static func read(_ source: (container: URL?, keychain: SessionKeychain, stored: StoredSession),
                             roomId: String, eventId: String) async throws -> (content: PushContent, session: SavedSession)? {
        let (container, keychain, original) = source
        // the app publishes this only after the complete store has moved successfully.
        guard original.storeLocation == .group else { throw ExtensionProblem.storeNotShared }
        guard let container else { throw ExtensionProblem.noAppGroup }
        let store = MatrixPush.sharedStore(in: container, store: original.store)
        guard FileManager.default.fileExists(atPath: store.path) else { throw ExtensionProblem.storeNotShared }
        // Read the published route before opening an SDK client. A push that overlaps a move
        // can retry once with a new client. The old client's token callback is bound to its route.
        for _ in 0..<2 {
            try Task.checkCancellation()
            guard let stored = try keychain.read(), stored.store == original.store,
                  stored.session.userId == original.session.userId, stored.session.deviceId == original.session.deviceId else { return nil }
            let storage = keychain.storage(store: stored.store, revision: stored.homeserverRevision)
            let outcome: Result<PushContent?, Error>
            do {
                outcome = .success(try await MatrixPush.content(session: stored.session, storeDirectory: store, roomId: roomId,
                                                                eventId: eventId, sessionStorage: storage))
            } catch { outcome = .failure(error) }
            guard let current = try keychain.read() else { return nil }
            guard current.usesSameRoute(as: stored) else { continue }
            return try outcome.get().map { ($0, current.session) }
        }
        return nil
    }

    /// A chat with one person shows that person as the title; a group shows its name, and the
    /// sender under it.
    private static func fill(_ content: UNMutableNotificationContent, with shown: PushContent) {
        if shown.isDirect {
            content.title = shown.senderName.isEmpty ? shown.chatName : shown.senderName
        } else {
            content.title = shown.chatName
            content.subtitle = shown.senderName
        }
        content.body = shown.body
        content.threadIdentifier = shown.roomId
        if shown.isNoisy { content.sound = .default }
        content.userInfo["network"] = shown.network
    }

    /// One line per push in `<App Group>/notifications.log`: never a message, a name or an id.
    private static func log(_ line: String) {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "MultiplexerAppGroup") as? String,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return }
        let file = container.appendingPathComponent("notifications.log")
        let stamp = ISO8601DateFormatter().string(from: Date())
        let data = Data("\(stamp) \(line)\n".utf8)
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: file)
        }
    }

    /// The process's peak memory footprint, in MB (what iOS's extension limit counts).
    private static func memoryMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.ledger_phys_footprint_peak / 1_048_576) : -1
    }

    /// The error's kind for the log, without its text (which can carry an id).
    private static func describe(_ error: Error) -> String {
        if let problem = error as? ExtensionProblem { return "\(problem)" }
        if case MatrixCoreError.keychain(let status) = error { return "keychain \(status)" }
        return String(describing: type(of: error))
    }
}

private enum ExtensionProblem: Error {
    case notConfigured, signedOut, noAppGroup, storeNotShared
}
