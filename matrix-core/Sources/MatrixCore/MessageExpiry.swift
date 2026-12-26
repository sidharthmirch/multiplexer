import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

/// A chat's message expiry (WhatsApp's disappearing messages, B20): how long a message stays
/// after it is sent. The bridge says in the room which timers its network takes
/// (`com.beeper.room_features`, `disappearing_timer`), and keeps the chat's timer in a room
/// state event (`com.beeper.disappearing_timer`); a new one from here goes to the network.
public struct MessageExpiry: Equatable, Sendable {
    /// In milliseconds; 0 when messages stay.
    public var timer: Int
    /// The timers the network takes, in milliseconds, shortest first.
    public var choices: [Int]

    /// What says that a bridge serves the room; its content is empty once the bridge left.
    static let bridgeTypes = ["m.bridge", "uk.half-shot.bridge"]

    /// The timers offered among a room's state events, shortest first; nil when none can be used. A bridge can keep
    /// its offer under the state key of its own bridge event: that one wins over the offer under the empty key, and
    /// any other one does not count.
    static func choices(in events: [[String: Any]]) -> [Int]? {
        let bridges = events.filter { bridgeTypes.contains($0["type"] as? String ?? "") && ($0["content"] as? [String: Any])?.isEmpty == false }
        var shared: [Int]?
        for event in events where event["type"] as? String == MatrixAccount.expiryFeatures {
            guard let key = event["state_key"] as? String, let sender = event["sender"] as? String,
                  let offered = (event["content"] as? [String: Any])?["disappearing_timer"] as? [String: Any],
                  (offered["types"] as? [String] ?? []).contains("after_send") else { continue }
            let choices = (offered["timers"] as? [NSNumber] ?? []).map(\.intValue).filter { $0 > 0 }.sorted()
            if choices.isEmpty { continue }
            if key.isEmpty {
                shared = choices
            } else if bridges.contains(where: { $0["state_key"] as? String == key && $0["sender"] as? String == sender }) {
                return choices
            }
        }
        return shared
    }
}

/// Why a timer was not set.
public enum MessageExpiryError: Error, Equatable {
    /// The chat's network takes no such timer (or none at all).
    case notOffered
}

extension MatrixAccount {
    static let expiryFeatures = "com.beeper.room_features"
    static let expiryTimer = "com.beeper.disappearing_timer"

    /// The chat's message expiry; nil when its network has none (a plain Matrix chat, or a
    /// network the bridge gives no timers).
    public func messageExpiry(roomId: String) async throws -> MessageExpiry? {
        let events = try await roomState(roomId: roomId, types: MessageExpiry.bridgeTypes + [Self.expiryFeatures, Self.expiryTimer], session: try client.session())
        guard let choices = MessageExpiry.choices(in: events) else { return nil }
        let current = events.first { $0["type"] as? String == Self.expiryTimer && $0["state_key"] as? String == "" }?["content"] as? [String: Any]
        let timer = current?["type"] as? String == "after_send" ? ((current?["timer"] as? NSNumber)?.intValue ?? 0) : 0
        return MessageExpiry(timer: timer, choices: choices)
    }

    /// Sets the chat's message expiry: one of its choices, or 0 to keep messages. The bridge
    /// sets the same timer on the network.
    public func setMessageExpiry(roomId: String, timer: Int, timeout: TimeInterval = 30) async throws {
        if timer != 0 {
            guard let expiry = try await messageExpiry(roomId: roomId), expiry.choices.contains(timer) else {
                throw MessageExpiryError.notOffered
            }
        }
        let content = timer == 0 ? "{}" : "{\"type\":\"after_send\",\"timer\":\(timer)}"
        _ = try await room(roomId, timeout: timeout).sendStateEventRaw(eventType: Self.expiryTimer, stateKey: "", content: content)
    }
}

/// The room's state events of these types, under any state key. Sliding sync gives only these: a large group's whole
/// state holds every member.
private func roomState(roomId: String, types: [String], session: Session) async throws -> [[String: Any]] {
    guard let base = URL(string: session.homeserverUrl) else { throw URLError(.badURL) }
    let url = base.appendingPathComponent("_matrix/client/unstable/org.matrix.simplified_msc3575/sync")
    var request = URLRequest(url: url, timeoutInterval: 10)
    request.httpMethod = "POST"
    request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    // with no position, each request starts its connection again; the name keeps it apart from the sdk's own.
    let room: [String: Any] = ["timeline_limit": 0, "required_state": types.map { [$0, "*"] }]
    request.httpBody = try JSONSerialization.data(withJSONObject: ["conn_id": "mux-message-expiry", "room_subscriptions": [roomId: room]])
    let (data, response) = try await URLSession.shared.data(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200,
          let answer = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let room = (answer["rooms"] as? [String: [String: Any]])?[roomId] else { throw URLError(.badServerResponse) }
    return room["required_state"] as? [[String: Any]] ?? []
}
