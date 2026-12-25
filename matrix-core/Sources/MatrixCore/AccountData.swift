import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

/// The account data only this account sees (its own names, archive and delete marks, reminders,
/// merged chats, frequent emojis, bookmarks, scope settings) is one global event of each type, which
/// a change writes whole. The store is behind the server until the sync catches up: a device just
/// signed in has no event for some seconds (seen 2026-11-03), and one just launched shows its list
/// about 45 s before it has what other devices saved. So a change starts from the server's event.
/// Account data has no compare-and-set: what another device saves between this read and the write,
/// about one round trip, is still replaced.
extension MatrixAccount {
    /// The content a change of `type` starts from: the server's, read now. A failed read throws, so
    /// no change starts from content this device does not know.
    func accountDataForChange(_ type: String) async throws -> String? {
        do {
            return try await accountDataOnServer(type, session: try savedSession())
        } catch let error as URLError where error.code == .userAuthenticationRequired {
            // the token has expired. The sdk refreshes it on a request of its own: this one only reads.
            _ = try? await client.ignoredUsers()
            return try await accountDataOnServer(type, session: try savedSession())
        }
    }

    /// The content a list shows: the store's, else the server's (a new device's store has none yet).
    func accountDataForList(_ type: String) async throws -> String? {
        if let stored = try? await client.accountData(eventType: type) { return stored }
        return try await serverAccountData.content(type) { try await accountDataForChange(type) }
    }
}

/// The server's events a list read while the store had none, each kept a short while: a burst of
/// reads asks the server once.
final class ServerAccountData: @unchecked Sendable {
    /// After this, the server is asked again (another device may have changed the event).
    private static let patience: TimeInterval = 30
    private let lock = NSLock()
    private var fetched: [String: (content: String?, at: Date)] = [:]

    func content(_ type: String, fetch: () async throws -> String?) async throws -> String? {
        if let known = lock.withLock({ fetched[type] }), Date().timeIntervalSince(known.at) < Self.patience { return known.content }
        let content = try await fetch()
        lock.withLock { fetched[type] = (content, Date()) }
        return content
    }
}

/// A global account data event's content on the server (`GET /user/{userId}/account_data/{type}`),
/// as JSON; nil when the account has none. An answer that is not the server's own (a proxy's or a
/// login page's) throws: a change made from it would replace everything saved.
func accountDataOnServer(_ type: String, session: SavedSession) async throws -> String? {
    guard let base = URL(string: session.homeserverUrl) else { throw URLError(.badURL) }
    let url = base.appendingPathComponent("_matrix/client/v3/user").appendingPathComponent(session.userId)
        .appendingPathComponent("account_data").appendingPathComponent(type)
    var request = URLRequest(url: url, timeoutInterval: 10)
    request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
    let (data, response) = try await URLSession.shared.data(for: request)
    let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    switch (response as? HTTPURLResponse)?.statusCode {
    case 200 where answer != nil: return String(decoding: data, as: UTF8.self)
    case 401: throw URLError(.userAuthenticationRequired)
    case 404 where answer?["errcode"] as? String == "M_NOT_FOUND": return nil
    default: throw URLError(.badServerResponse)
    }
}
