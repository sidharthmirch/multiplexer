import Foundation
@testable import MatrixCore
import XCTest

/// Archive, unarchive and delete while the server does not save them. Run against
/// Tests/Fixtures/send-queue-proxy.py and the loopback synthetic Synapse.
final class ChatMarksSaveTests: XCTestCase {
    private var port = 0

    func testAChatStaysInItsListUntilTheServerHasItsArchive() async throws {
        let (account, rooms, folder) = try await account(rooms: 2)
        try await control("marks/500")
        let started = ContinuousClock.now
        let archive = Task { try await account.archive(roomId: rooms[0]) }
        // another device archives a chat while the save is retried.
        try await Task.sleep(for: .milliseconds(1500))
        try await save(account, ["archived": ["!elsewhere:mux.test": ["ts": 5]]])
        let waiting = try await archivedRooms(account)
        XCTAssertEqual(waiting, [], "shown as archived before the server has it")
        await assertThrows { try await archive.value }
        XCTAssertLessThan(started.duration(to: .now), .seconds(25), "an unsaved archive must be told soon")
        // nothing of it goes on: the server recovers, and its marks stay the other device's.
        try await control("pass")
        try await Task.sleep(for: .seconds(9))
        let left = try await saved(account)
        XCTAssertEqual(left.archived, ["!elsewhere:mux.test": 5])
        let after = try await archivedRooms(account)
        XCTAssertEqual(after, [])

        // the same after a relaunch, where the archive then works.
        await account.stopSync()
        let copy = folder.appendingPathComponent("relaunched")
        try FileManager.default.copyItem(at: folder.appendingPathComponent("store"), to: copy)
        let again = try await MatrixAccount.restore(try account.savedSession(), storeDirectory: copy)
        let relaunched = try await archivedRooms(again)
        XCTAssertEqual(relaunched, [])
        try await again.archive(roomId: rooms[0])
        let archived = try await archivedRooms(again)
        XCTAssertEqual(archived, [rooms[0]])
        let kept = try await saved(again)
        XCTAssertEqual(Set(kept.archived.keys), ["!elsewhere:mux.test", rooms[0]])
        await again.stopSync()
    }

    func testALateSaveKeepsWhatAnotherDeviceSavedMeanwhile() async throws {
        let (account, rooms, _) = try await account(rooms: 1)
        for fault in ["marks/500", "marks/429"] {
            try await control(fault)
            let archive = Task { try await account.archive(roomId: rooms[0]) }
            try await Task.sleep(for: .milliseconds(500))
            try await save(account, ["archived": ["!elsewhere:mux.test": ["ts": 5]]])
            try await control("pass")
            try await archive.value
            let marks = try await saved(account)
            XCTAssertEqual(Set(marks.archived.keys), ["!elsewhere:mux.test", rooms[0]], fault)
            let listed = try await archivedRooms(account)
            XCTAssertEqual(listed, [rooms[0]], fault)
            try await account.unarchive(roomId: rooms[0])
        }
    }

    func testASaveWhoseAnswerIsLostIsASave() async throws {
        let (account, rooms, _) = try await account(rooms: 1)
        try await control("marks/-2")
        try await account.archive(roomId: rooms[0])
        let archived = try await archivedRooms(account)
        XCTAssertEqual(archived, Set(rooms))
        try await account.hide(roomId: rooms[0])
        let hidden = try await account.rooms().filter(\.isHidden).map(\.id)
        XCTAssertEqual(hidden, rooms)
    }

    /// a save with no answer can still reach the server, after what was saved since. tried again and saved,
    /// with another device's archive in between.
    func testASaveThatLandsAfterItsRetryKeepsWhatAnotherDeviceSaved() async throws {
        let (account, rooms, _) = try await account(rooms: 1)
        try await control("marks/-4")
        let archive = Task { try await account.archive(roomId: rooms[0]) }
        try await Task.sleep(for: .milliseconds(500))
        try await save(account, ["archived": ["!elsewhere:mux.test": ["ts": 5]]])
        try await control("pass")
        try await archive.value
        try await control("land")
        try await expectArchived(account, ["!elsewhere:mux.test", rooms[0]])
    }

    func testASaveThatLandsLateDoesNotUndoALaterChange() async throws {
        let (account, rooms, _) = try await account(rooms: 1)
        try await control("marks/-4")
        let archive = Task { try await account.archive(roomId: rooms[0]) }
        try await Task.sleep(for: .milliseconds(500))
        try await control("pass")
        try await archive.value
        try await account.unarchive(roomId: rooms[0])
        try await control("land")
        try await expectArchived(account, [])
    }

    func testAFailedSaveThatLandsLateKeepsWhatWasSavedSince() async throws {
        let (account, rooms, _) = try await account(rooms: 2)
        try await control("marks/-4")
        await assertThrows { try await account.archive(roomId: rooms[0]) }
        try await control("pass")
        try await account.archive(roomId: rooms[1])
        var both = try await saved(account).archived.mapValues { ["ts": $0] }
        both["!elsewhere:mux.test"] = ["ts": 5]
        try await save(account, ["archived": both])
        try await Task.sleep(for: .seconds(5))
        try await control("land")
        try await expectArchived(account, ["!elsewhere:mux.test", rooms[1]])
    }

    /// nothing else was asked for here since: the archive counts, and so does another device's.
    func testAFailedArchiveThatLandsLateIsKeptBesideAnotherDevices() async throws {
        let (account, rooms, _) = try await account(rooms: 1)
        try await control("marks/-4")
        await assertThrows { try await account.archive(roomId: rooms[0]) }
        try await control("pass")
        try await save(account, ["archived": ["!elsewhere:mux.test": ["ts": 5]]])
        try await Task.sleep(for: .seconds(5))
        try await control("land")
        try await expectArchived(account, ["!elsewhere:mux.test", rooms[0]])
        let listed = try await archivedRooms(account)
        XCTAssertEqual(listed, [rooms[0]])
    }

    /// another device deleted the chat again since, after a newer message: the late delete is the older one.
    func testAFailedDeleteThatLandsLateKeepsANewerDelete() async throws {
        let (account, rooms, _) = try await account(rooms: 1)
        try await control("marks/-4")
        await assertThrows { try await account.hide(roomId: rooms[0]) }
        try await control("pass")
        let newer = UInt64(Date().timeIntervalSince1970 * 1000) + 60_000
        try await save(account, ["archived": ["!elsewhere:mux.test": ["ts": 5]],
                                 "hidden": [rooms[0]: ["ts": newer]], "cleared": [rooms[0]: ["ts": newer]]])
        try await Task.sleep(for: .seconds(5))
        try await control("land")
        try await expectArchived(account, ["!elsewhere:mux.test"])
        let marks = try await saved(account)
        XCTAssertEqual(marks.hidden, [rooms[0]: newer])
        XCTAssertEqual(marks.cleared, [rooms[0]: newer])
    }

    func testAFailedUnarchiveThatLandsLateKeepsANewerArchive() async throws {
        let (account, rooms, _) = try await account(rooms: 1)
        try await account.archive(roomId: rooms[0])
        try await control("marks/-4")
        await assertThrows { try await account.unarchive(roomId: rooms[0]) }
        try await control("pass")
        let newer = UInt64(Date().timeIntervalSince1970 * 1000) + 60_000
        try await save(account, ["archived": ["!elsewhere:mux.test": ["ts": 5], rooms[0]: ["ts": newer]]])
        try await Task.sleep(for: .seconds(5))
        try await control("land")
        try await expectArchived(account, ["!elsewhere:mux.test", rooms[0]])
    }

    /// the archive's first try is still on its way when its second is found saved: the first asks for nothing more.
    func testATryThatLandsAfterItsArchiveWasFoundSavedDoesNotUndoAnotherDevicesUnarchive() async throws {
        let (account, rooms, _) = try await account(rooms: 1)
        try await control("marks/-4")
        let archive = Task { try await account.archive(roomId: rooms[0]) }
        try await Task.sleep(for: .milliseconds(500))
        try await control("marks/-2")
        try await archive.value
        try await control("pass")
        try await save(account, ["archived": ["!elsewhere:mux.test": ["ts": 5]]])
        try await Task.sleep(for: .seconds(5))
        try await control("land")
        try await expectArchived(account, ["!elsewhere:mux.test"])
    }

    /// the connection that lost the answer is still down for a moment: that is no failure yet.
    func testASaveIsNotToldAsFailedWhileItsMarksCannotBeRead() async throws {
        let (account, rooms, _) = try await account(rooms: 1)
        try await control("marks/-2")
        let archive = Task { try await account.archive(roomId: rooms[0]) }
        try await Task.sleep(for: .milliseconds(500))
        try await control("all/-1")
        try await Task.sleep(for: .milliseconds(1500))
        try await control("pass")
        try await archive.value
        let archived = try await archivedRooms(account)
        XCTAssertEqual(archived, Set(rooms))
    }

    func testARefusalIsToldAtOnceAndWaitingArchivesDoNotEachWaitInFull() async throws {
        let (account, rooms, _) = try await account(rooms: 3)
        try await control("marks/403")
        var started = ContinuousClock.now
        await assertThrows { try await account.archive(roomId: rooms[0]) }
        XCTAssertLessThan(started.duration(to: .now), .seconds(3))

        try await control("marks/500")
        started = .now
        for room in rooms { await assertThrows { try await account.archive(roomId: room) } }
        XCTAssertLessThan(started.duration(to: .now), .seconds(25), "each waiting archive waited in full")
        try await control("pass")
        let left = try await saved(account)
        XCTAssertEqual(left.archived, [:])
        for room in rooms { try await account.archive(roomId: room) }
        let listed = try await archivedRooms(account)
        XCTAssertEqual(listed, Set(rooms))
    }

    func testAMergedChatIsArchivedWhole() async throws {
        let (account, rooms, _) = try await account(rooms: 2)
        let merged = try await account.merge(rooms: rooms, name: "Both", defaultRoom: rooms[0])
        try await control("marks/403")
        await assertThrows { try await account.change(chatIds: [merged], .archive) }
        try await control("pass")
        let before = try await saved(account)
        XCTAssertEqual(before.archived, [:])
        try await account.change(chatIds: [merged], .archive)
        let marks = try await saved(account)
        XCTAssertEqual(Set(marks.archived.keys), Set(rooms))
    }

    /// another device took the merge apart, and this one's list still has its row.
    func testAMergedChatWhoseRoomsAreNotFoundIsNotReportedAsChanged() async throws {
        let (account, rooms, _) = try await account(rooms: 2)
        let merged = try await account.merge(rooms: rooms, name: "Both", defaultRoom: rooms[0])
        try await account.unmerge(merged)
        for change in [MatrixAccount.ChatChange.archive, .unarchive, .delete] {
            await assertThrows("\(change)") { try await account.change(chatIds: [merged], change) }
        }
        let marks = try await saved(account)
        XCTAssertEqual(marks, ChatMarks())
    }

    // MARK: the account, its server and the proxy

    private func account(rooms count: Int) async throws -> (MatrixAccount, [String], URL) {
        let env = ProcessInfo.processInfo.environment
        guard let given = env["MUX_SEND_PROXY_PORT"].flatMap(Int.init) else {
            throw XCTSkip("Start the loopback send queue proxy and set MUX_SEND_PROXY_PORT.")
        }
        guard let user = env["MUX_SEND_TEST_USER"], user.hasPrefix("@w"), user.hasSuffix(":mux.test"),
              let password = env["MUX_SEND_TEST_PASSWORD"] else {
            throw XCTSkip("Set the credentials of a fresh synthetic mux.test user.")
        }
        port = given
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        try await control("pass")
        let account = try await MatrixAccount.signIn(homeserver: "http://127.0.0.1:\(port)", user: user, password: password,
                                                     deviceName: "chat marks test", storeDirectory: folder.appendingPathComponent("store"))
        addTeardownBlock {
            try await self.control("pass")
            try await account.signOut()
        }
        _ = try await account.rooms()
        var rooms: [String] = []
        for i in 0..<count { rooms.append(try await account.createRoom(name: "chat marks \(i)")) }
        for _ in 0..<200 {
            let known = Set(try await account.rooms().map(\.id))
            if rooms.allSatisfy(known.contains) { return (account, rooms, folder) }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("the new rooms did not sync")
        throw CancellationError()
    }

    /// the server's marks once a late save has landed and was put right.
    private func expectArchived(_ account: MatrixAccount, _ rooms: Set<String>) async throws {
        var archived = Set<String>()
        for _ in 0..<20 {
            archived = Set(try await saved(account).archived.keys)
            if archived == rooms { break }
            try await Task.sleep(for: .milliseconds(500))
        }
        XCTAssertEqual(archived, rooms)
    }

    private func archivedRooms(_ account: MatrixAccount) async throws -> Set<String> {
        Set(try await account.rooms().filter(\.isArchived).map(\.id))
    }

    /// the marks' event past the proxy, as another device reads and writes it.
    private func request(_ account: MatrixAccount) throws -> URLRequest {
        let session = try account.savedSession()
        let url = "http://127.0.0.1:8008/_matrix/client/v3/user/\(session.userId)/account_data/\(ChatMarks.type)"
        var request = URLRequest(url: try XCTUnwrap(URL(string: url)))
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func saved(_ account: MatrixAccount) async throws -> ChatMarks {
        ChatMarks(json: String(decoding: try await URLSession.shared.data(for: request(account)).0, as: UTF8.self))
    }

    private func save(_ account: MatrixAccount, _ content: [String: Any]) async throws {
        var request = try request(account)
        request.httpMethod = "PUT"
        request.httpBody = try JSONSerialization.data(withJSONObject: content)
        let (_, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    }

    private func control(_ path: String) async throws {
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/fixture/\(path)"))
        let (_, response) = try await URLSession.shared.data(from: url)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    }

    private func assertThrows(_ what: String = "", _ work: () async throws -> Void) async {
        do { try await work(); XCTFail("an unsaved change was reported as saved \(what)") } catch {}
    }
}
