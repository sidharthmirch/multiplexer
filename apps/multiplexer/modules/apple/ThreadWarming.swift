import Foundation

/// Gets the chats at the top of the list ready before their first open, one at a time. It lives here
/// because each app.ts call may run in a fresh JS realm. Its timelines are bounded by the list: one that
/// only warming opened closes once its chat leaves the list; one a screen or an action used stays open.
@MainActor final class ThreadWarming {
    struct Source {
        /// This device keeps a copy of the chat's first screen.
        var isKept: (String) async -> Bool
        var isOpen: (String) -> Bool
        /// Opens the chat's timeline; its first screen to keep, or nil for none (unread, unfinished).
        var load: (String) async throws -> String?
        var keep: (String, String) -> Void
        var close: (String) -> Void
    }

    private var run = 0
    /// The screens' asks under way, by chat.
    private var asks: [String: Int] = [:]
    /// The chats warming waits for; false once anything else used the chat meanwhile.
    private var loading: [String: Bool] = [:]
    /// The open timelines that only warming has used.
    private var opened: Set<String> = []
    private var session = 0

    /// A newer list, also an empty one (the list left the screen), stops the older run after its chat.
    func warm(_ rooms: [String], from source: () async throws -> Source) async throws {
        run += 1
        let run = run, session = session
        guard !rooms.isEmpty else { return }
        let source = try await source()
        guard run == self.run else { return }
        for room in opened.subtracting(rooms) {
            opened.remove(room)
            source.close(room)
        }
        for room in rooms {
            let kept = await source.isKept(room)
            guard run == self.run else { return }
            if kept || source.isOpen(room) || loading[room] != nil || asks[room] != nil { continue }
            loading[room] = true
            // offline, or refused: the next list tries it again.
            let text = try? await source.load(room)
            guard session == self.session else { return }
            // a chat used meanwhile has a newer answer of its own, and keeps its timeline.
            if loading.removeValue(forKey: room) == true {
                if source.isOpen(room) { opened.insert(room) }
                if let text { source.keep(room, text) }
            }
            guard run == self.run else { return }
        }
    }

    /// Anything but warming uses the chat: its timeline is no longer warming's to close.
    func use(_ room: String) {
        opened.remove(room)
        if loading[room] != nil { loading[room] = false }
    }

    /// A screen waits for the chat's messages: warming leaves it alone until `answered`.
    func asked(_ room: String) { asks[room, default: 0] += 1 }
    func answered(_ room: String) { asks[room] = asks[room].flatMap { $0 > 1 ? $0 - 1 : nil } }

    /// The session ended: nothing under way is kept.
    func end() {
        run += 1
        session += 1
        loading = [:]
        opened = []
    }
}
