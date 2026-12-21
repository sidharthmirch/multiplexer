import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

/// A chat's message expiry (WhatsApp's disappearing messages, B20): how long a message stays
/// after it is sent. The bridge says in the room which timers its network takes
/// (`com.beeper.room_features`, `disappearing_timer`), and keeps the chat's timer in a room
/// state event (`com.beeper.disappearing_timer`); a new one from here goes to the network.
public struct MessageExpiry: Equatable, Sendable {
    static let featuresEventType = "com.beeper.room_features"

    /// In milliseconds; 0 when messages stay.
    public var timer: Int
    /// The timers the network takes, in milliseconds, shortest first.
    public var choices: [Int]

    /// The first usable timer offer in a full room state response. Bridges can use their ID
    /// as the feature event's state key.
    static func offeredChoices(in state: Data) throws -> [Int]? {
        guard let events = try JSONSerialization.jsonObject(with: state) as? [[String: Any]] else { return nil }
        for event in events where event["type"] as? String == featuresEventType {
            if let content = event["content"] as? [String: Any], let timers = choices(from: content) { return timers }
        }
        return nil
    }

    static func choices(from content: [String: Any]) -> [Int]? {
        guard let offered = content["disappearing_timer"] as? [String: Any],
              (offered["types"] as? [String] ?? []).contains("after_send") else { return nil }
        let choices = (offered["timers"] as? [NSNumber] ?? []).map(\.intValue).filter { $0 > 0 }.sorted()
        return choices.isEmpty ? nil : choices
    }
}

/// Why a timer was not set.
public enum MessageExpiryError: Error, Equatable {
    /// The chat's network takes no such timer (or none at all).
    case notOffered
}

#if !MATRIX_CORE_PURE_TESTS
extension MatrixAccount {
    static let expiryFeatures = MessageExpiry.featuresEventType
    static let expiryTimer = "com.beeper.disappearing_timer"

    /// The chat's message expiry; nil when its network has none (a plain Matrix chat, or a
    /// network the bridge gives no timers).
    public func messageExpiry(roomId: String) async throws -> MessageExpiry? {
        let session = try client.session()
        let kind = roomKinds.kind(roomId)
        let choices: [Int]?
        if kind == .direct || kind == .group {
            guard let state = try await roomState(roomId: roomId, session: session) else { return nil }
            choices = try MessageExpiry.offeredChoices(in: state)
        } else {
            // Avoid downloading every membership event in a large unbridged room.
            guard let data = try await roomState(roomId: roomId, type: Self.expiryFeatures, session: session),
                  let content = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            choices = MessageExpiry.choices(from: content)
        }
        guard let choices else { return nil }
        let timerState = try await roomState(roomId: roomId, type: Self.expiryTimer, session: session)
        let current = try timerState.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] }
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

/// Full room state, or one event's content at the empty state key when a type is given.
private func roomState(roomId: String, type: String? = nil, session: Session) async throws -> Data? {
    guard let base = URL(string: session.homeserverUrl) else { throw URLError(.badURL) }
    var url = base.appendingPathComponent("_matrix/client/v3/rooms").appendingPathComponent(roomId)
        .appendingPathComponent("state")
    if let type { url.appendPathComponent(type) }
    var request = URLRequest(url: url, timeoutInterval: 10)
    request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
    let (data, response) = try await URLSession.shared.data(for: request)
    switch (response as? HTTPURLResponse)?.statusCode {
    case 200: return data
    case 404: return nil
    default: throw URLError(.badServerResponse)
    }
}
#endif
