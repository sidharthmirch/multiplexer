import Foundation

enum WebPushPairing {
    static let appID = "uk.mirchandani.mux.web"
    static let gateway = "https://push.mirchandani.uk/_matrix/push/v1/notify"

    static func pushkey(from setup: String) -> String? {
        let prefix = "MUXPUSH1:"
        guard setup.hasPrefix(prefix) else { return nil }
        let key = String(setup.dropFirst(prefix.count))
        guard key.utf8.count == 43,
              key.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0)
                  || (48...57).contains($0) || $0 == 45 || $0 == 95 }) else { return nil }
        let base64 = key.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let decoded = Data(base64Encoded: base64 + "="),
              decoded.count == 32, decoded.base64EncodedString() == base64 + "=" else { return nil }
        return key
    }

    static func pusher(_ key: String) -> Pusher {
        Pusher(appId: appID, pushkey: key, url: gateway, appDisplayName: "Mux Web",
               deviceDisplayName: "Home Screen", defaultPayload: "")
    }
}

#if os(iOS)
import UIKit

struct PendingWebPush {
    let ticket = UUID().uuidString
    let store: String
    let pushkey: String
    let clipboardVersion: Int?
}

extension Matrix {
    @MainActor func webPushStatus(userID: String) throws -> [String: Any] {
        guard let stored = try keychain.read(), stored.session.userId == userID else {
            return ["available": false, "state": ""]
        }
        let state = stored.webPusher.map { $0.registered ? "on" : "pending" } ?? "off"
        return ["available": true, "state": state]
    }

    @MainActor private func webPushAccount(_ userID: String) async throws -> (MatrixAccount, StoredSession) {
        let account = try await signedIn()
        let session = try account.savedSession()
        guard try sendsReadReceipts(account), let stored = try keychain.read(),
              userID == session.userId, stored.session.userId == userID,
              stored.session.deviceId == session.deviceId else {
            throw ExactNativeRefusal("The account changed. Open Settings again.")
        }
        return (account, stored)
    }

    @MainActor func prepareWebPush(userID: String) async throws -> [String: String] {
        pendingWebPush = nil
        let (_, stored) = try await webPushAccount(userID)
        let pending: PendingWebPush
        if let entry = stored.webPusher {
            guard !entry.registered else { throw ExactNativeRefusal("Turn off web notifications before pairing again.") }
            pending = PendingWebPush(store: stored.store, pushkey: entry.pushkey, clipboardVersion: nil)
        } else {
            let clipboard = UIPasteboard.general
            let version = clipboard.changeCount
            guard let setup = clipboard.string, let key = WebPushPairing.pushkey(from: setup) else {
                throw ExactNativeRefusal("Copy the setup text from the notification page, then try again.")
            }
            pending = PendingWebPush(store: stored.store, pushkey: key, clipboardVersion: version)
        }
        pendingWebPush = pending
        return ["ticket": pending.ticket, "account": userID, "gateway": WebPushPairing.gateway]
    }

    @MainActor func changeWebPush(userID: String, action: String, ticket: String) async throws {
        if action == "cancel" {
            if pendingWebPush?.ticket == ticket { pendingWebPush = nil }
            return
        }
        let (account, stored) = try await webPushAccount(userID)
        if action == "disable" {
            pendingWebPush = nil
            guard let entry = stored.webPusher else { return }
            try await account.deletePusher(appId: WebPushPairing.appID, pushkey: entry.pushkey)
            try saveWebPusher(nil, ownedBy: stored)
            return
        }
        guard action == "confirm", let pending = pendingWebPush, pending.ticket == ticket,
              pending.store == stored.store, stored.webPusher?.registered != true else {
            throw ExactNativeRefusal("Pairing expired. Open Settings and try again.")
        }
        pendingWebPush = nil
        // Keep the key before sending, so a timeout or termination leaves a removable entry.
        var entry = StoredWebPusher(pushkey: pending.pushkey, registered: false)
        try saveWebPusher(entry, ownedBy: stored)
        if let version = pending.clipboardVersion, UIPasteboard.general.changeCount == version {
            UIPasteboard.general.items = []
        }
        try await account.setPusher(WebPushPairing.pusher(entry.pushkey))
        entry.registered = true
        try saveWebPusher(entry, ownedBy: stored)
    }

    @MainActor private func saveWebPusher(_ entry: StoredWebPusher?, ownedBy stored: StoredSession) throws {
        guard try keychain.update({ current in
            guard current.store == stored.store, current.session.userId == stored.session.userId,
                  current.session.deviceId == stored.session.deviceId else { return false }
            current.webPusher = entry
            return true
        }) else { throw ExactNativeRefusal("The account changed. Open Settings again.") }
    }
}
#endif
