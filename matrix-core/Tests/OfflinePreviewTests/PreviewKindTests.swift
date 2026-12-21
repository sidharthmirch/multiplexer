@testable import Staged
import XCTest

/// The inbox preview's kind and sender picture (RoomSummary.lastKind, lastSenderPicture), with no
/// server and no sdk: see run.sh. The sdk types are stand-ins, so the mapping from a real
/// TimelineItemContent is checked on its shape only.
final class PreviewKindTests: XCTestCase {
    private func message(_ type: MessageType, body: String = "") -> TimelineItemContent {
        .msgLike(MsgLike(kind: .message(MessageStub(msgType: type, body: body))))
    }

    private func kind(_ content: TimelineItemContent) -> String { previewKind(for: content) }

    func testEveryMediaTypeHasItsKind() {
        XCTAssertEqual(kind(message(.image)), "photo")
        XCTAssertEqual(kind(message(.gallery)), "photo")
        XCTAssertEqual(kind(message(.video)), "video")
        XCTAssertEqual(kind(message(.audio(AudioStub(voice: 1)))), "voice")
        XCTAssertEqual(kind(message(.audio(AudioStub(voice: nil)))), "audio")
        XCTAssertEqual(kind(message(.file)), "file")
        XCTAssertEqual(kind(message(.location)), "location")
        XCTAssertEqual(kind(.msgLike(MsgLike(kind: .sticker))), "sticker")
        XCTAssertEqual(kind(.msgLike(MsgLike(kind: .poll("Lunch?")))), "poll")
        XCTAssertEqual(kind(.msgLike(MsgLike(kind: .liveLocation))), "location")
    }

    func testTextAndEventsWithNoKindAreEmpty() {
        for type in [MessageType.text("hi"), .notice("n"), .emote("e"), .other("m.custom", "x")] { XCTAssertEqual(kind(message(type)), "") }
        for like in [MsgLikeKind.redacted, .unableToDecrypt, .other] { XCTAssertEqual(kind(.msgLike(MsgLike(kind: like))), "") }
        XCTAssertEqual(kind(.roomMembership), "")
        XCTAssertEqual(kind(.state), "")
    }

    func testTheLabelTextStaysWhileTheKindIsAdded() {
        let cases: [(MessageType, String, String)] = [(.image, "Photo", "photo"), (.video, "Video", "video"),
                                                       (.audio(AudioStub(voice: 1)), "Voice message", "voice")]
        for (type, label, expected) in cases {
            var row = RoomSummary(id: "r", name: "n", isDirect: false, lastMessage: "", lastSenderName: "", lastIsOwn: false, lastTimestamp: 0)
            row.fillLast(timestamp: 5, sender: "@a:s", isOwn: false, profile: .pending, content: message(type))
            XCTAssertEqual(row.lastMessage, label)
            XCTAssertEqual(row.lastKind, expected)
        }
    }

    private func room() -> RoomSummary {
        RoomSummary(id: "r", name: "Group", isDirect: false, lastMessage: "", lastSenderName: "", lastIsOwn: false, lastTimestamp: 0)
    }

    func testTheLatestEventsOwnProfileGivesTheSenderNameAndPicture() {
        var row = room()
        row.fillLast(timestamp: 9, sender: "@a:s", isOwn: false, profile: .ready("Ann", false, "mxc://s/ann", nil, nil), content: message(.image))
        XCTAssertEqual(row.lastSenderName, "Ann")
        XCTAssertEqual(row.lastSenderPicture, "mxc://s/ann")
        XCTAssertEqual(row.lastKind, "photo")
        XCTAssertEqual(row.lastTimestamp, 9)
    }

    func testAProfileWithNoPictureOrNotLoadedLeavesItEmptyAndReplacesAnOlderOne() {
        var row = room()
        row.fillLast(timestamp: 1, sender: "@a:s", isOwn: false, profile: .ready("Ann", false, "mxc://s/ann", nil, nil), content: message(.text("hi"), body: "hi"))
        XCTAssertEqual(row.lastSenderPicture, "mxc://s/ann")
        // the next newest message is from someone with no picture: Ann's must not stay.
        row.fillLast(timestamp: 2, sender: "@b:s", isOwn: false, profile: .ready("Bo", false, nil, nil, nil), content: message(.text("yo"), body: "yo"))
        XCTAssertEqual(row.lastSenderPicture, "")
        XCTAssertEqual(row.lastSenderName, "Bo")
        XCTAssertEqual(row.lastKind, "")
        row.fillLast(timestamp: 3, sender: "@c:s", isOwn: false, profile: .pending, content: message(.video))
        XCTAssertEqual(row.lastSenderPicture, "")
        XCTAssertEqual(row.lastSenderName, "@c:s")
    }

    func testAnEventThatIsNoMessageChangesOnlyTheTime() {
        var row = room()
        row.fillLast(timestamp: 1, sender: "@a:s", isOwn: false, profile: .ready("Ann", false, "mxc://s/ann", nil, nil), content: message(.image))
        row.fillLast(timestamp: 2, sender: "@b:s", isOwn: false, profile: .pending, content: .roomMembership)
        XCTAssertEqual(row.lastTimestamp, 2)
        XCTAssertEqual(row.lastKind, "photo")
        XCTAssertEqual(row.lastSenderPicture, "mxc://s/ann")
    }

    func testADeletedMessageClearsBothFieldsOnTheServerPath() {
        let latest = LatestMessages(file: nil)
        var row = room()
        row.fillLast(timestamp: 10, sender: "@a:s", isOwn: false, profile: .ready("Ann", false, "mxc://s/ann", nil, nil), content: message(.image))
        latest.fill(&row)
        XCTAssertEqual(row.lastMessage, "Photo")
        XCTAssertEqual(row.lastKind, "photo", "showing the message must keep its kind")
        // the sdk now reports an older event: the shown message was deleted.
        var after = room()
        after.fillLast(timestamp: 5, sender: "@b:s", isOwn: false, profile: .ready("Bo", false, "mxc://s/bo", nil, nil), content: message(.video))
        latest.fill(&after)
        XCTAssertEqual(after.lastMessage, "Message deleted")
        XCTAssertEqual(after.lastKind, "")
        XCTAssertEqual(after.lastSenderPicture, "")
        XCTAssertEqual(after.lastSenderName, "Ann")
    }

    func testADeletedMessageSeenInAnOpenChatClearsBothFields() {
        var row = room()
        row.fillLast(timestamp: 10, sender: "@a:s", isOwn: false, profile: .ready("Ann", false, "mxc://s/ann", nil, nil), content: message(.file))
        var gone = Message(); gone.senderName = "Ann"; gone.timestamp = 12; gone.isOwn = false; gone.isDeleted = true
        row.fillDeleted(gone)
        XCTAssertEqual(row.lastMessage, "Message deleted")
        XCTAssertEqual(row.lastKind, "")
        XCTAssertEqual(row.lastSenderPicture, "")
        // an older deleted message, or one still there, changes nothing.
        var kept = room()
        kept.fillLast(timestamp: 10, sender: "@a:s", isOwn: false, profile: .ready("Ann", false, "mxc://s/ann", nil, nil), content: message(.file))
        var older = gone; older.timestamp = 3
        kept.fillDeleted(older)
        XCTAssertEqual(kept.lastKind, "file")
        XCTAssertEqual(kept.lastSenderPicture, "mxc://s/ann")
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

    func testAMergedRowThatStartsFromItsLeadKeepsBothFields() {
        var lead = room()
        lead.fillLast(timestamp: 4, sender: "@a:s", isOwn: false, profile: .ready("Ann", false, "mxc://s/ann", nil, nil), content: message(.video))
        // Conversations/Merges build a merged chat's row as `var row = lead`, then set its own fields.
        var row = lead
        row.id = "merge:1"
        row.mergeId = "1"
        XCTAssertEqual(row.lastKind, "video")
        XCTAssertEqual(row.lastSenderPicture, "mxc://s/ann")
        XCTAssertEqual(row.lastMessage, "Video")
    }

    func testANewRowStartsWithNoKindAndNoPicture() {
        let row = room()
        XCTAssertEqual(row.lastKind, "")
        XCTAssertEqual(row.lastSenderPicture, "")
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
        latest.fillLast(timestamp: 9, sender: bot, isOwn: false, profile: .ready("Bot", false, "mxc://s/bot", nil, nil), content: message(.image))
        XCTAssertEqual(latest.lastSenderPicture, "mxc://s/bot")
        latest.hideChannelSender()
        XCTAssertEqual(latest.lastSenderName, "")
        XCTAssertEqual(latest.lastSenderPicture, "")
        // a deleted channel post shows no sender or picture either.
        var gone = Message(); gone.sender = bot; gone.senderName = "Bot"; gone.timestamp = 12; gone.isDeleted = true
        latest.fillDeleted(gone)
        XCTAssertEqual(latest.lastSenderName, "")
        XCTAssertEqual(latest.lastSenderPicture, "")
    }
}
