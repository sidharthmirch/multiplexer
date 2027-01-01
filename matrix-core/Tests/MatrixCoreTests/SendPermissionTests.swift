@testable import MatrixCore
import MatrixRustSDK
import XCTest

final class SendPermissionTests: XCTestCase {
    func testUsesOwnEffectivePowerAndCorrectEventType() async {
        let room = PermissionRoom("!channel:example.org")
        let denied = await MatrixAccount.sendPermission(in: room)
        XCTAssertEqual(denied, .denied)
        room.levels.canSendText = true
        let promoted = await MatrixAccount.sendPermission(in: room)
        XCTAssertEqual(promoted, .allowed)
        room.encryption = .encrypted
        let encrypted = await MatrixAccount.sendPermission(in: room)
        XCTAssertEqual(encrypted, .denied)
        room.levels.canSendEncrypted = true
        let encryptedAllowed = await MatrixAccount.sendPermission(in: room)
        XCTAssertEqual(encryptedAllowed, .allowed)
    }

    func testMissingRoomStateIsUnknown() async {
        let room = PermissionRoom("!channel:example.org")
        room.encryption = .unknown
        let unknownEncryption = await MatrixAccount.sendPermission(in: room)
        XCTAssertEqual(unknownEncryption, .unknown)
        room.encryption = .notEncrypted
        room.levelsUnavailable = true
        let unknownLevels = await MatrixAccount.sendPermission(in: room)
        XCTAssertEqual(unknownLevels, .unknown)
    }
}

private final class PermissionRoom: FakeRoom, @unchecked Sendable {
    var encryption: EncryptionState = .notEncrypted
    var levelsUnavailable = false
    let levels = PermissionLevels()

    override func encryptionState() -> EncryptionState { encryption }
    override func getPowerLevels() async throws -> RoomPowerLevels {
        if levelsUnavailable { throw URLError(.resourceUnavailable) }
        return levels
    }
}

private final class PermissionLevels: RoomPowerLevels, @unchecked Sendable {
    var canSendText = false
    var canSendEncrypted = false

    init() { super.init(noHandle: .init()) }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }

    override func canOwnUserSendMessage(message: MessageLikeEventType) -> Bool {
        if message == messageLikeEventTypeFromString(s: "m.room.message") { return canSendText }
        if message == messageLikeEventTypeFromString(s: "m.room.encrypted") { return canSendEncrypted }
        XCTFail("Unexpected send event type")
        return false
    }
}
