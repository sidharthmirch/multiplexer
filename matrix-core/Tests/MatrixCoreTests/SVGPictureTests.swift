@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// Exact can freeze the app after it draws an SVG, so none may be left in the cache its images read.
final class SVGPictureTests: XCTestCase {
    private let gif = Data(base64Encoded: "R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7")!
    private let svg = Data("<svg xmlns='http://www.w3.org/2000/svg' width='9' height='9'/>".utf8)

    private func directory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mux-svg-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testAnSVGReachesNoCachedPictureWhateverTypeItsSenderGaveIt() async throws {
        // the sender calls it an animated GIF, whose original is the file its chat shows.
        let content = ImageMessageContent(filename: "a.gif", caption: nil, formattedCaption: nil, source: FakeMediaSource(),
                                          info: ImageInfo(height: 1, width: 1, mimetype: "image/gif", size: nil, thumbnailInfo: nil,
                                                          thumbnailSource: FakeMediaSource(), blurhash: nil, isAnimated: true))
        for (data, drawn) in [(gif, true), (svg, false)] {
            let client = FakeClient()
            client.media = data
            let room = FakeRoom("!a:x")
            room.timelineFake = FakeChatTimeline([ImageItem(content)])
            client.knownRooms = [room]
            let account = try fakeAccount(client, in: self)

            let found = FoundMessage(chat: RoomSummary(id: "!a:x", name: "", isDirect: true, lastMessage: "", lastSenderName: "",
                                                       lastIsOwn: false, lastTimestamp: 0),
                                     eventId: "e", sender: "@b:x", senderName: "B", isOwn: false, body: "", timestamp: 1,
                                     kind: .image, links: [], image: MessageImage(content), video: nil, file: nil)
            account.search.keep(found, .image(content: content))
            let search = try? await account.searchPicture(eventId: "e", directory: directory())
            XCTAssertEqual(search != nil, drawn, "a search result")

            let photo = try? await account.imageFile(roomId: "!a:x", messageId: "$i", full: true, directory: directory())
            XCTAssertEqual(photo != nil, drawn, "an opened photo")
        }
    }

    func testAnSVGAnOlderBuildKeptIsRemovedOnce() throws {
        let files = FileManager.default, root = directory()
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let vectors = ["plain": svg, "prolog": Data("\u{FEFF} \n<?xml version='1.0'?><!-- a --><svg/>".utf8),
                       "padded": Data(String(repeating: " ", count: 9000).utf8) + svg]
        let kept = ["photo": gif, "x.missing": Data(), "link.json": Data("{}".utf8), "sound": Data([0x4f, 0x67, 0x67, 0x53])]
        for (name, data) in vectors.merging(kept, uniquingKeysWith: { a, _ in a }) { try data.write(to: root.appendingPathComponent(name)) }
        removeVectorPictures(in: root)
        func names() throws -> Set<String> { Set(try files.contentsOfDirectory(atPath: root.path).filter { !$0.hasPrefix(".") }) }
        XCTAssertEqual(try names(), Set(kept.keys))
        // once: later downloads are checked as they come.
        try svg.write(to: root.appendingPathComponent("later"))
        removeVectorPictures(in: root)
        XCTAssertTrue(try names().contains("later"))
        removeVectorPictures(in: root.appendingPathComponent("none"))
        XCTAssertFalse(files.fileExists(atPath: root.appendingPathComponent("none").path))
    }
}

private final class FakeMediaSource: MediaSource, @unchecked Sendable {
    init() { super.init(noHandle: .init()) }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func url() -> String { "mxc://home.test/picture" }
}

private final class ImageItem: TimelineItem, @unchecked Sendable {
    private let content: ImageMessageContent
    init(_ content: ImageMessageContent) {
        self.content = content
        super.init(noHandle: .init())
    }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func uniqueId() -> TimelineUniqueId { .init(id: "i") }
    override func asEvent() -> EventTimelineItem? {
        EventTimelineItem(
            isRemote: true, eventOrTransactionId: .eventId(eventId: "$i"), sender: "@b:x", senderProfile: .pending,
            forwarder: nil, forwarderProfile: nil, isOwn: false, isEditable: false,
            content: .msgLike(content: MsgLikeContent(kind: .message(content: MessageContent(
                msgType: .image(content: content), body: "a.gif", isEdited: false, mentions: nil)),
                inReplyTo: nil, threadRoot: nil, threadSummary: nil)),
            reactions: [], eventTypeRaw: nil, timestamp: 1, localSendState: nil, editSendState: nil, redactionSendState: nil,
            localCreatedAt: nil, readReceipts: [:], origin: nil, canBeRepliedTo: true,
            lazyProvider: LazyTimelineItemProvider(noHandle: .init()))
    }
}
