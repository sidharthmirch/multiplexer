import Foundation
#if os(iOS)
import UIKit
#endif

// Exact calls later on the main thread. Chain requests at entry, before a task can
// suspend for APNs or the server. Sign-out also deletes a pusher for this device.
final class PushQueue {
    private var tail: Task<Void, Never>?

    @discardableResult
    func submit(_ op: String?, _ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        switch op {
        case "registerPush", "unregisterPush", "prepareWebPush", "changeWebPush", "signOut", "signIn":
            let previous = tail
            let task = Task { @MainActor in
                await previous?.value
                await work()
            }
            tail = task
            return task
        default:
            return Task { @MainActor in await work() }
        }
    }
}

// bare exact agent hosts have no packaging metadata; keep their established session service.
enum IOSPushConfiguration {
    static let legacyBundle = "com.ramimaalouf.multiplexer"
    static var bundleId: String { Bundle.main.bundleIdentifier ?? legacyBundle }
    static var appGroup: String { Bundle.main.object(forInfoDictionaryKey: "MultiplexerAppGroup") as? String ?? "group.\(bundleId)" }
    static var pushGateway: String {
        Bundle.main.object(forInfoDictionaryKey: "MultiplexerPushGateway") as? String
            ?? "https://sygnal.ramimaalouf.com/_matrix/push/v1/notify"
    }
    static func sessionService(agent: Bool) -> String {
        let configured = Bundle.main.object(forInfoDictionaryKey: "MultiplexerSessionService") as? String
        let service = configured ?? "\(agent ? legacyBundle : bundleId).session"
        return service + (agent ? ".agent" : "")
    }
    static func pusherAppId(development: Bool) -> String {
        "\(bundleId).ios" + (development ? ".dev" : "")
    }
}

/// Push (Phase 3): the phone's APNs token, given to the server as a pusher (MatrixCore's
/// Push.swift), so a new message reaches the notification extension
/// (`extensions/notifications/`). Exact has no push registration yet (LLP 1133.004 §9), so the
/// token's callbacks are added to its app delegate at run time.
extension Matrix {
    /// Where our server sends each push: the push gateway (Sygnal), at the one path Synapse allows.
    static var pushGateway: String { IOSPushConfiguration.pushGateway }

    /// Asks iOS for the push token, then sets the account's pusher; a new token replaces the
    /// pusher of the old one. False when there is nothing to register: a drive on an account
    /// that is not a test user (AGENTS.md, the safety rule), or no token (no `aps-environment`
    /// in the app's signature, as before P3.0's profiles).
    @MainActor func registerPush() async throws -> Bool {
        let account = try await signedIn()
        guard try sendsReadReceipts(account) else { return false }
        #if os(iOS)
        let session = try account.savedSession()
        guard let owner = try keychain.read(), owner.session.userId == session.userId,
              owner.session.deviceId == session.deviceId else { return false }
        let token: Data
        do {
            token = try await PushToken.request()
        } catch {
            moduleLog("matrix: no push token: \(error.localizedDescription)")
            return false
        }
        guard let stored = try keychain.read(), stored.store == owner.store,
              stored.session.deviceId == owner.session.deviceId else { return false }
        var pusher = Pusher(appId: PushToken.appId, pushkey: Pusher.pushkey(apnsToken: token), url: Self.pushGateway,
                            appDisplayName: "Mux", deviceDisplayName: context.agent ? "Mux test" : "Mux")
        // the gateway includes this even when ios skips the notification extension.
        guard var payload = try JSONSerialization.jsonObject(with: Data(pusher.defaultPayload.utf8)) as? [String: Any]
        else { return false }
        payload["mux_session"] = NotificationScope.identifier(store: stored.store)
        pusher.defaultPayload = String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
        // keep the old route until the replacement is accepted. a failed set stays retryable.
        try await account.setPusher(pusher)
        // sign out, another sign-in or an sdk token refresh can run while the network waits.
        // merge metadata into the current session instead of writing an old access token back.
        guard try keychain.update({ current in
            guard current.store == stored.store, current.session.deviceId == stored.session.deviceId else { return false }
            current.pushkey = pusher.pushkey
            current.pusherAppId = pusher.appId
            return true
        }) else { return false }
        if let oldKey = stored.pushkey, let oldApp = stored.pusherAppId,
           oldKey != pusher.pushkey || oldApp != pusher.appId {
            try? await account.deletePusher(appId: oldApp, pushkey: oldKey)
        }
        moduleLog("matrix: pusher set for \(pusher.appId)")
        return true
        #else
        // the mac app shows local notifications from its own sync while it runs: no apns pusher.
        return false
        #endif
    }

    /// Stops the server pushing to this device, before Sign Out forgets the session.
    @MainActor func deletePusher(_ account: MatrixAccount, _ stored: StoredSession?) async {
        guard let pushkey = stored?.pushkey, let appId = stored?.pusherAppId else { return }
        do {
            try await account.deletePusher(appId: appId, pushkey: pushkey)
        } catch {
            // the server also drops a device's pushers when the device signs out.
            moduleLog("matrix: the pusher stays until the server forgets the device: \(error.localizedDescription)")
        }
    }

    /// Permission left `granted` (turned off in the iPhone's Settings): drop this device's
    /// pusher and forget its stored key so a later Allow can register cleanly.
    @MainActor func unregisterPush() async throws {
        guard let stored = try keychain.read() else { return }
        guard let pushkey = stored.pushkey, let appId = stored.pusherAppId else { return }
        let account = try await signedIn()
        let session = try account.savedSession()
        guard session.userId == stored.session.userId, session.deviceId == stored.session.deviceId else { return }
        // propagate failure so the view retries disabling instead of forgetting a live pusher.
        try await account.deletePusher(appId: appId, pushkey: pushkey)
        guard try keychain.update({ current in
            guard current.store == stored.store, current.session.deviceId == stored.session.deviceId else { return false }
            current.pushkey = nil
            current.pusherAppId = nil
            return true
        }) else { return }
        moduleLog("matrix: pusher cleared after notifications left granted")
    }
}

#if os(iOS)
/// The APNs token: iOS hands it to the app delegate, which is Exact's, so its two callbacks are
/// added to the delegate's class the first time (`class_addMethod`). A delegate that already has
/// them (a later Exact) keeps its own, and the token does not come here: that is logged.
@MainActor enum PushToken {
    private static var waiting: [UUID: CheckedContinuation<Data, Error>] = [:]
    private static var installed = false

    /// The gateway's name for this app and its APNs environment (Sygnal's config, P3.3).
    static var appId: String { IOSPushConfiguration.pusherAppId(development: isDevelopment) }

    /// APNs' sandbox: the Simulator, and a build whose profile says `aps-environment development`.
    /// An App Store or TestFlight build has no embedded profile and pushes in production.
    static var isDevelopment: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return false }
        // the profile is a signed message whose plist is in clear text.
        let text = String(decoding: data, as: UTF8.self)
        return text.range(of: "<key>aps-environment</key>\\s*<string>development</string>", options: .regularExpression) != nil
        #endif
    }

    static func request(timeout: TimeInterval = 20) async throws -> Data {
        install()
        let id = UUID()
        return try await withCheckedThrowingContinuation { continuation in
            waiting[id] = continuation
            UIApplication.shared.registerForRemoteNotifications()
            // this request's own deadline: a later request keeps its own.
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                waiting.removeValue(forKey: id)?.resume(throwing: URLError(.timedOut))
            }
        }
    }

    /// iOS answers every request at once: each one waiting gets the token or the error.
    private static func deliver(_ result: Result<Data, Error>) {
        let all = waiting.values
        waiting = [:]
        for continuation in all { continuation.resume(with: result) }
    }

    private static func install() {
        guard !installed, let delegate = UIApplication.shared.delegate, let type = object_getClass(delegate) else { return }
        installed = true
        let registered: @convention(block) (AnyObject, UIApplication, Data) -> Void = { _, _, token in
            MainActor.assumeIsolated { deliver(.success(token)) }
        }
        let failed: @convention(block) (AnyObject, UIApplication, NSError) -> Void = { _, _, error in
            MainActor.assumeIsolated { deliver(.failure(error)) }
        }
        let added = [
            class_addMethod(type, #selector(UIApplicationDelegate.application(_:didRegisterForRemoteNotificationsWithDeviceToken:)),
                            imp_implementationWithBlock(registered), "v@:@@"),
            class_addMethod(type, #selector(UIApplicationDelegate.application(_:didFailToRegisterForRemoteNotificationsWithError:)),
                            imp_implementationWithBlock(failed), "v@:@@"),
        ]
        if added.contains(false) { moduleLog("matrix: the app delegate has its own push token callbacks; the token will not come here") }
    }
}
#endif
