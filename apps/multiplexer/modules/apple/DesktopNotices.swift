import Foundation

/// What the Mac's notifications have seen; in Swift as each app.ts call may run in a fresh JS realm.
/// Exact calls it on the main thread, so each answer is one step.
final class DesktopNotices {
    private var userId = ""
    private var settings = ""
    private var revision = 0, delivery = 0
    private var startedAt = 0.0
    private var seen: [String: (time: Double, mentions: Int)] = [:]

    /// A new ask begins, which makes the older ones stale; other settings, or another account, also stop
    /// the notifications an older ask is still showing. No account forgets what was seen.
    func begin(userId: String, enabled: Bool, granted: Bool) -> [String: Any] {
        revision += 1
        let settings = "\(enabled) \(granted) \(userId)"
        if settings != self.settings {
            self.settings = settings
            delivery += 1
        }
        if userId.isEmpty {
            self.userId = ""
            seen = [:]
        }
        return current
    }

    var current: [String: Any] { ["revision": revision, "delivery": delivery] }

    /// Returns what was seen of each room, in snapshot order, and marks it seen. `startup`: all are old.
    /// Marks keep their highest time when a room disappears or an older snapshot arrives late.
    func see(userId: String, now: Double, rooms: [[String: Any]]) -> [String: Any] {
        let startup = userId != self.userId
        if startup {
            self.userId = userId
            startedAt = now
            seen = [:]
        }
        let before: [[String: Any]] = rooms.map { room in
            let id = room["id"] as? String ?? "", time = (room["time"] as? NSNumber)?.doubleValue ?? 0
            let previous = seen[id] ?? (0, 0)
            seen[id] = (max(previous.time, time), (room["mentions"] as? NSNumber)?.intValue ?? 0)
            return ["time": max(startedAt, previous.time), "mentions": previous.mentions]
        }
        return ["startup": startup, "rooms": before]
    }
}
