@testable import MatrixCore
import XCTest

final class NumberMaskTests: XCTestCase {
    func testMasksEmbeddedNumbersAndPreservesSurroundingText() {
        let name = "Work +14155550101"
        XCTAssertEqual(NumberMask.mask("Work 415.555.0101", using: [:]), "Work ··0101")
        let profileName = "Alex 📱 +1 (650) 555-0199 (personal)"
        let masks = NumberMask.suffixes(NumberMask.phoneNumbers(in: name) + NumberMask.phoneNumbers(in: profileName))
        XCTAssertEqual(NumberMask.mask(name, using: masks), "Work ··0101")
        XCTAssertEqual(NumberMask.mask(profileName, using: masks), "Alex 📱 ··0199 (personal)")
        XCTAssertEqual(NumberMask.mask("+14155550101 or +16505550199", using: masks), "··0101 or ··0199")
    }

    func testLeavesOrdinaryNamesAndShortIDsUntouched() {
        for name in ["Work", "+123", "Line 2", "ID 123456"] {
            XCTAssertTrue(NumberMask.phoneNumbers(in: name).isEmpty)
            XCTAssertEqual(NumberMask.mask(name, using: [:]), name)
        }
    }

    func testGrowsCollidingSuffixesAndNeverShowsAFullID() {
        XCTAssertEqual(NumberMask.suffixes(["14155550101", "16505550101", "12345678901", "12345678901"]), [
            "14155550101": "··55550101", // Last seven digits match.
            "16505550101": "··05550101",
            "12345678901": "··8901",
        ])
        XCTAssertEqual(NumberMask.suffixes(["14155550101", "4155550101", "1234"]), [
            "1234": "#1", "14155550101": "#2", "4155550101": "#3",
        ])
    }
}
