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

    /// What says that a bridge serves the room, empty once it left.
    static let bridgeEventTypes = ["m.bridge", "uk.half-shot.bridge"]

    /// Prefer the bridge's own offer to the room-wide fallback, regardless of state order.
    static func offeredChoices(in events: [[String: Any]]) -> [Int]? {
        let bridges = events.filter { bridgeEventTypes.contains($0["type"] as? String ?? "") && ($0["content"] as? [String: Any])?.isEmpty == false }
        var fallback: [Int]?
        for event in events where event["type"] as? String == featuresEventType {
            guard let key = event["state_key"] as? String, let content = event["content"] as? [String: Any],
                  let timers = choices(from: content) else { continue }
            if key.isEmpty {
                fallback = fallback ?? timers
            } else if let sender = event["sender"] as? String,
                      bridges.contains(where: { $0["sender"] as? String == sender && $0["state_key"] as? String == key }) {
                return timers
            }
        }
        return fallback
    }

    static func choices(from content: [String: Any]) -> [Int]? {
        guard let offered = content["disappearing_timer"] as? [String: Any],
              (offered["types"] as? [String] ?? []).contains("after_send") else { return nil }
        let choices = Set((offered["timers"] as? [Any] ?? []).compactMap(milliseconds)).sorted()
        return choices.isEmpty ? nil : choices
    }

    /// A timer as sent: a whole number of milliseconds above zero, or nil. NSNumber alone would
    /// read `true` as 1 and cut 1.7 to 1.
    static func milliseconds(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let timer = Int(exactly: number.doubleValue), timer > 0,
              number.decimalValue == Decimal(timer) else { return nil }
        return timer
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
        // only these types: a large group's whole state holds every member.
        let events = await BridgeInfoServer(session: try savedSession()).state([roomId], types: MessageExpiry.bridgeEventTypes + [Self.expiryFeatures, Self.expiryTimer])
        guard let events = events?[roomId] else { throw URLError(.badServerResponse) }
        guard let choices = MessageExpiry.offeredChoices(in: events) else { return nil }
        let current = events.first { $0["type"] as? String == Self.expiryTimer && $0["state_key"] as? String == "" }?["content"] as? [String: Any]
        let timer = current?["type"] as? String == "after_send" ? (MessageExpiry.milliseconds(current?["timer"]) ?? 0) : 0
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
#endif
