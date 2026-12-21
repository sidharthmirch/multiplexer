@testable import MatrixCore
import XCTest

final class ChannelSenderTests: XCTestCase {
    private let bot = "@whatsappbot:example.org"

    func testNewsletterPostsAndOrdinaryMembers() {
        let senders = RoomNetwork.channelSenders(serviceMembers: [bot], isDirect: false, groupPortal: true)
        XCTAssertTrue(senders.contains(bot))
        XCTAssertFalse(senders.contains("@sid:example.org"))
        XCTAssertFalse(senders.contains("@whatsapp_123:example.org"))
        XCTAssertTrue(RoomNetwork.channelSenders(serviceMembers: ["@signalbot:example.org"], isDirect: false, groupPortal: true).isEmpty)
    }

    func testManagementDMAndUnconfirmedPortalKeepSender() {
        XCTAssertTrue(RoomNetwork.channelSenders(serviceMembers: [bot], isDirect: true, groupPortal: true).isEmpty)
        XCTAssertTrue(RoomNetwork.channelSenders(serviceMembers: [bot], isDirect: false, groupPortal: false).isEmpty)
        XCTAssertTrue(RoomNetwork.channelSenders(serviceMembers: [], isDirect: false, groupPortal: true).isEmpty)
    }
}
