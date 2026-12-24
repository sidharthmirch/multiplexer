import Foundation

/// A bounded window over a chat's rows (Exact's `native.later` answers cap at 1 MiB, and a chat
/// that pages back through thousands of messages crossed it). Pure: no SDK, so it runs in the
/// offline tests.
public protocol WindowRow {
    var windowId: String { get }
    /// A conservative guess of what the row costs in the answer's serialized form.
    var windowBytes: Int { get }
}

public enum MessageWindow {
    public static let rowLimit = 400
    public static let byteLimit = 800_000

    /// The answer's dictionary for one row is about 660 bytes with its keys before any text; the
    /// base is above that so the guess errs on the large side.
    public static let rowOverhead = 700
    public static let itemOverhead = 48

    /// Include JSON escapes in the budget, including encoders that escape slashes.
    public static func bytes(texts: [String], items: Int = 0) -> Int {
        var size = rowOverhead + items * itemOverhead
        for text in texts {
            for byte in text.utf8 {
                switch byte {
                case 8, 9, 10, 12, 13, 34, 47, 92: size += 2
                case 0..<32: size += 6
                default: size += 1
                }
            }
        }
        return size
    }

    /// A "New" line older than a capped window's first row has no place in it: nil, so the chat does
    /// not page back to it again (the app shows no line for ""). Kept as it is when nothing is cut.
    public static func firstUnread<Row: WindowRow>(_ id: String?, in rows: [Row], capped: Bool) -> String? {
        guard capped, let id else { return id }
        return rows.contains { $0.windowId == id } ? id : nil
    }

    /// Live pages remember their floor for hysteresis. History pages pin both ends by id
    /// so prepends and new arrivals cannot shift the slice between requests.
    struct Cursor {
        private(set) var first: String?
        private var last: String?
        var atEnd: Bool { last == nil }

        mutating func page<Row: WindowRow>(_ rows: [Row], atStart: Bool)
            -> (messages: [Row], atStart: Bool, atEnd: Bool) {
            if let last, let start = rows.firstIndex(where: { $0.windowId == first }) {
                let end = rows[start...].firstIndex { $0.windowId == last } ?? (rows.count - 1)
                let messages = slice(rows, start: start, end: end)
                return (messages, atStart && start == 0, atEnd)
            }
            last = nil
            let live = trim(rows, floorId: first)
            first = live.newFloor
            return (live.rows, atStart && !live.capped, true)
        }

        /// Include the previous top when possible. A page of large bodies can fit fewer
        /// than the requested count, so walk backwards to avoid skipping any messages.
        mutating func older<Row: WindowRow>(_ rows: [Row], before top: Int, count: Int) {
            guard top > 0, count > 0 else { return }
            let start = lowerBound(rows, target: top - 1, context: count - 1,
                                   budget: byteLimit - (top < rows.count ? rows[top].windowBytes : 0))
            _ = slice(rows, start: start, end: rows.count - 1)
        }

        /// The same step toward the newest row. The previous bottom stays when it fits, and a
        /// window that reaches the newest row follows live arrivals again.
        mutating func newer<Row: WindowRow>(_ rows: [Row], count: Int) {
            guard count > 0, let bottom = rows.firstIndex(where: { $0.windowId == last }),
                  bottom + 1 < rows.count else { return }
            let end = upperBound(rows, target: bottom + 1, context: count - 1,
                                 budget: byteLimit - rows[bottom].windowBytes)
            let start = lowerBound(rows, target: end, context: rowLimit - 1, budget: byteLimit)
            _ = slice(rows, start: start, end: end)
        }

        mutating func jump<Row: WindowRow>(_ rows: [Row], target: Int, context: Int) {
            guard rows.indices.contains(target) else { return }
            if page(rows, atStart: false).messages.contains(where: { $0.windowId == rows[target].windowId }) { return }
            // Use the requested context if it still fits with the live end.
            let near = lowerBound(rows, target: target, context: context, budget: byteLimit)
            _ = slice(rows, start: near, end: rows.count - 1)
            if !atEnd {
                let centered = lowerBound(rows, target: target, context: rowLimit / 2, budget: byteLimit / 2)
                _ = slice(rows, start: centered, end: rows.count - 1)
            }
        }

        private func lowerBound<Row: WindowRow>(_ rows: [Row], target: Int, context: Int, budget: Int) -> Int {
            var start = target
            var remaining = budget - rows[target].windowBytes
            while start > max(0, target - min(max(0, context), rowLimit - 1)) {
                remaining -= rows[start - 1].windowBytes
                if remaining < 0 { break }
                start -= 1
            }
            return start
        }

        private func upperBound<Row: WindowRow>(_ rows: [Row], target: Int, context: Int, budget: Int) -> Int {
            var end = target
            var remaining = budget - rows[target].windowBytes
            while end < min(rows.count - 1, target + min(max(0, context), rowLimit - 1)) {
                remaining -= rows[end + 1].windowBytes
                if remaining < 0 { break }
                end += 1
            }
            return end
        }

        private mutating func slice<Row: WindowRow>(_ rows: [Row], start: Int, end: Int) -> [Row] {
            var stop = start
            var bytes = rows[start].windowBytes
            while stop < end, stop - start < rowLimit - 1 {
                bytes += rows[stop + 1].windowBytes
                if bytes > byteLimit { break }
                stop += 1
            }
            first = rows[start].windowId
            last = stop == rows.count - 1 ? nil : rows[stop].windowId
            return Array(rows[start...stop])
        }
    }

    /// `rows` oldest first. `floorId` is the id the window began at last time, or nil.
    /// `capped`: older rows than `rows` exist in the input and are left out.
    public static func trim<Row: WindowRow>(_ messages: [Row], maxRows: Int = rowLimit, maxBytes: Int = byteLimit,
                                            trimRatio: Double = 0.75, floorId: String? = nil)
        -> (rows: [Row], capped: Bool, newFloor: String?) {
        // a floor that is gone (the timeline reset) starts the window again from the oldest row.
        let start = floorId.flatMap { id in messages.firstIndex { $0.windowId == id } } ?? 0
        // Scan only the suffix that could fit. Remember the hysteresis boundary in
        // the same pass so returning from deep history never sizes the entire timeline.
        let ratio = min(max(trimRatio, 0), 1)
        let keepRows = max(1, Int(Double(maxRows) * ratio))
        let keepBytes = Int(Double(maxBytes) * ratio)
        var first = start
        var bytes = 0
        var trimmed = messages.count - 1
        for index in messages[start...].indices.reversed() {
            bytes += messages[index].windowBytes
            let count = messages.count - index
            if count <= keepRows && bytes <= keepBytes { trimmed = index }
            if count > maxRows || bytes > maxBytes {
                first = trimmed
                break
            }
        }
        guard first > 0 else { return (messages, false, nil) }
        return (Array(messages[first...]), true, messages[first].windowId)
    }
}

// `Message` links the SDK's bindings; the offline tests use a row of their own.
#if !MATRIX_CORE_PURE_TESTS
extension Message: WindowRow {
    public var windowId: String { id }
    public var windowBytes: Int {
        var texts = [id, presentationId, eventId, sender, senderName, body, senderPicture] + reactions.map(\.key)
        if let reply { texts += [reply.senderName, reply.body, reply.eventId] }
        if let image { texts += [image.thumbnailName, image.fullName] }
        if let file { texts += [file.name, file.mimetype] }
        if let video { texts += [video.posterName, video.fileName, video.mimetype] }
        if let audio { texts += [audio.fileName, audio.mimetype] }
        return MessageWindow.bytes(texts: texts, items: reactions.count + readBy.count + (audio?.waveform.count ?? 0))
            + readBy.reduce(0) { $0 + $1.name.utf8.count + $1.userId.utf8.count }
    }
}
#endif
