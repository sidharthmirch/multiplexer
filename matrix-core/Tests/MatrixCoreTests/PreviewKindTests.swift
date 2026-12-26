@testable import MatrixCore
import MatrixRustSDK
import XCTest

final class PreviewKindTests: XCTestCase {
    private func event(_ kind: MsgLikeKind) -> TimelineItemContent {
        .msgLike(content: .init(kind: kind, inReplyTo: nil, threadRoot: nil, threadSummary: nil))
    }

    private func message(_ type: MessageType) -> TimelineItemContent {
        event(.message(content: .init(msgType: type, body: "", isEdited: false, mentions: nil)))
    }

    private func room() -> RoomSummary {
        RoomSummary(id: "r", name: "Group", isDirect: false, lastMessage: "", lastSenderName: "", lastIsOwn: false, lastTimestamp: 0)
    }

    func testMediaKinds() throws {
        let source = try MediaSource.fromUrl(url: "mxc://example.org/media")
        let image = ImageInfo(height: nil, width: nil, mimetype: nil, size: nil, thumbnailInfo: nil, thumbnailSource: nil, blurhash: nil, isAnimated: nil)
        let audio = AudioMessageContent(filename: "a", caption: nil, formattedCaption: nil, source: source, info: nil, audio: nil, voice: nil)
        var voice = audio
        voice.voice = .init()
        let cases: [(MessageType, String, String)] = [
            (.image(content: .init(filename: "i", caption: nil, formattedCaption: nil, source: source, info: image)), "photo", "Photo"),
            (.gallery(content: .init(body: "", formatted: nil, itemtypes: [])), "photo", "Photos"),
            (.video(content: .init(filename: "v", caption: nil, formattedCaption: nil, source: source, info: nil)), "video", "Video"),
            (.audio(content: audio), "audio", "Audio"),
            (.audio(content: voice), "voice", "Voice message"),
            (.file(content: .init(filename: "f", caption: nil, formattedCaption: nil, source: source, info: nil)), "file", "File"),
            (.location(content: .init(body: "", geoUri: "geo:0,0", description: nil, zoomLevel: nil, asset: .pin)), "location", "Location")
        ]
        for (type, kind, label) in cases {
            var row = room()
            row.fillLast(timestamp: 5, sender: "a", isOwn: false, profile: .pending, content: message(type))
            XCTAssertEqual(row.lastKind, kind)
            XCTAssertEqual(row.lastMessage, label)
        }
        XCTAssertEqual(previewKind(for: event(.sticker(body: "", info: image, source: source))), "sticker")
        XCTAssertEqual(previewKind(for: event(.poll(question: "?", kind: .disclosed, maxSelections: 1, answers: [], votes: [:], endTime: nil, hasBeenEdited: false))), "poll")
        XCTAssertEqual(previewKind(for: event(.liveLocation(content: .init(isLive: true, ts: 0, description: nil, timeoutMs: 1, assetType: .sender, locations: [])))), "location")
        XCTAssertEqual(previewKind(for: event(.redacted)), "")
        XCTAssertEqual(previewKind(for: .callInvite), "")
    }

    func testSenderPictureFollowsThePreview() {
        var row = room()
        XCTAssertEqual(row.lastKind, "")
        XCTAssertEqual(row.lastSenderPicture, "")
        let profile = ProfileDetails.ready(displayName: "A", displayNameAmbiguous: false, avatarUrl: "mxc://example.org/a", status: nil, call: nil)
        let photo = message(.gallery(content: .init(body: "", formatted: nil, itemtypes: [])))
        row.fillLast(timestamp: 1, sender: "a", isOwn: false, profile: profile, content: photo)
        row.fillLast(timestamp: 2, sender: "b", isOwn: false, profile: .pending, content: .callInvite)
        XCTAssertEqual(row.lastTimestamp, 2)
        XCTAssertEqual(row.lastSenderName, "A")
        XCTAssertEqual(row.lastSenderPicture, "mxc://example.org/a")
        XCTAssertEqual(row.lastKind, "photo")
        row.fillLast(timestamp: 3, sender: "b", isOwn: false, profile: .pending, content: message(.other(msgtype: "custom", body: "")))
        XCTAssertEqual(row.lastSenderName, "b")
        XCTAssertEqual(row.lastSenderPicture, "")
        XCTAssertEqual(row.lastKind, "")
    }

    func testDeletionClearsPictureAndKind() {
        var row = room()
        row.lastTimestamp = 10
        row.showLast(message: "Photo", kind: "photo", senderName: "A", senderPicture: "picture", isOwn: false)
        let latest = LatestMessages(file: nil)
        latest.fill(&row)
        var after = room()
        after.lastTimestamp = 5
        after.showLast(message: "Video", kind: "video", senderName: "B", senderPicture: "other", isOwn: false)
        latest.fill(&after)
        XCTAssertEqual(after.lastSenderName, "A")
        var gone = Message(id: "m", sender: "a", senderName: "A", body: "", timestamp: 3, isOwn: false, sendState: .sent, isDeleted: true)
        row.fillDeleted(gone)
        XCTAssertEqual(row.lastKind, "photo")
        XCTAssertEqual(row.lastSenderPicture, "picture")
        gone.timestamp = 12
        row.fillDeleted(gone)
        for deleted in [row, after] {
            XCTAssertEqual(deleted.lastMessage, "Message deleted")
            XCTAssertEqual(deleted.lastKind, "")
            XCTAssertEqual(deleted.lastSenderPicture, "")
        }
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
        let old = #"{"!room:s":{"eventId":"$e","timestamp":7,"sender":"@a:s","senderName":"Ann","isOwn":false,"preview":"Photo"}}"#
        let decoded = try JSONDecoder().decode([String: NewestMessages.Found].self, from: Data(old.utf8))
        let found = try XCTUnwrap(decoded["!room:s"])
        XCTAssertNil(found.kind)
        var row = room()
        found.fill(&row)
        XCTAssertEqual(row.lastMessage, "Photo")
        XCTAssertEqual(row.lastKind, "")
        XCTAssertEqual(row.lastSenderPicture, "")
    }

    func testNewestMessageRoundTripsItsKind() throws {
        let found = NewestMessages.Found(eventId: "$e", timestamp: 7, sender: "@a:s", senderName: "Ann", isOwn: true, preview: "Video", kind: "video")
        let again = try JSONDecoder().decode(NewestMessages.Found.self, from: JSONEncoder().encode(found))
        XCTAssertEqual(again, found)
    }
}
