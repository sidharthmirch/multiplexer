import { expect, test } from 'bun:test';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

test('the actual service keeps account-scoped destinations on timeout and unavailable-store fallbacks', () => {
  const directory = mkdtempSync(join(tmpdir(), 'mux-notification-service-'));
  const root = resolve(import.meta.dir, '..');
  const source = 'apps/multiplexer/extensions/notifications/NotificationService.swift';
  try {
    const app = join(directory, 'Fixture.app/Contents');
    mkdirSync(join(app, 'MacOS'), { recursive: true });
    writeFileSync(join(app, 'Info.plist'), `<?xml version="1.0"?><plist version="1.0"><dict>
      <key>CFBundleIdentifier</key><string>org.example.notification-fixture</string>
      <key>CFBundleExecutable</key><string>check</string>
      <key>MultiplexerAppGroup</key><string>group.org.example.notification-fixture</string>
      <key>MultiplexerKeychainGroup</key><string>fixture</string>
      <key>MultiplexerSessionService</key><string>fixture</string>
    </dict></plist>`);
    writeFileSync(join(directory, 'NotificationService.swift'), process.env.MUX_NOTIFICATION_BASELINE
      ? Bun.spawnSync(['git', 'show', `${process.env.MUX_NOTIFICATION_BASELINE}:${source}`], { cwd: root }).stdout.toString()
      : readFileSync(join(root, source), 'utf8'));
    writeFileSync(join(directory, 'Fixture.swift'), String.raw`
import Foundation
import UserNotifications
struct SavedSession { var userId = "@test1:example.org"; var deviceId = "device"; var homeserverUrl = "https://127.0.0.1:9443" }
enum StoreLocation { case group, local }
struct StoredSession {
    var session = SavedSession(); var store = "store"; var storeLocation = StoreLocation.local
    var homeserverRevision: UUID?
    func usesSameRoute(as other: StoredSession) -> Bool {
        store == other.store && session.userId == other.session.userId && session.deviceId == other.session.deviceId
            && homeserverRevision == other.homeserverRevision && session.homeserverUrl == other.session.homeserverUrl
    }
}
struct SessionKeychain {
    static var stored: StoredSession? = StoredSession()
    static var locked = false
    init(service: String, accessGroup: String, sharedContainer: URL? = nil) {}
    func read() throws -> StoredSession? {
        if Self.locked { throw MatrixCoreError.keychain(-25308) }
        return Self.stored
    }
    func write(_ value: StoredSession) throws {}
    func save(_ session: SavedSession) throws -> Bool { false }
    func storage(store: String, revision: UUID?) -> SessionStorage { SessionStorage(load: { nil }, save: { _ in }) }
}
struct SessionStorage {
    init(load: @escaping () -> SavedSession?, save: @escaping (SavedSession) -> Void) {}
}
enum MatrixCoreError: Error { case keychain(Int32) }
struct PushContent {
    var isDirect = true; var senderName = "Sender"; var chatName = "Chat"; var body = "Text"
    var roomId = "!room:example.org"; var isNoisy = true; var network = "matrix"; var senderAvatarUrl: String? = nil
    var timestamp: UInt64 = 0
}
enum MatrixPush {
    static func sharedStore(in container: URL, store: String) -> URL { URL(fileURLWithPath: NSTemporaryDirectory()) }
    static func content(session: SavedSession, storeDirectory: URL, roomId: String, eventId: String,
                        sessionStorage: SessionStorage) async throws -> PushContent? {
        routes.append(session.homeserverUrl)
        duringRead()
        return message
    }
    static var routes: [String] = []
    static var duringRead: () -> Void = {}
    static var message: PushContent?
    static var duringAvatar: () async -> Void = {}
    static func senderAvatar(session: SavedSession, url: String?) async -> Data? { await duringAvatar(); return nil }
}
enum CommunicationNotification {
    static var donated = 0, withdrawn = 0
    static var duringDonation: () -> Void = {}
    static func content(_ content: UNNotificationContent, shown: PushContent, avatar: Data?) async -> UNNotificationContent {
        donated += 1; duringDonation(); return content
    }
    static func withdraw() async { withdrawn += 1 }
}
final class Delivery {
    let lock = NSLock(); private var contents: [UNNotificationContent] = []
    func append(_ content: UNNotificationContent) { lock.withLock { contents.append(content) } }
    var values: [UNNotificationContent] { lock.withLock { contents } }
}
@main struct Check {
    // the message is decrypted, then the avatar and the system's donation take their time.
    static func previews() async throws {
        MatrixPush.message = PushContent()
        func signOut() { SessionKeychain.stored = nil }
        func otherAccount() { SessionKeychain.stored = StoredSession(session: SavedSession(userId: "@test2:example.org", deviceId: "next"), store: "next", storeLocation: .group) }
        let cases: [(name: String, avatar: () -> Void, donation: () -> Void, expires: Bool, shown: Bool)] = [
            ("signed in", {}, {}, false, true),
            ("signed in, out of time", {}, {}, true, true),
            ("signed out during the avatar", signOut, {}, false, false),
            ("another account during the avatar", otherAccount, {}, false, false),
            ("signed out, then out of time", signOut, {}, true, false),
            ("signed out during the donation", {}, signOut, false, false),
        ]
        for check in cases {
            SessionKeychain.stored = StoredSession(storeLocation: .group)
            (CommunicationNotification.donated, CommunicationNotification.withdrawn) = (0, 0)
            CommunicationNotification.duringDonation = check.donation
            let service = NotificationService(), delivery = Delivery(), content = UNMutableNotificationContent()
            content.userInfo = ["room_id": "!room:example.org", "event_id": "$event", "unread_count": 3]
            content.sound = .default
            MatrixPush.duringAvatar = {
                check.avatar()
                // hold the avatar until the system gives up on the extension.
                if check.expires { service.serviceExtensionTimeWillExpire() }
            }
            service.didReceive(UNNotificationRequest(identifier: check.name, content: content, trigger: nil), withContentHandler: delivery.append)
            for _ in 0..<100 where delivery.values.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
            try await Task.sleep(nanoseconds: 50_000_000)
            precondition(delivery.values.count == 1, "\(check.name): delivered \(delivery.values.count) times")
            let shown = delivery.values[0]
            if check.shown {
                precondition(shown.body == "Text" && shown.title == "Sender" && shown.badge == 3, "\(check.name): lost the preview")
            } else {
                precondition(shown.body == "New message" && shown.title == "" && shown.subtitle == "", "\(check.name): the preview arrived")
                precondition(shown.badge == nil && shown.sound == nil && shown.interruptionLevel == .passive, "\(check.name): still alerts")
                precondition(shown.userInfo["exact"] == nil && shown.userInfo["network"] == nil, "\(check.name): kept the account's data")
                precondition(CommunicationNotification.donated == CommunicationNotification.withdrawn, "\(check.name): a donation stayed")
            }
        }
    }

    static func main() async throws {
        SessionKeychain.stored = StoredSession(storeLocation: .group)
        MatrixPush.message = PushContent(senderName: "", chatName: "Alex Test")
        let notice = Delivery(), noticeService = NotificationService(), request = UNMutableNotificationContent()
        request.userInfo = ["room_id": "!room:example.org", "event_id": "$notice"]
        noticeService.didReceive(UNNotificationRequest(identifier: "service-notice", content: request, trigger: nil),
                           withContentHandler: notice.append)
        for _ in 0..<100 where notice.values.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        precondition(notice.values.first?.title == "Alex Test", "a direct service notice lost its chat title")
        MatrixPush.routes = []
        MatrixPush.duringRead = {
            SessionKeychain.stored?.session.homeserverUrl = "https://127.0.0.1:9444"
            SessionKeychain.stored?.homeserverRevision = UUID()
            MatrixPush.duringRead = {}
        }
        let movedDelivery = Delivery(), movedService = NotificationService()
        movedService.didReceive(UNNotificationRequest(identifier: "route-changed", content: request, trigger: nil),
                                withContentHandler: movedDelivery.append)
        for _ in 0..<100 where movedDelivery.values.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        precondition(MatrixPush.routes == ["https://127.0.0.1:9443", "https://127.0.0.1:9444"])
        precondition(movedDelivery.values.count == 1 && movedDelivery.values.first?.title == "Alex Test")
        MatrixPush.message = nil
        for expired in [true, false] {
            SessionKeychain.stored = StoredSession()
            let service = NotificationService(), delivery = Delivery(), content = UNMutableNotificationContent()
            content.userInfo = ["room_id": "!room:example.org", "event_id": "$event", "unread_count": 3]
            if !expired { content.userInfo["mux_session"] = NotificationScope.identifier(store: "store") }
            service.didReceive(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil),
                               withContentHandler: delivery.append)
            if expired { service.serviceExtensionTimeWillExpire() }
            for _ in 0..<100 where delivery.values.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
            precondition(delivery.values.count == 1)
            let shown = delivery.values[0]
            precondition(shown.body == "New message" && shown.badge == 3)
            precondition(shown.threadIdentifier == "!room:example.org")
            guard let entry = shown.userInfo["exact"] as? [String: String], let encoded = entry["args"] else {
                preconditionFailure("fallback lost the chat destination")
            }
            let args = try JSONSerialization.jsonObject(with: Data(encoded.utf8)) as! [Any]
            precondition(args[0] as? String == "chat:@test1:example.org:!room:example.org")
            service.serviceExtensionTimeWillExpire()
            try await Task.sleep(nanoseconds: 50_000_000)
            precondition(delivery.values.count == 1, "expiration delivered twice")
        }
        let stale = UNMutableNotificationContent(), staleDelivery = Delivery()
        stale.userInfo = ["room_id": "!room:example.org", "event_id": "$event", "unread_count": 9,
                          "mux_session": "previous-session"]
        let previous = NotificationService()
        previous.didReceive(UNNotificationRequest(identifier: "stale", content: stale, trigger: nil),
                            withContentHandler: staleDelivery.append)
        previous.serviceExtensionTimeWillExpire()
        precondition(staleDelivery.values.count == 1)
        let fallback = staleDelivery.values[0]
        precondition(fallback.userInfo["exact"] == nil, "an old push was assigned to the new account")
        precondition(fallback.badge == nil && fallback.interruptionLevel == .passive)
        SessionKeychain.stored = nil
        let service = NotificationService(), delivery = Delivery(), content = UNMutableNotificationContent()
        content.sound = .default
        content.userInfo = ["room_id": "!room:example.org", "event_id": "$event", "unread_count": 5, "exact": ["navigate": "/unsafe"], "navigate": "/unsafe"]
        service.didReceive(UNNotificationRequest(identifier: "signed-out", content: content, trigger: nil), withContentHandler: delivery.append)
        service.serviceExtensionTimeWillExpire()
        precondition(delivery.values.count == 1)
        precondition(delivery.values[0].userInfo["exact"] == nil && delivery.values[0].userInfo["navigate"] == nil)
        // a sign-out made offline leaves the pusher on the server.
        precondition(delivery.values[0].badge == nil && delivery.values[0].sound == nil
            && delivery.values[0].interruptionLevel == .passive, "a signed-out account's push still alerts")
        // before the first unlock the item cannot be read: the account may well be signed in.
        SessionKeychain.locked = true
        let early = NotificationService(), earlyDelivery = Delivery()
        early.didReceive(UNNotificationRequest(identifier: "locked", content: content, trigger: nil), withContentHandler: earlyDelivery.append)
        early.serviceExtensionTimeWillExpire()
        precondition(earlyDelivery.values[0].badge == 5 && earlyDelivery.values[0].sound != nil, "a locked phone's push went quiet")
        SessionKeychain.locked = false
        try await previews()
        print("service fallback activation passed")
    }
}
`);
    const binary = join(app, 'MacOS/check');
    const compile = Bun.spawnSync(['xcrun', 'swiftc', '-parse-as-library', '-swift-version', '5',
      join(directory, 'NotificationService.swift'), join(directory, 'Fixture.swift'),
      join(root, 'apps/multiplexer/modules/apple/NotificationScope.swift'),
      join(root, 'apps/multiplexer/extensions/notifications/NotificationActivation.swift'),
      join(root, 'apps/multiplexer/extensions/notifications/NotificationAge.swift'), '-o', binary]);
    if (compile.exitCode !== 0) throw new Error(compile.stderr.toString());
    const run = Bun.spawnSync([binary]);
    if (run.exitCode !== 0) throw new Error(run.stderr.toString().split('\n').slice(0, 4).join('\n'));
    expect(run.stdout.toString()).toContain('service fallback activation passed');
  } finally { rmSync(directory, { recursive: true, force: true }); }
}, 60_000);
