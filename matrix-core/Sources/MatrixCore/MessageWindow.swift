import Foundation

/// A bounded window over a chat's rows (Exact's `native.later` answers cap at 1 MiB, and a chat
/// that pages back through thousands of messages crossed it). Pure: no SDK, so it runs in the
/// offline tests.
///
/// The window trims only the old end, so the newest rows (sends, receipts, arrivals) are never
/// affected. It has hysteresis: it trims only when the rows pass `maxRows` or `maxBytes`, and then
/// down to `trimRatio` of the budget, and it keeps the first row it kept (`newFloor`, which the
/// caller hands back as `floorId`) so the rows that arrive after do not move the window's top until
/// the budget is spent again.
public protocol WindowRow {
    var windowId: String { get }
    /// A conservative guess of what the row costs in the answer's serialized form.
    var windowBytes: Int { get }
}

public enum MessageWindow {
    /// The answer's dictionary for one row is about 660 bytes with its keys before any text; the
    /// base is above that so the guess errs on the large side.
    public static let rowOverhead = 700
    public static let itemOverhead = 48

    /// A row's cost: its fixed overhead, the UTF-8 length of each text it carries, and `items` small
    /// entries (reactions, readers, waveform values) of `itemOverhead` bytes each.
    public static func bytes(texts: [String], items: Int = 0) -> Int {
        rowOverhead + texts.reduce(0) { $0 + $1.utf8.count } + items * itemOverhead
    }

    /// A "New" line older than a capped window's first row has no place in it: nil, so the chat does
    /// not page back to it again (the app shows no line for ""). Kept as it is when nothing is cut.
    public static func firstUnread<Row: WindowRow>(_ id: String?, in rows: [Row], capped: Bool) -> String? {
        guard capped, let id else { return id }
        return rows.contains { $0.windowId == id } ? id : nil
    }

    /// A jump to the row at `target` of `rows` (the shown rows, oldest first), which shows from the row
    /// at `start` (the target and its context). `fits` is false when the bounded answer cannot hold
    /// the target: it is further back than the window keeps, so the jump is "too far back" and moves
    /// nothing. `floorId` is the window's top to use afterwards: the one it has when that already keeps
    /// the target, else the jump's start, so the next answer begins there instead of cutting the
    /// target out.
    public static func jump<Row: WindowRow>(_ rows: [Row], start: Int, target: Int, floorId: String?,
                                            maxRows: Int = 400, maxBytes: Int = 800_000, trimRatio: Double = 0.75)
        -> (fits: Bool, floorId: String?) {
        guard rows.indices.contains(target), rows.indices.contains(start), start <= target else { return (false, floorId) }
        let id = rows[target].windowId
        let now = trim(rows, maxRows: maxRows, maxBytes: maxBytes, trimRatio: trimRatio, floorId: floorId)
        if now.rows.contains(where: { $0.windowId == id }) { return (true, floorId) }
        let from = trim(Array(rows[start...]), maxRows: maxRows, maxBytes: maxBytes, trimRatio: trimRatio)
        guard from.rows.contains(where: { $0.windowId == id }) else { return (false, floorId) }
        return (true, rows[start].windowId)
    }

    /// `rows` oldest first. `floorId` is the id the window began at last time, or nil.
    /// `capped`: older rows than `rows` exist in the input and are left out.
    public static func trim<Row: WindowRow>(_ messages: [Row], maxRows: Int = 400, maxBytes: Int = 800_000,
                                            trimRatio: Double = 0.75, floorId: String? = nil)
        -> (rows: [Row], capped: Bool, newFloor: String?) {
        // a floor that is gone (the timeline reset) starts the window again from the oldest row.
        let start = floorId.flatMap { id in messages.firstIndex { $0.windowId == id } } ?? 0
        var first = start
        var bytes = 0
        for row in messages[start...] { bytes += row.windowBytes }
        let count = messages.count - start
        if count > maxRows || bytes > maxBytes {
            let ratio = min(max(trimRatio, 0), 1)
            let keepRows = max(1, Int(Double(maxRows) * ratio))
            first = max(first, messages.count - keepRows)
            for row in messages[start..<first] { bytes -= row.windowBytes }
            // the bytes too go down to the ratio, so one more row does not trim again.
            let target = Int(Double(maxBytes) * ratio)
            while bytes > target, first < messages.count - 1 {
                bytes -= messages[first].windowBytes
                first += 1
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
