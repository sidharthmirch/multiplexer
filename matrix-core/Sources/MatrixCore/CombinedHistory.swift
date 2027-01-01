import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

public struct CombinedHistoryPage: Sendable {
    public let roomId: String
    public let network: String
    public let messages: [Message]
    public let hasOlder: Bool
    public let failed: Bool
}

/// One read-only visit to a linked person's chats. Each source owns its SDK timeline and its cursor
/// independently of the timelines used by ordinary chats, the send queue and read receipts.
public actor CombinedHistory {
    private let account: MatrixAccount
    private let mergeId: String
    private let onChange: @Sendable () -> Void
    private let gate = SendGate()
    private var readers: [String: CombinedHistoryRoom] = [:]
    private var lastRequest = 0
    private var work: Task<[CombinedHistoryPage], Error>?
    private var closed = false

    public init(account: MatrixAccount, mergeId: String, onChange: @escaping @Sendable () -> Void = {}) {
        self.account = account
        self.mergeId = mergeId
        self.onChange = onChange
    }

    public func close() {
        closed = true
        work?.cancel()
        readers.removeAll()
    }

    public func pages(olderRoom: String, request: Int) async throws -> [CombinedHistoryPage] {
        await gate.acquire()
        guard !closed else {
            await gate.release()
            throw CancellationError()
        }
        let older = request > lastRequest ? olderRoom : ""
        lastRequest = max(lastRequest, request)
        let task = Task { try await self.read(olderRoom: older) }
        work = task
        let result = await task.result
        work = nil
        await gate.release()
        guard !closed else { throw CancellationError() }
        return try result.get()
    }

    private func read(olderRoom: String) async throws -> [CombinedHistoryPage] {
        let sources = try await account.combinedHistorySources(mergeId)
        try Task.checkCancellation()
        let eligible = Set(sources.map(\.id))
        readers = readers.filter { eligible.contains($0.key) }
        let account = account
        let onChange = onChange
        // Read a few sources at a time. A failed source keeps its own retry button.
        var pages: [String: CombinedHistoryPage] = [:]
        let cuts = await account.chatMarks().cleared
        for start in stride(from: 0, to: sources.count, by: 3) {
            try Task.checkCancellation()
            await withTaskGroup(of: (CombinedHistoryRoom?, CombinedHistoryPage).self) { group in
                for source in sources[start..<min(start + 3, sources.count)] {
                    let existing = readers[source.id]
                    group.addTask {
                        var reader = existing
                        var failed = false
                        do {
                            if reader == nil {
                                reader = try await account.combinedHistoryRoom(source.id)
                            }
                            try await reader?.load(since: cuts[source.id] ?? 0, older: olderRoom == source.id)
                        } catch {
                            failed = true
                        }
                        reader?.watch(onChange)
                        let page = CombinedHistoryPage(roomId: source.id, network: source.network,
                                                       messages: reader?.messages ?? [], hasOlder: reader?.hasOlder ?? true,
                                                       failed: failed || reader?.pageFailed == true)
                        return (reader, page)
                    }
                }
                for await (reader, page) in group where !closed {
                    readers[page.roomId] = reader
                    pages[page.roomId] = page
                }
            }
        }
        // Account data can change while an older page is on the wire.
        let current = try await account.combinedHistorySources(mergeId)
        try Task.checkCancellation()
        let stillEligible = Set(current.map(\.id))
        readers = readers.filter { stillEligible.contains($0.key) }
        return current.compactMap { pages[$0.id] }
    }
}

extension MatrixAccount {
    func combinedHistoryRoom(_ roomId: String) async throws -> CombinedHistoryRoom {
        try checkLogin()
        try Task.checkCancellation()
        guard let room = try? client.getRoom(roomId: roomId), room.membership() == .joined else {
            throw MatrixCoreError.noRoom(roomId)
        }
        // The pinned SDK's Room.timeline() preserves a held queue. The ordinary chat's openTimeline
        // also runs prepareTimelineQueues(), which can release the account-wide startup hold.
        let timeline = try await room.timeline()
        try Task.checkCancellation()
        let items = TimelineItems(me: (try? client.userId()) ?? "")
        let listener = await timeline.addListener(listener: items)
        return CombinedHistoryRoom(timeline: timeline, items: items, listener: listener)
    }
}

/// Access is serialized by the visit. The SDK listener maintains its own locked items.
final class CombinedHistoryRoom: @unchecked Sendable {
    private static let pageSize = 20
    private let timeline: Timeline
    private let items: TimelineItems
    private let listener: TaskHandle
    private var startAtReset: Int?
    private var firstShown: String?
    private var shownAtReset: Int?
    private(set) var messages: [Message] = []
    private(set) var hasOlder = true
    private(set) var pageFailed = false

    init(timeline: Timeline, items: TimelineItems, listener: TaskHandle) {
        self.timeline = timeline
        self.items = items
        self.listener = listener
    }

    deinit { listener.cancel() }

    func watch(_ changed: @escaping @Sendable () -> Void) { items.onChange = changed }

    func load(since: UInt64, older: Bool) async throws {
        items.since = since
        // Preserve the visibility cutoff even if the following pagination request fails.
        messages.removeAll { $0.timestamp <= since }
        if shownAtReset == nil { await items.settle(quiet: 0.15) }
        var rows = items.rows()
        var events = rows.all.filter { !$0.eventId.isEmpty }
        let anchor = shownAtReset == rows.resets ? firstShown : nil
        let before = anchor.flatMap { id in events.firstIndex { $0.eventId == id } } ?? events.count
        if older { pageFailed = false }
        if (shownAtReset == nil || older) && before < Self.pageSize && startAtReset != rows.resets && !rows.reachesCut {
            try Task.checkCancellation()
            do {
                let atStart = try await timeline.paginateBackwards(numEvents: 50)
                startAtReset = atStart ? rows.resets : nil
                await items.settle(quiet: 0.15)
            } catch {
                pageFailed = true
            }
            rows = items.rows()
            events = rows.all.filter { !$0.eventId.isEmpty }
        }
        try Task.checkCancellation()
        let anchored = shownAtReset == rows.resets ? anchor.flatMap { id in events.firstIndex { $0.eventId == id } } : nil
        let shown = anchored ?? events.count
        let start = older || anchored == nil ? max(0, shown - Self.pageSize) : shown
        firstShown = events.dropFirst(start).first?.eventId
        messages = events.dropFirst(start).compactMap(\.message)
        hasOlder = start > 0 || (startAtReset != rows.resets && !rows.reachesCut)
        shownAtReset = rows.resets
    }
}
