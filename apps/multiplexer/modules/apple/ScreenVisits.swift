import Foundation

/// Which chat each screen shows, each chat's newest load, and whether the chat list has shown.
/// In Swift as each app.ts call may run in a fresh JS realm, where every load looks like a first open.
@MainActor final class ScreenVisits {
    private struct Visit {
        let id: Int, room: String
        /// Native timelines outlive a visit, so its first live load goes to the newest messages.
        var needsLatest = true
    }
    private var visits: [String: Visit] = [:]
    /// Each chat's newest load. Ids are never used again, so an old session's load is never the newest.
    private var newest: [String: Int] = [:]
    private var lastId = 0
    private var inboxShown = false

    /// The screen shows this chat, "" for none. `opening`: it did not show it before.
    func show(_ room: String, on screen: String) -> (visit: Int, opening: Bool) {
        if room.isEmpty {
            visits[screen] = nil
            return (0, false)
        }
        if let visit = visits[screen], visit.room == room { return (visit.id, false) }
        lastId += 1
        visits[screen] = Visit(id: lastId, room: room)
        return (lastId, true)
    }

    /// Whether the chat list opens now: its saved copy shows once a session, then only live answers do.
    func showInbox() -> Bool {
        defer { inboxShown = true }
        return !inboxShown
    }

    /// A live load begins and is now the chat's newest. `latest`: it asks for the newest messages first.
    /// A preview of the chat the thread screen shows keeps the reader's place there.
    func load(_ room: String, on screen: String, visit: Int) -> (load: Int, latest: Bool) {
        lastId += 1
        newest[room] = lastId
        let isShown = isShown(visit, on: screen)
        if isShown, visits[screen]?.needsLatest == false { return (lastId, false) }
        if screen != "thread", visits["thread"]?.room == room {
            if isShown { visits[screen]?.needsLatest = false }
            return (lastId, false)
        }
        return (lastId, true)
    }

    /// Whether an ask goes to the newest messages: a visit does once, however many of its loads ask.
    /// Called with the timeline at hand, so an ask that failed before leaves it to the next load.
    func takeLatest(_ visit: Int?) -> Bool {
        guard let visit, let screen = visits.first(where: { $0.value.id == visit })?.key else { return true }
        defer { visits[screen]?.needsLatest = false }
        return visits[screen]?.needsLatest == true
    }

    func isShown(_ visit: Int, on screen: String) -> Bool { visits[screen]?.id == visit }
    func isNewest(_ load: Int, of room: String) -> Bool { newest[room] == load }
    func showsThread(_ room: String) -> Bool { visits["thread"]?.room == room }

    /// The session ended: the next account's screens open anew.
    func end() {
        visits = [:]
        newest = [:]
        inboxShown = false
    }
}
