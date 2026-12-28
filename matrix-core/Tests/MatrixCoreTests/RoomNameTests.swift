@testable import MatrixCore
import XCTest

/// A blank chat name falls back to a bridge phone number or the room ID.
final class RoomNameTests: XCTestCase {
    private let room = "!chat:example.org"
    private let whatsapp = "@whatsapp_14155550101:example.org"
    private let signal = "@signal_442079460123:example.org"
    private let alias = "#whatsapp_14155550102:example.org"

    private func title(_ name: String?, counterpart: String = "", alias: String? = nil, oneToOne: Bool = true) -> String {
        RoomName.display(name, roomId: room, oneToOne: oneToOne, counterpart: counterpart, canonicalAlias: alias)
    }

    func testABlankNameShowsTheBridgesNumberElseTheRoomID() {
        let blanks: [String?] = [nil, "", " \t\n", "\u{00A0}\u{FEFF}", "\u{2800}", "\u{034F}\u{FE0F}",
            "\u{061C}\u{200B}\u{200C}\u{200D}\u{200E}\u{200F}\u{202E}\u{2060}\u{2065}\u{2066}\u{2069}\u{206F}"]
        for name in blanks {
            XCTAssertEqual(title(name, counterpart: whatsapp, alias: alias), "+14155550101", "use the counterpart first")
            XCTAssertEqual(title(name, alias: alias), "+14155550102", "use the bridge alias when available")
            XCTAssertEqual(title(name), room, "use the room ID when no number is known")
        }
    }

    func testAVisibleNameKeepsItsBytes() {
        for name in ["  Alice  ", "\u{200F}العَرَبِيَّة\u{200C}", "友だち", "👩🏽‍💻", "✈️", "Cafe\u{0301}"] {
            XCTAssertTrue(title(name, counterpart: whatsapp).utf8.elementsEqual(name.utf8), "preserve the original name bytes")
        }
    }

    func testOnlyAOneToOneChatsPhoneIDsBecomeItsName() {
        XCTAssertEqual(title(nil, counterpart: signal), "+442079460123")
        XCTAssertEqual(title(nil, counterpart: whatsapp, alias: alias, oneToOne: false), room)
        XCTAssertEqual(title(nil, counterpart: "@whatsapp_lid-14155550101:example.org", alias: alias), "+14155550102")
        for identifier in ["@whatsapp_lid-14155550101:example.org", "@whatsapp_14155550101", "@signal_123:example.org",
                           "@whatsapp_1234567890123456:example.org", "@whatsapp_١٤١٥٥٥٥٠١٠١:example.org",
                           "@signal_123e4567-e89b-12d3-a456-426614174000:example.org", "@14155550101:example.org"] {
            XCTAssertEqual(title(nil, counterpart: identifier), room, "ignore non-phone member IDs: \(identifier)")
        }
        XCTAssertEqual(title(nil, alias: "#14155550102:example.org"), room, "ignore unqualified numeric aliases")
    }
}
