import MatrixCore
import XCTest

final class SDKLinkTests: XCTestCase {
    func testTheNativeLibraryMatchesThePinnedSDK() {
        // The locally built macOS slice can emit the nine-character form of the same SDK revision.
        let reported = MatrixCore.sdkCommit()
        XCTAssertTrue(["14a0ada4f", "14a0ada4fc"].contains(reported), "Unexpected SDK revision \(reported)")
    }
}
