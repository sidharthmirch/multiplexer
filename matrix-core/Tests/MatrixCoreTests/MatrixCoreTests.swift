import MatrixCore
import UIKit
import XCTest

/// Talks to a real homeserver. `scripts/test-matrix-core.sh` passes the account
/// (its password from the Mac's Keychain); without it the test is skipped.
final class MatrixCoreTests: XCTestCase {
    private let roomName = "Multiplexer test"
    private let encryptedRoomName = "Multiplexer encrypted test"
    private let twoPersonRoomName = "Multiplexer two-person test"
    private let mediaRoomName = "Multiplexer media test"

    // FRESH DEVICE: its point is signing in and a second, new device.
    func testSignInSendAndReadBackOnANewDevice() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"], !password.isEmpty else {
            throw XCTSkip("MATRIX_TEST_USER and MATRIX_TEST_PASSWORD are not set")
        }
        let homeserver = env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org"
        let text = "Multiplexer test \(UUID().uuidString)"

        // the first device finds or makes the test room, sends, and signs out.
        let first = try await signInTestDevice(homeserver, user, password)
        let rooms = try await first.rooms()
        let existing = rooms.first { $0.name == roomName }?.id
        let roomId: String
        if let existing { roomId = existing } else { roomId = try await first.createRoom(name: roomName) }
        try await first.sendAndWait(roomId: roomId, text: text)
        try await first.signOut()

        // a second device with an empty store must get both from the server.
        let second = try await signInTestDevice(homeserver, user, password)
        let seen = try await second.rooms()
        XCTAssertTrue(seen.contains { $0.id == roomId && $0.name == roomName }, "rooms: \(seen.map(\.name))")
        // the first list shows at the sync's first answer, while the sdk still reads the newest messages:
        // the previews follow in under a second.
        var summary = seen.first { $0.id == roomId }
        let start = Date()
        while summary?.lastMessage != text, Date().timeIntervalSince(start) < 5 {
            try await Task.sleep(nanoseconds: 100_000_000)
            summary = try await second.rooms().first { $0.id == roomId }
        }
        XCTAssertEqual(summary?.lastMessage, text)
        XCTAssertEqual(summary?.lastIsOwn, true)
        XCTAssertGreaterThan(summary?.lastTimestamp ?? 0, 0)
        let messages = try await second.messages(roomId: roomId, limit: 20)
        XCTAssertEqual(messages.last?.body, text, "messages: \(messages.map(\.body))")
        XCTAssertEqual(messages.last?.isOwn, true)
        try await second.signOut()
    }

    /// Sends MATRIX_TEST_FILL numbered messages to the test room, so the app has a long chat
    /// to show (only its last 20, opened at the newest). Runs only when that variable is set.
    func testFillTheTestRoom() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let count = Int(env["MATRIX_TEST_FILL"] ?? ""), count > 0,
              let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"], !password.isEmpty else {
            throw XCTSkip("MATRIX_TEST_FILL is not set")
        }
        let account = try await signIn(env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org", user, password)
        let rooms = try await account.rooms()
        let roomId = try await testRoom(account, rooms)
        for n in 1...count {
            try await account.sendAndWait(roomId: roomId, text: "Fill \(n) of \(count)", timeout: 120)
        }
        try await account.signOut()
    }

    func testAnOpenChatSeesAMessageFromAnotherDevice() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"], !password.isEmpty else {
            throw XCTSkip("MATRIX_TEST_USER and MATRIX_TEST_PASSWORD are not set")
        }
        let homeserver = env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org"
        let reader = try await signIn(homeserver, user, password)
        let changes = Changes()
        reader.onChange { changes.add($0) }
        let rooms = try await reader.rooms()
        let roomId = try await testRoom(reader, rooms)
        let opened = try await reader.messages(roomId: roomId, limit: 20)
        // a chat opened again reads its live timeline: no paging back, no wait.
        let again = Date()
        _ = try await reader.messages(roomId: roomId, limit: 20)
        XCTAssertLessThan(Date().timeIntervalSince(again), 0.3)

        let writer = try await signIn(homeserver, user, password)
        let text = "Live \(UUID().uuidString)"
        _ = try await writer.rooms()
        try await writer.sendAndWait(roomId: roomId, text: text)
        try await writer.signOut()

        // the reader asks again, as the app does when told; it must not page back.
        let start = Date()
        var last = try await reader.messages(roomId: roomId, limit: 20).last?.body
        while last != text, Date().timeIntervalSince(start) < 10 {
            try await Task.sleep(nanoseconds: 200_000_000)
            last = try await reader.messages(roomId: roomId, limit: 20).last?.body
        }
        XCTAssertEqual(last, text)
        // the new message is added; none that the chat showed is dropped.
        let now = try await reader.messages(roomId: roomId, limit: 20)
        XCTAssertEqual(Array(now.prefix(opened.count)).map(\.id), opened.map(\.id))
        XCTAssertEqual(now.count, opened.count + 1)
        print("the open chat had the new message after \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
        // the room with the newest message comes first in the list.
        var first = try await reader.rooms().first?.id
        while first != roomId, Date().timeIntervalSince(start) < 15 {
            try await Task.sleep(nanoseconds: 300_000_000)
            first = try await reader.rooms().first?.id
        }
        XCTAssertEqual(first, roomId, "the room with the newest message is not first")
        XCTAssertTrue(changes.seen(.room(roomId)), "no change event for the open chat")
        XCTAssertTrue(changes.seen(.rooms), "no change event for the room list")
        let summary = try await reader.rooms().first { $0.id == roomId }
        XCTAssertEqual(summary?.lastMessage, text)
        try await reader.signOut()
    }

    func testIdenticalSendsReturnTheirOwnLocalEchoIds() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"], !password.isEmpty else {
            throw XCTSkip("test credentials are not set")
        }
        let account = try await signIn(env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org", user, password)
        let roomId = try await testRoom(account, account.rooms())
        // a new device's sync still catches up, which can replace the row of a send: these go once one has arrived.
        try await account.sendAndWait(roomId: roomId, text: "Before the identical sends")
        _ = try await opened(account, roomId) { !$0.settling }
        let text = "Identical send \(UUID().uuidString)"
        async let first: String? = account.send(roomId: roomId, text: text)
        async let second: String? = account.send(roomId: roomId, text: text)
        let (a, b) = try await (first, second)
        XCTAssertNotNil(a)
        XCTAssertNotNil(b)
        XCTAssertNotEqual(a, b)
        let messages = try await opened(account, roomId) { chat in [a, b].allSatisfy { id in chat.messages.contains { $0.presentationId == id } } }
        // a sent row's id is its event; its presentation id stays the one the send returned.
        XCTAssertEqual(messages.first { $0.presentationId == a }?.body, text)
        XCTAssertEqual(messages.first { $0.presentationId == b }?.body, text)
        try await account.signOut()
    }

    func testASentMessageShowsAtOnceThenSentAndARefusedOneFails() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"], !password.isEmpty else {
            throw XCTSkip("MATRIX_TEST_USER and MATRIX_TEST_PASSWORD are not set")
        }
        let account = try await signIn(env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org", user, password)
        let rooms = try await account.rooms()
        let roomId = try await testRoom(account, rooms)
        _ = try await account.messages(roomId: roomId, limit: 20)

        // a message shows at once, then as sent, under the same id.
        let text = "Send state \(UUID().uuidString)"
        let echoId = try await account.send(roomId: roomId, text: text)
        let queued = try await mine(account, roomId, text, within: 5)
        let sent = try await mine(account, roomId, text, within: 15) { $0.sendState == .sent }
        XCTAssertEqual(sent.id, sent.eventId)
        XCTAssertEqual(sent.presentationId, queued.presentationId, "the message lost its identity when it was sent")
        XCTAssertEqual(echoId, sent.presentationId)

        // a message over the spec's 65,536-byte event limit is refused, and shows as failed.
        let tooLarge = String(repeating: "x", count: 70_000)
        let failedId = try await account.send(roomId: roomId, text: tooLarge)
        let failed = try await mine(account, roomId, tooLarge, within: 20) { $0.sendState == .failed }
        XCTAssertEqual(failedId, failed.id)
        // retrying it does not throw; the server refuses it again.
        try await account.retry(roomId: roomId, messageId: failed.id)
        let again = try await mine(account, roomId, tooLarge, within: 20) { $0.sendState == .failed }
        XCTAssertEqual(again.id, failed.id)
        // discarding it removes it from the chat; discarding a sent message does nothing.
        try await account.discard(roomId: roomId, messageId: failed.id)
        try await account.discard(roomId: roomId, messageId: sent.id)
        let start = Date()
        var left = try await account.messages(roomId: roomId, limit: 20)
        while left.contains(where: { $0.id == failed.id }), Date().timeIntervalSince(start) < 10 {
            try await Task.sleep(nanoseconds: 100_000_000)
            left = try await account.messages(roomId: roomId, limit: 20)
        }
        XCTAssertFalse(left.contains { $0.id == failed.id }, "the failed message is still in the chat")
        XCTAssertTrue(left.contains { $0.id == sent.id && $0.sendState == .sent }, "the sent message was touched")
        try await account.signOut()
    }

    /// The newest own message with this text, once it matches `done`.
    private func mine(_ account: MatrixAccount, _ roomId: String, _ text: String, within seconds: TimeInterval,
                      _ done: (Message) -> Bool = { _ in true }) async throws -> Message {
        let start = Date()
        while true {
            let found = try await account.messages(roomId: roomId, limit: 20).last { $0.isOwn && $0.body == text }
            if let found, done(found) { return found }
            if Date().timeIntervalSince(start) > seconds {
                throw MatrixCoreError.timedOut("message \(text.prefix(20)): \(found.map { "\($0.sendState)" } ?? "none")")
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    func testAPhotoMessageHasItsSizeAndDownloads() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"], !password.isEmpty else {
            throw XCTSkip("MATRIX_TEST_USER and MATRIX_TEST_PASSWORD are not set")
        }
        let account = try await signIn(env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org", user, password)
        let rooms = try await account.rooms()
        let roomId = try await testRoom(account, rooms)
        _ = try await account.messages(roomId: roomId, limit: 20)

        // a portrait photo, sent as another client would: uploaded, then an m.image event.
        let caption = "Photo \(UUID().uuidString)"
        let jpeg = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 900), format: {
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).jpegData(withCompressionQuality: 0.8) { c in
            UIColor.systemTeal.setFill(); c.fill(CGRect(x: 0, y: 0, width: 600, height: 900))
        }
        try await sendPhoto(jpeg, width: 600, height: 900, caption: caption, roomId: roomId, session: try account.savedSession())

        let start = Date()
        var photo = try await account.messages(roomId: roomId, limit: 20).last { $0.body == caption }
        while photo == nil, Date().timeIntervalSince(start) < 15 {
            try await Task.sleep(nanoseconds: 200_000_000)
            photo = try await account.messages(roomId: roomId, limit: 20).last { $0.body == caption }
        }
        let found = try XCTUnwrap(photo, "the photo message did not arrive")
        XCTAssertEqual(found.image?.width, 600)
        XCTAssertEqual(found.image?.height, 900)

        let directory = freshDirectory()
        let thumbnail = try await account.imageFile(roomId: roomId, messageId: found.id, full: false, directory: directory)
        let full = try await account.imageFile(roomId: roomId, messageId: found.id, full: true, directory: directory)
        let small = try XCTUnwrap(UIImage(contentsOfFile: thumbnail.path), "the thumbnail is not a picture")
        let large = try XCTUnwrap(UIImage(contentsOfFile: full.path), "the full file is not a picture")
        XCTAssertEqual(large.size, CGSize(width: 600, height: 900))
        XCTAssertLessThanOrEqual(max(small.size.width, small.size.height), 900)
        XCTAssertEqual(small.size.width / small.size.height, 600.0 / 900.0, accuracy: 0.02)
        // a second call finds the file and downloads nothing.
        let written = try FileManager.default.attributesOfItem(atPath: full.path)[.modificationDate] as? Date
        _ = try await account.imageFile(roomId: roomId, messageId: found.id, full: true, directory: directory)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: full.path)[.modificationDate] as? Date, written)
        try await account.signOut()
    }

    func testARoomPictureShowsInTheListAndDownloads() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"], !password.isEmpty else {
            throw XCTSkip("MATRIX_TEST_USER and MATRIX_TEST_PASSWORD are not set")
        }
        let account = try await signIn(env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org", user, password)
        let rooms = try await account.rooms()
        let roomId = try await testRoom(account, rooms)
        let before = rooms.first { $0.id == roomId }?.avatarName ?? ""

        // a new picture for the test room, set as another client would.
        let jpeg = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400), format: {
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).jpegData(withCompressionQuality: 0.8) { c in
            UIColor.systemOrange.setFill(); c.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
        }
        let session = try account.savedSession()
        let uri = try await upload(jpeg, session: session)
        try await putState(["url": uri], type: "m.room.avatar", roomId: roomId, session: session)

        let start = Date()
        var name = before
        while name == before, Date().timeIntervalSince(start) < 15 {
            try await Task.sleep(nanoseconds: 300_000_000)
            name = try await account.rooms().first { $0.id == roomId }?.avatarName ?? ""
        }
        XCTAssertNotEqual(name, before, "the room's summary did not get the new picture")
        XCTAssertFalse(name.isEmpty)
        let downloaded = try await account.avatarFile(roomId: roomId, directory: freshDirectory())
        let file = try XCTUnwrap(downloaded)
        XCTAssertEqual(file.lastPathComponent, name)
        let picture = try XCTUnwrap(UIImage(contentsOfFile: file.path), "the room picture is not a picture")
        XCTAssertLessThanOrEqual(max(picture.size.width, picture.size.height), 400)
    }

    func testABridgedDirectChatUsesTheOtherMembersProfilePicture() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"],
              let otherUser = env["MATRIX_TEST_USER2"], let otherPassword = env["MATRIX_TEST_PASSWORD2"], !otherPassword.isEmpty else {
            throw XCTSkip("two test accounts required")
        }
        let home = env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org"
        let reader = try await testAccount(home, user, password)
        let writer = try await testAccount(home, otherUser, otherPassword)
        let session = try reader.savedSession(), otherSession = try writer.savedSession()
        func api(_ method: String, _ path: [String], _ body: [String: Any], _ saved: SavedSession) async throws -> [String: Any] {
            var url = URL(string: saved.homeserverUrl)!.appendingPathComponent("_matrix/client/v3")
            for component in path { url.appendPathComponent(component) }
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.setValue("Bearer " + saved.accessToken, forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            for attempt in 0..<4 {
                let (data, response) = try await URLSession.shared.data(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode
                let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
                if code == 429, attempt < 3 {
                    let wait = (json["retry_after_ms"] as? NSNumber)?.doubleValue ?? 5000
                    try await Task.sleep(nanoseconds: UInt64(max(1000, wait) * 1_000_000))
                    continue
                }
                XCTAssertEqual(code, 200)
                return json
            }
            throw CancellationError()
        }
        let created = try await api("POST", ["createRoom"], ["name": "Profile picture regression", "preset": "private_chat", "invite": [otherUser],
            "initial_state": [["type": "io.element.functional_members", "state_key": "", "content": ["service_members": [user]]]]], session)
        let room = try XCTUnwrap(created["room_id"] as? String)
        _ = try await api("POST", ["join", room], [:], otherSession)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 80)).jpegData(withCompressionQuality: 0.8) { context in
            UIColor.systemIndigo.setFill(); context.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
        }
        let uri = try await upload(image, session: otherSession)
        _ = try await api("PUT", ["rooms", room, "state", "m.room.member", otherUser], ["membership": "join", "displayname": "Test Sender", "avatar_url": uri], otherSession)
        // keep the profile event outside the initial recent-message window.
        for index in 0..<24 {
            _ = try await api("PUT", ["rooms", room, "send", "m.room.message", UUID().uuidString],
                              ["msgtype": "m.text", "body": "Avatar regression outgoing \(index)"], session)
        }
        // a new install must resolve the picture without visiting the members screen.
        let viewer = try await signInTestDevice(home, user, password)
        let deadline = Date().addingTimeInterval(20)
        var summary: RoomSummary?
        repeat {
            summary = try await viewer.rooms().first { $0.id == room }
            if summary?.isOneToOne == true { break }
            try await Task.sleep(nanoseconds: 200_000_000)
        } while Date() < deadline
        XCTAssertEqual(summary?.isOneToOne, true, "bridge-style one-to-one room must use person semantics")
        let avatarDeadline = Date().addingTimeInterval(20)
        repeat {
            summary = try await viewer.rooms().first { $0.id == room }
            if !(summary?.avatarName.isEmpty ?? true) { break }
            try await Task.sleep(nanoseconds: 200_000_000)
        } while Date() < avatarDeadline
        let picture = try await viewer.avatarFile(roomId: room, directory: freshDirectory())
        XCTAssertNotNil(picture, "the chat has a member profile picture but shows initials")
        XCTAssertFalse(summary?.avatarName.isEmpty ?? true, "the inbox must request that picture")
        let members = try await viewer.chatMembers(roomId: room)
        XCTAssertEqual(members.first { $0.userId == otherUser }?.pictureUrl, uri, "the member really has an avatar")
        let detail = try await viewer.chatInfo(roomId: room)
        XCTAssertEqual(detail.pictureUrl, uri, "chat info must use the same profile image")
        let large = try await viewer.chatPicture(roomId: room, directory: freshDirectory())
        XCTAssertNotNil(large)
        _ = try await api("PUT", ["rooms", room, "state", "io.element.functional_members"], ["service_members": []], session)
        let groupDeadline = Date().addingTimeInterval(15)
        while Date() < groupDeadline {
            summary = try await viewer.rooms().first { $0.id == room }
            if summary?.isOneToOne == false { break }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        XCTAssertEqual(summary?.isOneToOne, false)
        let groupPicture = try await viewer.avatarFile(roomId: room, directory: freshDirectory())
        XCTAssertNil(groupPicture, "a group must not borrow one members profile image")
    }

    private func upload(_ jpeg: Data, session: SavedSession) async throws -> String {
        var upload = URLRequest(url: URL(string: session.homeserverUrl)!.appendingPathComponent("_matrix/media/v3/upload"))
        upload.httpMethod = "POST"
        upload.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        upload.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        let (uploaded, _) = try await URLSession.shared.upload(for: upload, from: jpeg)
        return try XCTUnwrap((try JSONSerialization.jsonObject(with: uploaded) as? [String: Any])?["content_uri"] as? String)
    }

    private func putState(_ content: [String: Any], type: String, roomId: String, session: SavedSession) async throws {
        var put = URLRequest(url: URL(string: session.homeserverUrl)!.appendingPathComponent("_matrix/client/v3/rooms")
            .appendingPathComponent(roomId).appendingPathComponent("state").appendingPathComponent(type))
        put.httpMethod = "PUT"
        put.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        put.setValue("application/json", forHTTPHeaderField: "Content-Type")
        put.httpBody = try JSONSerialization.data(withJSONObject: content)
        let (_, response) = try await URLSession.shared.data(for: put)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    }

    /// Uploads a jpeg and sends it as an m.image event, through the client-server api.
    private func sendPhoto(_ jpeg: Data, width: Int, height: Int, caption: String, roomId: String, session: SavedSession) async throws {
        let base = URL(string: session.homeserverUrl)!
        var upload = URLRequest(url: base.appendingPathComponent("_matrix/media/v3/upload"))
        upload.httpMethod = "POST"
        upload.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        upload.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        let (uploaded, _) = try await URLSession.shared.upload(for: upload, from: jpeg)
        let uri = try XCTUnwrap((try JSONSerialization.jsonObject(with: uploaded) as? [String: Any])?["content_uri"] as? String)
        var send = URLRequest(url: base.appendingPathComponent("_matrix/client/v3/rooms").appendingPathComponent(roomId)
            .appendingPathComponent("send/m.room.message").appendingPathComponent(UUID().uuidString))
        send.httpMethod = "PUT"
        send.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        send.setValue("application/json", forHTTPHeaderField: "Content-Type")
        send.httpBody = try JSONSerialization.data(withJSONObject: [
            "msgtype": "m.image", "url": uri, "body": caption, "filename": "photo.jpg",
            "info": ["w": width, "h": height, "mimetype": "image/jpeg", "size": jpeg.count],
        ])
        let (_, response) = try await URLSession.shared.data(for: send)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    }

    func testAnEncryptedRoomShowsANewMessageAsText() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"], !password.isEmpty else {
            throw XCTSkip("MATRIX_TEST_USER and MATRIX_TEST_PASSWORD are not set")
        }
        let homeserver = env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org"
        let reader = try await signIn(homeserver, user, password)
        print("recovery on this account: \(await reader.recoveryStatus())")
        let rooms = try await reader.rooms()
        let roomId: String
        if let existing = rooms.first(where: { $0.name == encryptedRoomName })?.id {
            roomId = existing
        } else {
            roomId = try await reader.createRoom(name: encryptedRoomName, encrypted: true)
        }
        _ = try await reader.messages(roomId: roomId, limit: 20)

        // another device sends after the reader signed in, so it shares the key with the reader.
        let writer = try await signIn(homeserver, user, password)
        _ = try await writer.rooms()
        let text = "Encrypted \(UUID().uuidString)"
        try await writer.sendAndWait(roomId: roomId, text: text)

        let start = Date()
        var seen = try await reader.messages(roomId: roomId, limit: 20).last { $0.isOwn }
        while seen?.body != text, Date().timeIntervalSince(start) < 20 {
            try await Task.sleep(nanoseconds: 300_000_000)
            seen = try await reader.messages(roomId: roomId, limit: 20).last { $0.isOwn }
        }
        XCTAssertEqual(seen?.body, text, "the reader shows \(seen?.waitingForKey == true ? "a message waiting for its key" : "nothing")")
        XCTAssertEqual(seen?.waitingForKey, false)
        print("the reader showed the encrypted message after \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
    }

    /// A room whose newest events are almost all ones the chat does not show (as a bridge's
    /// member renames make): a new device still opens it with its messages, not empty.
    func testAChatUnderManyHiddenEventsOpensWithItsMessages() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"], !password.isEmpty else {
            throw XCTSkip("MATRIX_TEST_USER and MATRIX_TEST_PASSWORD are not set")
        }
        let homeserver = env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org"
        let writer = try await signIn(homeserver, user, password)
        _ = try await writer.rooms(timeout: 120)
        let name = "Multiplexer hidden events test"
        let existing = try await writer.rooms(timeout: 120).first { $0.name == name }?.id
        let roomId: String
        if let existing { roomId = existing } else { roomId = try await writer.createRoom(name: name) }
        let text = "Under the topics \(UUID().uuidString)"
        try await writer.sendAndWait(roomId: roomId, text: text)
        // 120 topic changes after it, more than the 100 events a chat paged at first: state events
        // the chat does not show as messages.
        let session = try writer.savedSession()
        for n in 1...120 {
            for _ in 0..<10 {
                var request = URLRequest(url: URL(string: session.homeserverUrl)!.appendingPathComponent("_matrix/client/v3/rooms")
                    .appendingPathComponent(roomId).appendingPathComponent("state/m.room.topic"))
                request.httpMethod = "PUT"
                request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: ["topic": "Topic \(n)"])
                let (data, _) = try await URLSession.shared.data(for: request)
                let reply = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
                if reply["event_id"] != nil { break }
                try await Task.sleep(nanoseconds: UInt64((reply["retry_after_ms"] as? Int) ?? 500) * 1_000_000)
            }
        }
        // a new device: its timeline starts from the room's newest events.
        let reader = try await signIn(homeserver, user, password)
        _ = try await reader.rooms(timeout: 120)
        let shown = try await reader.messages(roomId: roomId, limit: 20)
        XCTAssertTrue(shown.contains { $0.body == text }, "the chat opened with \(shown.count) messages")
    }

    func testASpaceIsNotAChat() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"], !password.isEmpty else {
            throw XCTSkip("MATRIX_TEST_USER and MATRIX_TEST_PASSWORD are not set")
        }
        let account = try await signIn(env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org", user, password)
        _ = try await account.rooms()
        // a space, made as another client would (createRoom has no space option).
        let session = try account.savedSession()
        var create = URLRequest(url: URL(string: session.homeserverUrl)!.appendingPathComponent("_matrix/client/v3/createRoom"))
        create.httpMethod = "POST"
        create.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        create.setValue("application/json", forHTTPHeaderField: "Content-Type")
        create.httpBody = try JSONSerialization.data(withJSONObject: [
            "name": "Multiplexer test space", "preset": "private_chat", "creation_content": ["type": "m.space"],
        ])
        let (created, _) = try await URLSession.shared.data(for: create)
        let spaceId = try XCTUnwrap((try JSONSerialization.jsonObject(with: created) as? [String: Any])?["room_id"] as? String)
        addTeardownBlock {
            var leave = URLRequest(url: URL(string: session.homeserverUrl)!.appendingPathComponent("_matrix/client/v3/rooms")
                .appendingPathComponent(spaceId).appendingPathComponent("leave"))
            leave.httpMethod = "POST"
            leave.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
            leave.setValue("application/json", forHTTPHeaderField: "Content-Type")
            leave.httpBody = Data("{}".utf8)
            _ = try? await URLSession.shared.data(for: leave)
        }

        // opening the space waits until it has reached this device; the list leaves it out.
        _ = try await account.messages(roomId: spaceId, limit: 1)
        let roomId = try await testRoom(account, try await account.rooms())
        let listed = try await account.rooms()
        XCTAssertFalse(listed.contains { $0.id == spaceId }, "the space shows as a chat")
        XCTAssertTrue(listed.contains { $0.id == roomId })
    }

    func testUnreadMessagesCountUntilRead() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"], !password.isEmpty,
              let user2 = env["MATRIX_TEST_USER2"], let password2 = env["MATRIX_TEST_PASSWORD2"], !password2.isEmpty else {
            throw XCTSkip("two test users are needed (MATRIX_TEST_USER2 and MATRIX_TEST_PASSWORD2)")
        }
        let homeserver = env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org"
        let reader = try await signIn(homeserver, user, password)
        let sender = try await signIn(homeserver, user2, password2)

        // a room the two share, made on the first run.
        let rooms = try await reader.rooms()
        let roomId: String
        if let id = rooms.first(where: { $0.name == twoPersonRoomName })?.id { roomId = id }
        else { roomId = try await reader.createRoom(name: twoPersonRoomName) }
        try await post("invite", ["user_id": user2], roomId: roomId, session: try reader.savedSession())
        try await post("join", [:], roomId: roomId, session: try sender.savedSession())
        _ = try await sender.rooms()
        _ = try await reader.messages(roomId: roomId, limit: 20)
        try await reader.markRead(roomId: roomId)

        // another person's message counts as unread...
        try await sender.sendAndWait(roomId: roomId, text: "Unread \(UUID().uuidString)")
        let unread = try await unreadCount(reader, roomId, until: { $0 >= 1 })
        XCTAssertGreaterThanOrEqual(unread, 1)
        // ...until the reader marks the room read, on this device and on a new one.
        try await reader.markRead(roomId: roomId)
        let read = try await unreadCount(reader, roomId, until: { $0 == 0 })
        XCTAssertEqual(read, 0)
        let other = try await signIn(homeserver, user, password)
        let elsewhere = try await unreadCount(other, roomId, until: { $0 == 0 })
        XCTAssertEqual(elsewhere, 0, "the read receipt did not reach the server")
    }

    func testAReplyQuotesItsMessageAndReactionsCount() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"], !password.isEmpty,
              let user2 = env["MATRIX_TEST_USER2"], let password2 = env["MATRIX_TEST_PASSWORD2"], !password2.isEmpty else {
            throw XCTSkip("two test users are needed (MATRIX_TEST_USER2 and MATRIX_TEST_PASSWORD2)")
        }
        let homeserver = env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org"
        let reader = try await signIn(homeserver, user, password)
        let sender = try await signIn(homeserver, user2, password2)
        let rooms = try await reader.rooms()
        let roomId = try XCTUnwrap(rooms.first { $0.name == twoPersonRoomName }?.id,
                                   "the two-person room comes from testUnreadMessagesCountUntilRead")
        _ = try await sender.rooms()

        // the reader asks; the other person answers it and reacts to it.
        let question = "Question \(UUID().uuidString)"
        try await reader.sendAndWait(roomId: roomId, text: question)
        let asked = try await message(sender, roomId, within: 15) { $0.body == question }
        let answer = "Answer \(UUID().uuidString)"
        try await sender.send(roomId: roomId, text: answer, replyTo: asked.id)
        try await sender.toggleReaction(roomId: roomId, messageId: asked.id, key: "👍")

        // the person who answered sees the quote on their own reply too.
        let sent = try await message(sender, roomId, within: 15) { $0.body == answer && $0.reply?.body == question }
        XCTAssertEqual(sent.reply?.isOwn, false)
        let reply = try await message(reader, roomId, within: 15) { $0.body == answer && $0.reply?.body == question }
        XCTAssertEqual(reply.reply?.isOwn, true, "the quoted message is the reader's own")
        XCTAssertTrue(reply.reply?.eventId.hasPrefix("$") ?? false, "the quote names its message's event, so a tap can go to it")
        XCTAssertFalse(reply.reply?.senderName.isEmpty ?? true)
        XCTAssertFalse(reply.isEdited)
        let liked = try await message(reader, roomId, within: 15) { $0.body == question && !$0.reactions.isEmpty }
        XCTAssertEqual(liked.reactions.map { "\($0.key) \($0.count) \($0.isMine)" }, ["👍 1 false"])

        // the reader's own reaction with the same emoji counts as theirs; again takes it back.
        try await reader.toggleReaction(roomId: roomId, messageId: liked.id, key: "👍")
        let both = try await message(reader, roomId, within: 15) { $0.id == liked.id && $0.reactions.first?.count == 2 }
        XCTAssertEqual(both.reactions.map { "\($0.key) \($0.count) \($0.isMine)" }, ["👍 2 true"])
        try await reader.toggleReaction(roomId: roomId, messageId: liked.id, key: "👍")
        let back = try await message(reader, roomId, within: 15) { $0.id == liked.id && $0.reactions.first?.count == 1 }
        XCTAssertEqual(back.reactions.first?.isMine, false)
    }

    /// A reply to a message older than what the chat loads shows its quote: the timeline does not
    /// hold that message, so MatrixCore asks the sdk to load it. (Until 2026-11-02 it asked with the
    /// quoted message's id, not the reply's, and the quote stayed empty.)
    func testAReplyToAnOldMessageShowsItsQuote() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"], !password.isEmpty,
              let user2 = env["MATRIX_TEST_USER2"], let password2 = env["MATRIX_TEST_PASSWORD2"], !password2.isEmpty else {
            throw XCTSkip("two test users are needed (MATRIX_TEST_USER2 and MATRIX_TEST_PASSWORD2)")
        }
        let homeserver = env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org"
        let sender = try await signIn(homeserver, user2, password2)
        let rooms = try await sender.rooms()
        let roomId = try XCTUnwrap(rooms.first { $0.name == twoPersonRoomName }?.id,
                                   "the two-person room comes from testUnreadMessagesCountUntilRead")

        // the other person answers the room's first message, which no chat loads when it opens.
        let session = try sender.savedSession()
        let first = try await firstTextMessage(roomId: roomId, session: session)
        let answer = "Answers the first message \(UUID().uuidString)"
        try await sendText(answer, replyTo: first.eventId, roomId: roomId, session: session)

        let reader = try await signIn(homeserver, user, password)
        _ = try await reader.rooms()
        let reply = try await message(reader, roomId, within: 20) { $0.body == answer && $0.reply?.body == first.body }
        XCTAssertFalse(reply.reply?.senderName.isEmpty ?? true)
    }

    /// A draft is kept in the account's store with the message it answers, by its event id; empty, or once sent, it goes.
    func testADraftKeepsItsTextAndReplyUntilSent() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"], !password.isEmpty else {
            throw XCTSkip("MATRIX_TEST_USER and MATRIX_TEST_PASSWORD are not set")
        }
        let account = try await signIn(env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org", user, password)
        let rooms = try await account.rooms()
        let roomId = try XCTUnwrap(rooms.first { $0.name == twoPersonRoomName }?.id,
                                   "the two-person room comes from testUnreadMessagesCountUntilRead")

        // a reply to a message the chat shows.
        let shown = try await account.messages(roomId: roomId, limit: 20)
        let target = try XCTUnwrap(shown.last { !$0.body.isEmpty && $0.image == nil })
        let text = "Draft \(UUID().uuidString)"
        try await account.saveDraft(roomId: roomId, text: text, replyTo: target.id)
        let kept = try await account.draft(roomId: roomId)
        XCTAssertEqual(kept?.text, text)
        XCTAssertEqual(kept?.reply?.messageId, target.eventId)
        XCTAssertEqual(kept?.reply?.body, target.body)
        XCTAssertEqual(kept?.reply?.isOwn, target.isOwn)

        // a reply to the room's first message, which the chat has not loaded: named by its event id.
        let first = try await firstTextMessage(roomId: roomId, session: try account.savedSession())
        try await account.saveDraft(roomId: roomId, text: text, replyTo: first.eventId)
        let older = try await account.draft(roomId: roomId)
        XCTAssertEqual(older?.reply?.messageId, first.eventId)
        XCTAssertEqual(older?.reply?.body, first.body)
        XCTAssertFalse(older?.reply?.senderName.isEmpty ?? true)

        // nothing left to keep removes it; a sent message removes it too.
        try await account.saveDraft(roomId: roomId, text: "", replyTo: nil)
        let none = try await account.draft(roomId: roomId)
        XCTAssertNil(none)
        try await account.saveDraft(roomId: roomId, text: text)
        try await account.sendAndWait(roomId: roomId, text: text)
        let afterSend = try await account.draft(roomId: roomId)
        XCTAssertNil(afterSend)
    }

    /// The room's first text message, through the client-server api.
    private func firstTextMessage(roomId: String, session: SavedSession) async throws -> (eventId: String, body: String) {
        var url = URLComponents(url: URL(string: session.homeserverUrl)!.appendingPathComponent("_matrix/client/v3/rooms")
            .appendingPathComponent(roomId).appendingPathComponent("messages"), resolvingAgainstBaseURL: false)!
        url.queryItems = [URLQueryItem(name: "dir", value: "f"), URLQueryItem(name: "limit", value: "100")]
        var request = URLRequest(url: url.url!)
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        let (data, _) = try await URLSession.shared.data(for: request)
        let chunk = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["chunk"] as? [[String: Any]] ?? []
        let event = try XCTUnwrap(chunk.first {
            $0["type"] as? String == "m.room.message" && ($0["content"] as? [String: Any])?["msgtype"] as? String == "m.text"
        }, "the room has no text message at its start")
        return (try XCTUnwrap(event["event_id"] as? String), try XCTUnwrap((event["content"] as? [String: Any])?["body"] as? String))
    }

    /// Sends a text that answers `replyTo` (an event id), through the client-server api.
    private func sendText(_ text: String, replyTo: String, roomId: String, session: SavedSession) async throws {
        var send = URLRequest(url: URL(string: session.homeserverUrl)!.appendingPathComponent("_matrix/client/v3/rooms")
            .appendingPathComponent(roomId).appendingPathComponent("send/m.room.message").appendingPathComponent(UUID().uuidString))
        send.httpMethod = "PUT"
        send.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        send.setValue("application/json", forHTTPHeaderField: "Content-Type")
        send.httpBody = try JSONSerialization.data(withJSONObject: [
            "msgtype": "m.text", "body": text, "m.relates_to": ["m.in_reply_to": ["event_id": replyTo]],
        ])
        let (_, response) = try await URLSession.shared.data(for: send)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    }

    func testAPhotoAndAFileReachTheOtherPersonAndARefusedUploadFails() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"], !password.isEmpty,
              let user2 = env["MATRIX_TEST_USER2"], let password2 = env["MATRIX_TEST_PASSWORD2"], !password2.isEmpty else {
            throw XCTSkip("two test users are needed (MATRIX_TEST_USER2 and MATRIX_TEST_PASSWORD2)")
        }
        let homeserver = env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org"
        let sender = try await signIn(homeserver, user, password)
        let reader = try await signIn(homeserver, user2, password2)
        // a room the two share for photos and files, made on the first run.
        let rooms = try await sender.rooms()
        let roomId: String
        if let id = rooms.first(where: { $0.name == mediaRoomName })?.id { roomId = id }
        else { roomId = try await sender.createRoom(name: mediaRoomName) }
        try await post("invite", ["user_id": user2], roomId: roomId, session: try sender.savedSession())
        try await post("join", [:], roomId: roomId, session: try reader.savedSession())
        _ = try await reader.rooms()
        _ = try await sender.messages(roomId: roomId, limit: 20)
        _ = try await reader.messages(roomId: roomId, limit: 20)
        let folder = freshDirectory()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        // a portrait photo with its own thumbnail and a caption: it shows at once, then sent.
        let photo = folder.appendingPathComponent("Portrait.jpg"), small = folder.appendingPathComponent("Portrait-thumbnail.jpg")
        try jpeg(width: 600, height: 900, .systemTeal).write(to: photo)
        try jpeg(width: 200, height: 300, .systemPink).write(to: small)
        let caption = "Media \(UUID().uuidString)"
        let queuedAt = Date()
        let echo = try await sender.sendAttachment(roomId: roomId, attachment: Attachment(
            file: photo, mimetype: "image/jpeg", size: try size(photo), kind: .photo(width: 600, height: 900),
            thumbnail: .init(file: small, mimetype: "image/jpeg", size: try size(small), width: 200, height: 300)), caption: caption)
        let queued = try await message(sender, roomId, within: 5) { $0.isOwn && $0.body == caption && $0.image != nil }
        print("the photo showed in the sender's chat after \(String(format: "%.2f", Date().timeIntervalSince(queuedAt))) s, \(queued.sendState)")
        XCTAssertEqual(echo, queued.presentationId, "sendAttachment names another message")
        let sent = try await message(sender, roomId, within: 30) { $0.presentationId == queued.presentationId && $0.sendState == .sent }
        XCTAssertNil(sent.uploadProgress)
        // the other person gets it at its size, with its caption; its thumbnail is the sender's.
        let seen = try await message(reader, roomId, within: 30) { $0.body == caption && $0.image != nil }
        XCTAssertEqual(seen.image?.width, 600)
        XCTAssertEqual(seen.image?.height, 900)
        XCTAssertFalse(seen.isOwn)
        let full = try await reader.imageFile(roomId: roomId, messageId: seen.id, full: true, directory: freshDirectory())
        XCTAssertEqual(UIImage(contentsOfFile: full.path)?.size, CGSize(width: 600, height: 900))
        let thumbnail = try await reader.imageFile(roomId: roomId, messageId: seen.id, full: false, directory: freshDirectory())
        XCTAssertEqual(UIImage(contentsOfFile: thumbnail.path)?.size, CGSize(width: 200, height: 300))

        // a file keeps its name, size and type, and downloads as it was sent.
        // the file on this device has another name (a picker's copy): the other person sees the one given.
        let text = "Notes \(UUID().uuidString)\n"
        let copy = folder.appendingPathComponent("1-3.txt"), name = "Notes \(UUID().uuidString.prefix(8)).txt"
        try Data(text.utf8).write(to: copy)
        try await sender.sendAttachment(roomId: roomId, attachment: Attachment(file: copy, name: name, mimetype: "text/plain",
                                                                               size: text.utf8.count, kind: .file))
        let got = try await message(reader, roomId, within: 30) { $0.file?.name == name }
        XCTAssertEqual(got.file?.size, text.utf8.count)
        XCTAssertEqual(got.file?.mimetype, "text/plain")
        XCTAssertEqual(got.body, "")
        let downloaded = try await reader.fileContent(roomId: roomId, messageId: got.id, directory: freshDirectory())
        XCTAssertEqual(downloaded.lastPathComponent, name)
        XCTAssertEqual(try String(contentsOf: downloaded, encoding: .utf8), text)

        // a file over the server's limit is refused: it shows as failed, stays failed when
        // tried again, and Delete removes it.
        let limit = try await sender.maxUploadSize()
        let large = folder.appendingPathComponent("Too large \(UUID().uuidString.prefix(8)).bin")
        FileManager.default.createFile(atPath: large.path, contents: nil)
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: UInt64(limit + 1))
        try handle.close()
        let refusedAt = Date()
        try await sender.sendAttachment(roomId: roomId, attachment: Attachment(file: large, mimetype: "application/octet-stream",
                                                                               size: limit + 1, kind: .file))
        let failed = try await message(sender, roomId, within: 120) { $0.file?.name == large.lastPathComponent && $0.sendState == .failed }
        print("an upload of \(limit + 1) bytes (the server's limit and one) failed after \(String(format: "%.1f", Date().timeIntervalSince(refusedAt))) s")
        try await sender.retry(roomId: roomId, messageId: failed.id)
        _ = try await message(sender, roomId, within: 120) { $0.id == failed.id && $0.sendState == .failed }
        try await sender.discard(roomId: roomId, messageId: failed.id)
        let start = Date()
        var left = try await sender.messages(roomId: roomId, limit: 20)
        while left.contains(where: { $0.id == failed.id }), Date().timeIntervalSince(start) < 10 {
            try await Task.sleep(nanoseconds: 100_000_000)
            left = try await sender.messages(roomId: roomId, limit: 20)
        }
        XCTAssertFalse(left.contains { $0.id == failed.id }, "the refused file is still in the chat")
    }

    private func jpeg(width: Int, height: Int, _ color: UIColor) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: {
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).jpegData(withCompressionQuality: 0.8) { c in
            color.setFill(); c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    private func size(_ file: URL) throws -> Int {
        try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    }

    /// The newest message in the room's chat that matches `found`, once it does.
    private func message(_ account: MatrixAccount, _ roomId: String, within seconds: TimeInterval,
                         _ found: (Message) -> Bool) async throws -> Message {
        let start = Date()
        while Date().timeIntervalSince(start) < seconds {
            if let match = try await account.messages(roomId: roomId, limit: 20).last(where: found) { return match }
            try await Task.sleep(nanoseconds: 300_000_000)
        }
        XCTFail("no matching message within \(seconds) s")
        throw CancellationError()
    }

    /// The room's unread count once it matches `until`, or the last one after 15 s.
    private func unreadCount(_ account: MatrixAccount, _ roomId: String, until done: (Int) -> Bool) async throws -> Int {
        let start = Date()
        var count = try await account.rooms().first { $0.id == roomId }?.unreadCount ?? -1
        while !done(count), Date().timeIntervalSince(start) < 15 {
            try await Task.sleep(nanoseconds: 300_000_000)
            count = try await account.rooms().first { $0.id == roomId }?.unreadCount ?? -1
        }
        return count
    }

    /// POST /rooms/{roomId}/invite or /join/{roomId}; a person already in the room is no error.
    private func post(_ action: String, _ body: [String: Any], roomId: String, session: SavedSession) async throws {
        let base = URL(string: session.homeserverUrl)!.appendingPathComponent("_matrix/client/v3")
        let url = action == "join" ? base.appendingPathComponent("join").appendingPathComponent(roomId)
            : base.appendingPathComponent("rooms").appendingPathComponent(roomId).appendingPathComponent(action)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        _ = try await URLSession.shared.data(for: request)
    }

    func testOlderMessagesLoadUntilTheStart() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"], !password.isEmpty else {
            throw XCTSkip("MATRIX_TEST_USER and MATRIX_TEST_PASSWORD are not set")
        }
        let account = try await signIn(env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org", user, password)
        let rooms = try await account.rooms()
        let roomId = try await testRoom(account, rooms)
        let opened = try await account.messages(roomId: roomId, limit: 20)
        XCTAssertEqual(opened.count, 20)
        let openedAtStart = try await account.isAtStart(roomId: roomId)
        XCTAssertFalse(openedAtStart, "the test room has more than 20 messages")

        // 20 more, before the ones shown; those stay as they were.
        try await account.loadOlder(roomId: roomId, count: 20)
        let more = try await account.messages(roomId: roomId, limit: 20)
        XCTAssertEqual(more.count, 40)
        XCTAssertEqual(Array(more.suffix(20)).map(\.id), opened.map(\.id))

        // on to the room's first message; there, a load changes nothing.
        for _ in 0..<20 {
            if try await account.isAtStart(roomId: roomId) { break }
            try await account.loadOlder(roomId: roomId, count: 20)
        }
        let atStart = try await account.isAtStart(roomId: roomId)
        XCTAssertTrue(atStart)
        let all = try await account.messages(roomId: roomId, limit: 20)
        try await account.loadOlder(roomId: roomId, count: 20)
        let again = try await account.messages(roomId: roomId, limit: 20)
        XCTAssertEqual(again.count, all.count)
        print("the test room has \(all.count) messages")
    }

    // FRESH DEVICE: its point is signing a device out.
    func testSignOutOnServerWithoutTheStore() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["MATRIX_TEST_USER"], let password = env["MATRIX_TEST_PASSWORD"], !password.isEmpty else {
            throw XCTSkip("MATRIX_TEST_USER and MATRIX_TEST_PASSWORD are not set")
        }
        let account = try await signInTestDevice(env["MATRIX_TEST_HOMESERVER"] ?? "matrix.org", user, password)
        let saved = try account.savedSession()
        let before = try await whoamiStatus(saved)
        XCTAssertEqual(before, 200)

        // the store is gone (a reinstall): only the saved session is left.
        let signedOut = await MatrixAccount.signOutOnServer(saved, scratchDirectory: freshDirectory())
        XCTAssertTrue(signedOut)
        // the server may accept the old token for a moment after the sign-out.
        let start = Date()
        var after = try await whoamiStatus(saved)
        while after != 401, Date().timeIntervalSince(start) < 10 {
            try await Task.sleep(nanoseconds: 500_000_000)
            after = try await whoamiStatus(saved)
        }
        XCTAssertEqual(after, 401, "the server still accepts the old token")
        print("the old token was refused after \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
        // a second try finds the session gone, which also counts as done.
        let again = await MatrixAccount.signOutOnServer(saved, scratchDirectory: freshDirectory())
        XCTAssertTrue(again)
        // a server that cannot be reached is not done: the app keeps the session to try again.
        var unreachable = saved
        unreachable.homeserverUrl = "https://multiplexer.invalid"
        let offline = await MatrixAccount.signOutOnServer(unreachable, scratchDirectory: freshDirectory())
        XCTAssertFalse(offline)
    }

    /// The http status of the server's whoami for this session's token.
    private func whoamiStatus(_ saved: SavedSession) async throws -> Int {
        var request = URLRequest(url: URL(string: saved.homeserverUrl)!.appendingPathComponent("_matrix/client/v3/account/whoami"))
        request.setValue("Bearer \(saved.accessToken)", forHTTPHeaderField: "Authorization")
        let (_, response) = try await URLSession.shared.data(for: request)
        return (response as? HTTPURLResponse)?.statusCode ?? 0
    }

    func testSignInNamesWhyItFailed() async throws {
        let homeserver = ProcessInfo.processInfo.environment["MATRIX_TEST_HOMESERVER"] ?? "matrix.org"
        // synapse answers an unknown user as it answers a wrong password, so no real account is tried.
        await assertSignIn(homeserver: homeserver, user: "multiplexer-no-such-user-\(UUID().uuidString.prefix(8))",
                           fails: .wrongPassword)
        // .invalid never resolves (rfc 6761).
        await assertSignIn(homeserver: "multiplexer.invalid", user: "nobody", fails: .serverNotFound)
    }

    private func assertSignIn(homeserver: String, user: String, fails expected: SignInError, line: UInt = #line) async {
        do {
            _ = try await MatrixAccount.signIn(homeserver: homeserver, user: user, password: "not the password",
                                               deviceName: "Multiplexer test", storeDirectory: freshDirectory())
            XCTFail("signed in to \(homeserver)", line: line)
        } catch {
            XCTAssertEqual(error as? SignInError, expected, "\(error)", line: line)
        }
    }

    /// The test room, made on a test user's first run.
    private func testRoom(_ account: MatrixAccount, _ rooms: [RoomSummary]) async throws -> String {
        if let id = rooms.first(where: { $0.name == roomName })?.id { return id }
        return try await account.createRoom(name: roomName)
    }

    /// A new device of a test user, signed out at the test's end (TestDevices.swift).
    private func signIn(_ homeserver: String, _ user: String, _ password: String) async throws -> MatrixAccount {
        try await testAccount(homeserver, user, password)
    }

    private func freshDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("matrix-core-\(UUID().uuidString)")
    }
}

/// The change events an account sent, from any thread.
private final class Changes: @unchecked Sendable {
    private let lock = NSLock()
    private var all: Set<MatrixChange> = []
    func add(_ change: MatrixChange) { lock.withLock { _ = all.insert(change) } }
    func seen(_ change: MatrixChange) -> Bool { lock.withLock { all.contains(change) } }
}
