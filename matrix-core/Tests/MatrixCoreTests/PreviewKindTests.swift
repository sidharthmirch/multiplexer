@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// RoomSummary.lastKind and lastSenderPicture, from sdk values built by hand: no server or account.
final class PreviewKindTests: XCTestCase {
    private func message(_ type: MessageType, body: String = "") -> TimelineItemContent {
        msgLike(.message(content: MessageContent(msgType: type, body: body, isEdited: false, mentions: nil)))
    }

    private func msgLike(_ kind: MsgLikeKind) -> TimelineItemContent {
        .msgLike(content: MsgLikeContent(kind: kind, inReplyTo: nil, threadRoot: nil, threadSummary: nil))
    }

    private let source = try! MediaSource.fromUrl(url: "mxc://s/file")
    private var image: MessageType {
        .image(content: ImageMessageContent(filename: "a.jpg", caption: nil, formattedCaption: nil, source: source, info: nil))
    }
    private var video: MessageType {
        .video(content: VideoMessageContent(filename: "a.mp4", caption: nil, formattedCaption: nil, source: source, info: nil))
    }
    private var file: MessageType {
        .file(content: FileMessageContent(filename: "a.pdf", caption: nil, formattedCaption: nil, source: source, info: nil))
    }
    private func audio(voice: Bool) -> MessageType {
        .audio(content: AudioMessageContent(filename: "a.ogg", caption: nil, formattedCaption: nil, source: source, info: nil,
                                            audio: nil, voice: voice ? UnstableVoiceContent() : nil))
    }

    private func ready(_ name: String, _ picture: String?) -> ProfileDetails {
        .ready(displayName: name, displayNameAmbiguous: false, avatarUrl: picture, status: nil, call: nil)
    }

    private func kind(_ content: TimelineItemContent) -> String { previewKind(for: content) }

    func testEveryMediaTypeHasItsKind() {
        XCTAssertEqual(kind(message(image)), "photo")
        XCTAssertEqual(kind(message(.gallery(content: GalleryMessageContent(body: "", formatted: nil, itemtypes: [])))), "photo")
        XCTAssertEqual(kind(message(video)), "video")
        XCTAssertEqual(kind(message(audio(voice: true))), "voice")
        XCTAssertEqual(kind(message(audio(voice: false))), "audio")
        XCTAssertEqual(kind(message(file)), "file")
        XCTAssertEqual(kind(message(.location(content: LocationContent(body: "", geoUri: "geo:0,0", description: nil, zoomLevel: nil, asset: .pin)))), "location")
        XCTAssertEqual(kind(msgLike(.sticker(body: "", info: ImageInfo(height: nil, width: nil, mimetype: nil, size: nil, thumbnailInfo: nil,
                                                                       thumbnailSource: nil, blurhash: nil, isAnimated: nil), source: source))), "sticker")
        XCTAssertEqual(kind(msgLike(.poll(question: "Lunch?", kind: .disclosed, maxSelections: 1, answers: [], votes: [:],
                                          endTime: nil, hasBeenEdited: false))), "poll")
        XCTAssertEqual(kind(msgLike(.liveLocation(content: LiveLocationContent(isLive: true, ts: 0, description: nil, timeoutMs: 0,
                                                                              assetType: .sender, locations: [])))), "location")
    }

    func testTextAndEventsWithNoKindAreEmpty() {
        let text: [MessageType] = [.text(content: TextMessageContent(body: "hi", formatted: nil)),
                                   .notice(content: NoticeMessageContent(body: "n", formatted: nil)),
                                   .emote(content: EmoteMessageContent(body: "e", formatted: nil)),
                                   .other(msgtype: "m.custom", body: "x")]
        for type in text { XCTAssertEqual(kind(message(type)), "") }
        let others: [MsgLikeKind] = [.redacted, .unableToDecrypt(msg: .unknown), .other(eventType: .callInvite)]
        for like in others { XCTAssertEqual(kind(msgLike(like)), "") }
        XCTAssertEqual(kind(.roomMembership(userId: "@a:s", userDisplayName: nil, change: nil, reason: nil)), "")
        XCTAssertEqual(kind(.failedToParseState(eventType: "m.room.name", stateKey: "", error: "")), "")
    }

    func testTheLabelTextStaysWhileTheKindIsAdded() {
        let cases: [(MessageType, String, String)] = [(image, "Photo", "photo"), (video, "Video", "video"),
                                                       (audio(voice: true), "Voice message", "voice")]
        for (type, label, expected) in cases {
            var row = RoomSummary(id: "r", name: "n", isDirect: false, lastMessage: "", lastSenderName: "", lastIsOwn: false, lastTimestamp: 0)
            row.fillLast(timestamp: 5, sender: "@a:s", isOwn: false, profile: .pending, content: message(type))
            XCTAssertEqual(row.lastMessage, label)
            XCTAssertEqual(row.lastKind, expected)
        }
    }

    private func deleted(sender: String, name: String) -> Message {
        var gone = Message(id: "$gone", sender: sender, senderName: name, body: "", timestamp: 12, isOwn: false, sendState: .sent, image: nil)
        gone.isDeleted = true
        return gone
    }

    private func room() -> RoomSummary {
        RoomSummary(id: "r", name: "Group", isDirect: false, lastMessage: "", lastSenderName: "", lastIsOwn: false, lastTimestamp: 0)
    }

    func testTheLatestEventsOwnProfileGivesTheSenderNameAndPicture() {
        var row = room()
        row.fillLast(timestamp: 9, sender: "@a:s", isOwn: false, profile: ready("Ann", "mxc://s/ann"), content: message(image))
        XCTAssertEqual(row.lastSenderName, "Ann")
        XCTAssertEqual(row.lastSenderPicture, "mxc://s/ann")
        XCTAssertEqual(row.lastKind, "photo")
        XCTAssertEqual(row.lastTimestamp, 9)
    }

    func testAProfileWithNoPictureOrNotLoadedLeavesItEmptyAndReplacesAnOlderOne() {
        var row = room()
        row.fillLast(timestamp: 1, sender: "@a:s", isOwn: false, profile: ready("Ann", "mxc://s/ann"), content: message(.text(content: TextMessageContent(body: "hi", formatted: nil)), body: "hi"))
        XCTAssertEqual(row.lastSenderPicture, "mxc://s/ann")
        // the next newest message is from someone with no picture: Ann's must not stay.
        row.fillLast(timestamp: 2, sender: "@b:s", isOwn: false, profile: ready("Bo", nil), content: message(.text(content: TextMessageContent(body: "yo", formatted: nil)), body: "yo"))
        XCTAssertEqual(row.lastSenderPicture, "")
        XCTAssertEqual(row.lastSenderName, "Bo")
        XCTAssertEqual(row.lastKind, "")
        row.fillLast(timestamp: 3, sender: "@c:s", isOwn: false, profile: .pending, content: message(video))
        XCTAssertEqual(row.lastSenderPicture, "")
        XCTAssertEqual(row.lastSenderName, "@c:s")
    }

    func testAnEventThatIsNoMessageChangesOnlyTheTime() {
        var row = room()
        row.fillLast(timestamp: 1, sender: "@a:s", isOwn: false, profile: ready("Ann", "mxc://s/ann"), content: message(image))
        row.fillLast(timestamp: 2, sender: "@b:s", isOwn: false, profile: .pending, content: .roomMembership(userId: "@b:s", userDisplayName: nil, change: nil, reason: nil))
        XCTAssertEqual(row.lastTimestamp, 2)
        XCTAssertEqual(row.lastKind, "photo")
        XCTAssertEqual(row.lastSenderPicture, "mxc://s/ann")
    }

    func testADeletedMessageClearsBothFieldsOnTheServerPath() {
        let latest = LatestMessages(file: nil)
        var row = room()
        row.fillLast(timestamp: 10, sender: "@a:s", isOwn: false, profile: ready("Ann", "mxc://s/ann"), content: message(image))
        latest.fill(&row)
        XCTAssertEqual(row.lastMessage, "Photo")
        XCTAssertEqual(row.lastKind, "photo", "showing the message must keep its kind")
        // the sdk now reports an older event: the shown message was deleted.
        var after = room()
        after.fillLast(timestamp: 5, sender: "@b:s", isOwn: false, profile: ready("Bo", "mxc://s/bo"), content: message(video))
        latest.fill(&after)
        XCTAssertEqual(after.lastMessage, "Message deleted")
        XCTAssertEqual(after.lastKind, "")
        XCTAssertEqual(after.lastSenderPicture, "")
        XCTAssertEqual(after.lastSenderName, "Ann")
    }

    func testADeletedMessageSeenInAnOpenChatClearsBothFields() {
        var row = room()
        row.fillLast(timestamp: 10, sender: "@a:s", isOwn: false, profile: ready("Ann", "mxc://s/ann"), content: message(file))
        let gone = deleted(sender: "@a:s", name: "Ann")
        row.fillDeleted(gone)
        XCTAssertEqual(row.lastMessage, "Message deleted")
        XCTAssertEqual(row.lastKind, "")
        XCTAssertEqual(row.lastSenderPicture, "")
        // an older deleted message, or one still there, changes nothing.
        var kept = room()
        kept.fillLast(timestamp: 10, sender: "@a:s", isOwn: false, profile: ready("Ann", "mxc://s/ann"), content: message(file))
        var older = gone; older.timestamp = 3
        kept.fillDeleted(older)
        XCTAssertEqual(kept.lastKind, "file")
        XCTAssertEqual(kept.lastSenderPicture, "mxc://s/ann")
    }

    // "Message deleted" shows when that message was sent, not the message before it.
    func testADeletedMessageKeepsItsOwnTimeOnTheServerPath() {
        let latest = LatestMessages(file: nil)
        var row = room()
        row.fillLast(timestamp: 10, sender: "@a:s", isOwn: false, profile: ready("Ann", "mxc://s/ann"), content: message(image))
        latest.fill(&row)
        // the next reads have the sdk's older event, again and again.
        for _ in 0..<2 {
            var after = room()
            after.fillLast(timestamp: 5, sender: "@b:s", isOwn: false, profile: ready("Bo", "mxc://s/bo"), content: message(video))
            latest.fill(&after)
            XCTAssertEqual(after.lastMessage, "Message deleted")
            XCTAssertEqual(after.lastTimestamp, 10)
        }
    }

    func testADeletedMessageSeenInAnOpenChatKeepsItsOwnTime() {
        var row = room()
        row.fillLast(timestamp: 5, sender: "@a:s", isOwn: false, profile: ready("Ann", "mxc://s/ann"), content: message(file))
        row.fillDeleted(deleted(sender: "@a:s", name: "Ann"))
        XCTAssertEqual(row.lastTimestamp, 12)
    }

    // the edit's time was listed and its lookup never answered: the open chat knows when it was sent.
    func testALiveDeletionCorrectsARawEditTime() {
        let latest = LatestMessages(file: nil)
        var edited = room()
        edited.fillLast(timestamp: 14, sender: "@a:s", isOwn: false, profile: ready("Ann", "mxc://s/ann"), content: message(image))
        latest.fill(&edited)
        var before = room()
        before.fillLast(timestamp: 5, sender: "@b:s", isOwn: false, profile: ready("Bo", "mxc://s/bo"), content: message(video))
        var row = before
        latest.fill(&row)
        XCTAssertEqual(row.lastTimestamp, 14)
        // a deleted message older than the sdk's latest event is not the one the row names.
        var older = deleted(sender: "@a:s", name: "Ann")
        older.timestamp = 3
        XCTAssertFalse(row.fillDeleted(older, after: 5))
        XCTAssertTrue(row.fillDeleted(deleted(sender: "@a:s", name: "Ann"), after: 5))
        XCTAssertEqual(row.lastTimestamp, 12)
        latest.correct("r", time: 12)
        // and the list keeps it once the chat is closed.
        var closed = before
        latest.fill(&closed)
        XCTAssertEqual(closed.lastMessage, "Message deleted")
        XCTAssertEqual(closed.lastTimestamp, 12)
    }

    // a room whose only message was deleted has no latest event at all.
    func testADeletionInAnOtherwiseEmptyRoomShowsItsTime() {
        var row = room()
        XCTAssertTrue(row.fillDeleted(deleted(sender: "@a:s", name: "Ann"), after: 0))
        XCTAssertEqual(row.lastMessage, "Message deleted")
        XCTAssertEqual(row.lastTimestamp, 12)
    }

    // an edit moves the sdk's raw time: the time resolved for it is the message's.
    func testADeletedEditedMessageShowsWhenItWasSent() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("newest-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(#"{"r":{"eventId":"$e","timestamp":7,"sender":"@a:s","senderName":"Ann","isOwn":false,"preview":"Photo","seen":10}}"#.utf8).write(to: file)
        let newest = NewestMessages(file: file)
        var gone = room()
        gone.showDeleted(senderName: "Ann", isOwn: false)
        gone.lastTimestamp = 10
        newest.restoreDeletedTime(&gone)
        XCTAssertEqual(gone.lastTimestamp, 7)
        // a time resolved for another raw time says nothing, nor does it move a message still there.
        var other = gone
        other.lastTimestamp = 11
        newest.restoreDeletedTime(&other)
        XCTAssertEqual(other.lastTimestamp, 11)
        var kept = room()
        kept.lastMessage = "Photo"
        kept.lastTimestamp = 10
        newest.restoreDeletedTime(&kept)
        XCTAssertEqual(kept.lastTimestamp, 10)
    }

    func testAFetchedNewestMessageFillsItsKindAndNoPicture() {
        let found = NewestMessages.Found(eventId: "$e", timestamp: 7, sender: "@a:s", senderName: "Ann", isOwn: false, preview: "Voice message",
                                         kind: "voice")
        var row = room()
        row.lastSenderPicture = "mxc://s/stale"
        found.fill(&row)
        XCTAssertEqual(row.lastMessage, "Voice message")
        XCTAssertEqual(row.lastKind, "voice")
        XCTAssertEqual(row.lastSenderPicture, "", "a fetched event has no sender picture, and a stale one must not stay")
        XCTAssertEqual(row.lastSenderName, "Ann")
    }

    func testAnOldNewestMessageFileStillDecodes() throws {
        let old = #"{"!room:s":{"eventId":"$e","timestamp":7,"sender":"@a:s","senderName":"Ann","isOwn":false,"preview":"Photo","seen":7}}"#
        let decoded = try JSONDecoder().decode([String: NewestMessages.Found].self, from: Data(old.utf8))
        let found = try XCTUnwrap(decoded["!room:s"])
        XCTAssertNil(found.kind)
        XCTAssertNil(found.senderPicture)
        var row = room()
        found.fill(&row)
        XCTAssertEqual(row.lastMessage, "Photo")
        XCTAssertEqual(row.lastKind, "")
        XCTAssertEqual(row.lastSenderPicture, "")
    }

    func testNewestMessageRoundTripsItsKind() throws {
        let found = NewestMessages.Found(eventId: "$e", timestamp: 7, sender: "@a:s", senderName: "Ann", isOwn: true, preview: "Video", seen: 7, kind: "video")
        let again = try JSONDecoder().decode(NewestMessages.Found.self, from: JSONEncoder().encode(found))
        XCTAssertEqual(again, found)
    }

    func testAChannelPostShowsNeitherItsBotNorTheBotsPicture() {
        let bot = "@whatsappbot:s"
        // a fetched newest message (a post with a picture on the event would otherwise carry it).
        var fetched = NewestMessages.Found(eventId: "$e", timestamp: 7, sender: bot, senderName: "Bot", isOwn: false, preview: "Post",
                                           kind: "photo", senderPicture: "mxc://s/bot")
        var row = room()
        row.channelSenders = [bot]
        fetched.fill(&row)
        XCTAssertEqual(row.lastSenderName, "")
        XCTAssertEqual(row.lastSenderPicture, "")
        XCTAssertEqual(row.lastKind, "photo")
        // a member of the same room keeps both.
        fetched.sender = "@ann:s"
        fetched.fill(&row)
        XCTAssertEqual(row.lastSenderName, "Bot")
        XCTAssertEqual(row.lastSenderPicture, "mxc://s/bot")
        // the newest event itself, then the account's channel branch.
        var latest = room()
        latest.channelSenders = [bot]
        latest.fillLast(timestamp: 9, sender: bot, isOwn: false, profile: ready("Bot", "mxc://s/bot"), content: message(image))
        XCTAssertEqual(latest.lastSenderPicture, "mxc://s/bot")
        latest.hideChannelSender()
        XCTAssertEqual(latest.lastSenderName, "")
        XCTAssertEqual(latest.lastSenderPicture, "")
        // a deleted channel post shows no sender or picture either.
        let gone = deleted(sender: bot, name: "Bot")
        latest.fillDeleted(gone)
        XCTAssertEqual(latest.lastSenderName, "")
        XCTAssertEqual(latest.lastSenderPicture, "")
    }

    // two deletes in a row, and the open chat still holds only the older one: once it has the newer, the list keeps its time.
    func testADeletionTheOpenChatIsBehindOnDoesNotKeepTheOlderOnesTime() async throws {
        let room = LaggingRoom("!a"), client = FakeClient()
        client.services = [FakeSyncService(.ready)]
        client.knownRooms = [room]
        let account = try fakeAccount(client, in: self)
        let deletedContent = TimelineItemContent.msgLike(content: MsgLikeContent(kind: .redacted, inReplyTo: nil, threadRoot: nil, threadSummary: nil))
        let chat = HeldTimeline([FakeItem("a", eventId: "$a", timestamp: 10, content: deletedContent)])
        room.timelineFake = chat
        _ = try await account.liveTimeline("!a", limit: 20, timeout: 5)
        // the list shows the newest message, which the open chat does not have yet, then its deletion.
        func listed(sdkLatest: UInt64) async throws -> RoomSummary {
            room.latestAt = sdkLatest
            let rooms = try await account.rooms()
            return try XCTUnwrap(rooms.first)
        }
        _ = try await listed(sdkLatest: 20)
        let behind = try await listed(sdkLatest: 5)
        XCTAssertEqual(behind.lastMessage, "Message deleted")
        chat.add(FakeItem("b", eventId: "$b", timestamp: 20, content: deletedContent))
        let caughtUp = try await listed(sdkLatest: 5)
        XCTAssertEqual(caughtUp.lastTimestamp, 20)
        account.closeMessages(roomId: "!a")
        let closed = try await listed(sdkLatest: 5)
        XCTAssertEqual(closed.lastMessage, "Message deleted")
        XCTAssertEqual(closed.lastTimestamp, 20, "the list moved the chat back to the older deletion")
        try? await account.signOut()
    }
}

/// The sdk's latest event is the message sent at `latestAt`.
private final class LaggingRoom: FakeRoom, @unchecked Sendable {
    @FakeLocked var latestAt: UInt64 = 0
    override func latestEvent() async -> LatestEventValue {
        .remote(timestamp: latestAt, sender: "@b:x", isOwn: false, profile: .pending, content: textContent("hi"))
    }
}

/// An open chat's timeline that hears more when the test says so.
private final class HeldTimeline: FakeChatTimeline, @unchecked Sendable {
    @FakeLocked private var listener: TimelineListener?
    override func addListener(listener: TimelineListener) async -> TaskHandle {
        self.listener = listener
        return await super.addListener(listener: listener)
    }
    func add(_ item: TimelineItem) { listener?.onUpdate(diff: [.append(values: [item])]) }
}
