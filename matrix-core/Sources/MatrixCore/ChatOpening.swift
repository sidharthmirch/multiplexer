import Foundation

/// What a chat shows as it opens (R04): its messages at once, from what this device has kept of
/// it, and whether more is still on its way (`settling`): the rest of its first screen, or a page
/// back to a "New" line further back than it shows. The chat hears when that is in
/// (`MatrixChange.room`) and asks again.
public struct ChatOpening: Sendable {
    public var messages: [Message]
    /// The first unread message's id ("New" line), nil for none or not known yet.
    public var firstUnread: String?
    public var atStart: Bool
    public var settling: Bool
    /// Edit and delete time windows (seconds) from `com.beeper.room_features`, nil until known.
    public var limits: RoomLimits? = nil
    /// False while anchored in history, with newer messages outside the page.
    public var atEnd: Bool = true
    /// An edit in this chat the server refused, to tell the person of; nil for none.
    public var refusedEdit: RefusedEdit? = nil
}

extension MatrixAccount {
    /// The chat's messages for its screen. The first time on this device's session it answers as
    /// soon as the timeline has a message (`early`); a chat already open answers from it, with its "New"
    /// line (paging back to it once when it is older than what the chat shows).
    /// `early`: the caller shows older messages of its own (a kept copy) in front of an answer that
    /// still fills. Without them it passes false, and the answer waits for the full first screen: a
    /// new device's first diff holds only the newest message, which showed alone, then jumped up.
    public func opening(roomId: String, limit: Int, early: Bool = true, timeout: TimeInterval = 30) async throws -> ChatOpening {
        // a kept kind or edit window can be old: read it again on this session's first opening.
        let kind = roomKinds.kind(roomId)
        let iMessageBot = roomKinds.iMessageBot(roomId)
        let receiver = roomKinds.receiver(roomId)
        roomKinds.ask([roomId], limits: [roomId], refresh: true,
                      fetch: { [weak self] id in await self?.openingFeatures(roomId: id) },
                      done: { [weak self] in
                          // the layout follows the row's kind: the list reads it again when it changes.
                          if self?.roomKinds.kind(roomId) != kind || self?.roomKinds.iMessageBot(roomId) != iMessageBot
                              || self?.roomKinds.receiver(roomId) != receiver {
                              self?.notify(.rooms)
                          }
                          self?.notify(.room(roomId))
                      })
        let live = try await liveTimeline(roomId, limit: limit, timeout: timeout)
        // a timeline reset (a sync with a gap, as a new device's first sync or a return after a long
        // time away has) leaves only the newest messages: the chat fills its first screen again.
        live.startFill(to: limit) { [weak self] in self?.notify(.room(roomId)) }
        if !early { await live.waitForFill() }
        if live.isFilling {
            let firstUnread = try? await firstUnread(roomId: roomId, pageBack: false, timeout: timeout)
            let now = await pageNow(live, roomId: roomId, limit: limit, windowed: true)
            return ChatOpening(messages: now.messages, firstUnread: MessageWindow.firstUnread(firstUnread, in: now.messages),
                               atStart: false, settling: true, limits: roomKinds.limits(roomId), atEnd: now.atEnd,
                               refusedEdit: live.items.refusedEdit)
        }
        // first, as it may page the chat back to it: the messages then hold it.
        let firstUnread = try? await firstUnread(roomId: roomId, timeout: timeout)
        await live.waitForFill()
        let page = await pageNow(live, roomId: roomId, limit: limit, windowed: true)
        return ChatOpening(messages: page.messages, firstUnread: MessageWindow.firstUnread(firstUnread, in: page.messages),
                           atStart: page.atStart, settling: false, limits: roomKinds.limits(roomId), atEnd: page.atEnd,
                           refusedEdit: live.items.refusedEdit)
    }
}
