import Foundation
@testable import MatrixCore
import XCTest

/// Run against Tests/Fixtures/send-queue-proxy.py and the loopback synthetic Synapse.
final class SendQueueRecoveryTests: XCTestCase {
    private var proxy: URL {
        get throws {
            guard let port = ProcessInfo.processInfo.environment["MUX_SEND_PROXY_PORT"].flatMap(UInt16.init) else {
                throw XCTSkip("Start the loopback send queue proxy and set MUX_SEND_PROXY_PORT.")
            }
            return URL(string: "http://127.0.0.1:\(port)")!
        }
    }

    func testRestoringAnOldEditKeepsTheLatestPage() async throws {
        let (account, room, folder) = try await openRoom()
        try await account.sendAndWait(roomId: room, text: "original")
        let first = try await account.messages(roomId: room, limit: 20)
        let original = try XCTUnwrap(first.first)
        let event = original.eventId
        try await account.edit(roomId: room, messageId: original.id, text: "changed elsewhere")
        try await waitUntil { try await self.serverBodies(account, room).contains("changed elsewhere") }
        // Exceed the window's byte budget without sending hundreds of messages.
        for n in 0..<85 {
            try await account.send(roomId: room, text: "\(n) " + String(repeating: "x", count: 10000))
        }
        try await account.sendAndWait(roomId: room, text: "latest", timeout: 60)
        await account.stopSync()
        let again = try await MatrixAccount.restore(try account.savedSession(), storeDirectory: folder.appendingPathComponent("fresh"))
        _ = try await again.rooms()
        let before = try await again.opening(roomId: room, limit: 20, early: false)
        XCTAssertTrue(before.atEnd)
        XCTAssertFalse(before.messages.contains { $0.eventId == event })
        let result = try await again.editTarget(roomId: room, eventId: event)
        let target = try XCTUnwrap(result.messages.first)
        XCTAssertEqual(target.editText, "changed elsewhere")
        XCTAssertEqual(target.id, event)
        let saving = ContinuousClock.now
        try await again.edit(roomId: room, messageId: target.id, text: "updated")
        XCTAssertLessThan(saving.duration(to: .now), .seconds(5), "a saved edit ends its wait at once")
        try await waitUntil { try await self.serverBodies(again, room).contains("updated") }
        let after = try await again.opening(roomId: room, limit: 20, early: false)
        XCTAssertTrue(after.atEnd)
        XCTAssertEqual(after.messages.last?.body.prefix(10), "latest")
        await again.stopSync()
    }

    /// the chat cannot tell of an edit refused on a message it has not loaded, so saving it fails and nothing holds the queue.
    func testARefusedEditOutsideThePageFailsAndLeavesTheQueue() async throws {
        let (account, room, folder) = try await openRoom()
        try await account.sendAndWait(roomId: room, text: "original")
        let first = try await account.messages(roomId: room, limit: 20)
        let event = try XCTUnwrap(first.first).eventId
        for n in 0..<120 { try await account.send(roomId: room, text: "\(n)") }
        try await account.sendAndWait(roomId: room, text: "latest", timeout: 60)
        await account.stopSync()
        let again = try await MatrixAccount.restore(try account.savedSession(), storeDirectory: folder.appendingPathComponent("fresh"))
        _ = try await again.rooms()
        _ = try await again.opening(roomId: room, limit: 20)
        XCTAssertFalse(try XCTUnwrap(again.readyTimeline(room)).items.containsEvent(event))
        _ = try await control("event/403")
        do {
            try await again.edit(roomId: room, messageId: event, text: "refused")
            XCTFail("the refused edit is not reported")
        } catch MatrixCoreError.notEditable {}
        _ = try await control("pass")
        try await again.send(roomId: room, text: "after")
        try await waitUntil { try await self.serverBodies(again, room).contains("after") }
        let received = try await serverBodies(again, room)
        XCTAssertFalse(received.contains("refused"))
        await again.stopSync()
    }

    /// a menu held on the saved copy can outlive its row: it acts on the message as the server has it now.
    func testAMessageOutsideThePageIsForwardedAndSavedUnlessItWasDeleted() async throws {
        let (account, room, folder) = try await openRoom()
        for text in ["kept", "gone"] { try await account.sendAndWait(roomId: room, text: text) }
        let events = try await account.messages(roomId: room, limit: 20).map(\.eventId)
        try await account.delete(roomId: room, messageId: events[1])
        try await waitUntil { try await !self.serverBodies(account, room).contains("gone") }
        for n in 0..<120 { try await account.send(roomId: room, text: "\(n)") }
        try await account.sendAndWait(roomId: room, text: "latest", timeout: 60)
        await account.stopSync()
        let again = try await MatrixAccount.restore(try account.savedSession(), storeDirectory: folder.appendingPathComponent("fresh"))
        _ = try await again.rooms()
        let other = try await again.createRoom(name: "forwarded to")
        _ = try await again.opening(roomId: room, limit: 20)
        XCTAssertFalse(try XCTUnwrap(again.readyTimeline(room)).items.containsEvent(events[0]))
        try await again.forward(roomId: room, messageId: events[0], to: other)
        try await waitUntil { try await self.serverBodies(again, other) == ["kept"] }
        let saved = try await again.bookmark(roomId: room, messageId: events[0])
        XCTAssertEqual(saved.body, "kept")
        for act in [{ try await again.forward(roomId: room, messageId: events[1], to: other) },
                    { _ = try await again.bookmark(roomId: room, messageId: events[1]) },
                    { try await again.edit(roomId: room, messageId: events[1], text: "back") }] as [() async throws -> Void] {
            do { try await act(); XCTFail("a deleted message is used") } catch {}
        }
        let bodies = try await serverBodies(again, room)
        XCTAssertFalse(bodies.contains("back"))
        await again.stopSync()
    }

    /// The chat's saved copy, and the chat as the next launch opens it: a row there is at another place.
    private func savedCopy() async throws -> (saved: [Message], again: MatrixAccount, room: String) {
        let (account, room, folder) = try await openRoom()
        for n in 0..<12 { try await account.sendAndWait(roomId: room, text: "\(n)") }
        // a sync behind the sends can leave only the newest rows until the chat fills, and two of them swapped.
        var saved: [Message] = []
        try await waitUntil {
            let shown = try await account.opening(roomId: room, limit: 20).messages
            saved = (0..<12).compactMap { n in shown.first { $0.body == "\(n)" } }
            return saved.count == 12
        }
        await account.stopSync()
        let again = try await MatrixAccount.restore(try account.savedSession(), storeDirectory: folder.appendingPathComponent("fresh"))
        _ = try await again.rooms()
        try await waitUntil { try await again.opening(roomId: room, limit: 20).messages.count == 12 }
        return (saved, again, room)
    }

    func testAnActionOnTheSavedCopyReachesItsOwnMessage() async throws {
        let (saved, again, room) = try await savedCopy()
        let other = try await again.createRoom(name: "forwarded to")
        func now() async throws -> [Message] { try await again.messages(roomId: room, limit: 20) }
        for n in [2, 5, 8] { try await again.delete(roomId: room, messageId: saved[n].id) }
        try await waitUntil { try await now().filter(\.isDeleted).count == 3 }
        let deleted = try await now().filter(\.isDeleted).map(\.eventId)
        XCTAssertEqual(deleted, [2, 5, 8].map { saved[$0].eventId })
        for n in [3, 6, 9] { try await again.toggleReaction(roomId: room, messageId: saved[n].id, key: "👍") }
        try await waitUntil { try await now().filter { !$0.reactions.isEmpty }.count == 3 }
        let reacted = try await now().filter { !$0.reactions.isEmpty }.map(\.eventId)
        XCTAssertEqual(reacted, [3, 6, 9].map { saved[$0].eventId })
        for n in [4, 7, 10] { try await again.forward(roomId: room, messageId: saved[n].id, to: other) }
        try await waitUntil { try await serverBodies(again, other).count == 3 }
        let forwarded = try await serverBodies(again, other)
        XCTAssertEqual(forwarded, ["4", "7", "10"])
        try await again.edit(roomId: room, messageId: saved[1].id, text: "mine, changed")
        try await waitUntil { try await now().contains { $0.body == "mine, changed" } }
        let edited = try await now().filter { $0.isEdited || $0.body == "mine, changed" }.map(\.eventId)
        XCTAssertEqual(edited, [saved[1].eventId])
        await again.stopSync()
    }

    /// a row's number, as an older build's saved copy has, names no message.
    func testARowNumberReachesNoMessage() async throws {
        let (_, again, room) = try await savedCopy()
        let before = try await again.messages(roomId: room, limit: 20)
        for number in 0..<20 {
            for act in [{ try await again.delete(roomId: room, messageId: "\(number)") },
                        { try await again.toggleReaction(roomId: room, messageId: "\(number)", key: "👍") },
                        { try await again.forward(roomId: room, messageId: "\(number)", to: room) },
                        { try await again.edit(roomId: room, messageId: "\(number)", text: "changed") }] as [() async throws -> Void] {
                do { try await act(); XCTFail("row \(number) names a message") } catch {}
            }
        }
        try await again.sendAndWait(roomId: room, text: "after")
        let after = try await again.messages(roomId: room, limit: 20)
        XCTAssertEqual(after.dropLast().map(\.body), before.map(\.body))
        XCTAssertTrue(after.allSatisfy { !$0.isDeleted && $0.reactions.isEmpty })
        await again.stopSync()
    }

    /// an unsent message has no event: what names it holds over a relaunch, and once it is sent.
    func testAnUnsentMessageKeepsItsNameUntilAfterItIsSent() async throws {
        var (account, room, folder) = try await openRoom()
        _ = try await control("event/403")
        for text in ["one", "two"] { try await account.send(roomId: room, text: text) }
        func failed() async throws -> [Message] { try await account.messages(roomId: room, limit: 20).filter { $0.sendState != .sent } }
        try await waitUntil { try await failed().map(\.sendState).first == .failed }
        let saved = try await failed()
        XCTAssertEqual(Set(saved.map(\.id)).count, 2)
        (account, _) = try await relaunched(account, folder.appendingPathComponent("store"))
        try await waitUntil { try await failed().count == 2 }
        _ = try await control("pass")
        try await account.discard(roomId: room, messageId: saved[0].id)
        try await waitUntil { try await serverBodies(account, room).contains("two") }
        let received = try await serverBodies(account, room)
        XCTAssertFalse(received.contains("one"))
        try await account.toggleReaction(roomId: room, messageId: saved[1].id, key: "👍")
        try await waitUntil { try await account.messages(roomId: room, limit: 20).contains { $0.body == "two" && !$0.reactions.isEmpty } }
        await account.stopSync()
    }

    /// a text kept through a relaunch keeps its reply too: an id of the open chat names another message in the next launch.
    func testADraftNamesTheMessageItAnswersByItsEvent() async throws {
        let (account, room, _) = try await openRoom()
        try await account.sendAndWait(roomId: room, text: "question")
        let sent = try await account.messages(roomId: room, limit: 20)
        let question = try XCTUnwrap(sent.first)
        try await account.saveDraft(roomId: room, text: "answer", replyTo: question.id)
        let draft = try await account.draft(roomId: room)
        XCTAssertEqual(draft?.reply?.messageId, question.eventId)
        XCTAssertEqual(draft?.reply?.body, "question")
    }

    func testEditTargetDecryptsAndRecognizesRedaction() async throws {
        let (account, _, _) = try await openRoom()
        let room = try await account.createRoom(name: "encrypted edit", encrypted: true)
        try await account.sendAndWait(roomId: room, text: "secret text")
        let messages = try await account.messages(roomId: room, limit: 20)
        let original = try XCTUnwrap(messages.first)
        account.closeMessages(roomId: room)
        let result = try await account.editTarget(roomId: room, eventId: original.eventId)
        XCTAssertEqual(result.messages.first?.editText, "secret text")
        let reopened = try await account.messages(roomId: room, limit: 20)
        let loaded = try XCTUnwrap(reopened.first)
        try await account.delete(roomId: room, messageId: loaded.id)
        try await waitUntil { try await account.messages(roomId: room, limit: 20).first?.isDeleted == true }
        account.closeMessages(roomId: room)
        // the chat shows the deletion before the server has it.
        try await waitUntil { try await account.editTarget(roomId: room, eventId: original.eventId).messages.first?.isDeleted == true }
    }

    func testEditsAndTextDrainAfterServerError() async throws {
        let (account, room, _) = try await openRoom()
        try await account.sendAndWait(roomId: room, text: "original one")
        try await account.sendAndWait(roomId: room, text: "original two")
        let originals = try await account.messages(roomId: room, limit: 20)
        let first = try XCTUnwrap(originals.first { $0.body == "original one" })
        let second = try XCTUnwrap(originals.first { $0.body == "original two" })

        _ = try await control("event/500")
        try await account.edit(roomId: room, messageId: first.id, text: "edited one")
        try await account.edit(roomId: room, messageId: second.id, text: "edited two")
        try await account.send(roomId: room, text: "ordinary text")
        try await waitForPausedQueue(account, room)
        _ = try await control("pass")
        try await expectDelivery(account, room, ["edited one", "edited two", "ordinary text"])
    }

    func testPhotoUploadRecoversAfterRateLimit() async throws {
        let (account, room, folder) = try await openRoom()
        let photo = folder.appendingPathComponent("photo.png")
        let bytes = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jB1sAAAAASUVORK5CYII="))
        try bytes.write(to: photo)
        _ = try await control("upload/429")
        try await account.sendAttachment(roomId: room, attachment: Attachment(
            file: photo, name: "photo.png", mimetype: "image/png", size: bytes.count, kind: .photo(width: 1, height: 1)
        ), caption: "photo caption")
        try await account.send(roomId: room, text: "after photo")
        try await waitForPausedQueue(account, room)
        _ = try await control("pass")

        try await expectDelivery(account, room, ["photo caption", "after photo"])
        let stats = try await control("stats")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(stats["recoveryMs"]), 3900)
    }

    func testTextBacksOffWhenTheServerKeepsFailing() async throws {
        let (account, room, _) = try await openRoom()
        _ = try await control("event/500")
        try await account.send(roomId: room, text: "first")
        let sdkRoom = try await account.room(room, timeout: 10)

        try await waitUntil { !sdkRoom.isSendQueueEnabled() }
        let firstPause = ContinuousClock.now
        try await account.send(roomId: room, text: "second")
        XCTAssertFalse(sdkRoom.isSendQueueEnabled(), "adding another message must respect the backoff")
        try await waitUntil { sdkRoom.isSendQueueEnabled() }
        XCTAssertGreaterThanOrEqual(firstPause.duration(to: .now), .milliseconds(4700))

        try await waitUntil { !sdkRoom.isSendQueueEnabled() }
        let secondPause = ContinuousClock.now
        _ = try await control("pass")
        try await waitUntil { sdkRoom.isSendQueueEnabled() }
        XCTAssertGreaterThanOrEqual(secondPause.duration(to: .now), .milliseconds(9700))
        try await expectDelivery(account, room, ["first", "second"])
    }

    func testRetryByHandDoesNotWaitForTheBackoff() async throws {
        let (account, room, _) = try await openRoom()
        _ = try await control("event/500")
        try await account.send(roomId: room, text: "retried by hand")
        try await waitForPausedQueue(account, room)
        let paused = ContinuousClock.now
        _ = try await control("pass")
        let messages = try await account.messages(roomId: room, limit: 20)
        let waiting = try XCTUnwrap(messages.first { $0.body == "retried by hand" })

        try await account.retry(roomId: room, messageId: waiting.id)
        try await waitUntil { try await serverBodies(account, room).contains("retried by hand") }
        XCTAssertLessThan(paused.duration(to: .now), .seconds(4), "the automatic retry comes after 5 s")
        try await expectDelivery(account, room, ["retried by hand"])
    }

    func testTextRecoversWhenConnectionReturns() async throws {
        let (account, room, _) = try await openRoom()
        _ = try await account.messages(roomId: room, limit: 20)
        _ = try await control("all/-1")
        try await account.send(roomId: room, text: "sent from offline")
        try await waitForPausedQueue(account, room)
        try await waitUntil {
            try await account.messages(roomId: room, limit: 20).contains { $0.body == "sent from offline" && $0.sendState == .waiting }
        }
        account.closeMessages(roomId: room)
        try await waitUntil {
            try await account.messages(roomId: room, limit: 20).contains { $0.body == "sent from offline" && $0.sendState == .waiting }
        }
        _ = try await control("pass")
        try await expectDelivery(account, room, ["sent from offline"])
    }

    func testWaitingSendsSurviveRelaunchAndOneCanBeDeletedBeforeReconnect() async throws {
        let (account, room, folder) = try await openRoom()
        // Block sends while allowing the restored session to sync with the fixture.
        _ = try await control("event/-1")
        try await account.send(roomId: room, text: "discard while waiting")
        try await waitForPausedQueue(account, room)
        try await account.send(roomId: room, text: "keep waiting")

        let (again, _) = try await relaunched(account, folder.appendingPathComponent("store"))
        try await waitUntil {
            let waiting = try await again.messages(roomId: room, limit: 20).filter { $0.sendState == .waiting }
            return waiting.map(\.body) == ["discard while waiting", "keep waiting"]
        }
        let messages = try await again.messages(roomId: room, limit: 20)
        let discarded = try XCTUnwrap(messages.first { $0.body == "discard while waiting" })
        try await again.discard(roomId: room, messageId: discarded.id)
        _ = try await control("pass")
        try await expectDelivery(again, room, ["keep waiting"])
        let received = try await serverBodies(again, room)
        XCTAssertEqual(received, ["keep waiting"])
        await again.stopSync()
    }

    func testForbiddenSendRemainsWedged() async throws {
        let (account, room, _) = try await openRoom()
        _ = try await control("event/403")
        try await account.send(roomId: room, text: "forbidden")
        try await waitUntil {
            try await account.messages(roomId: room, limit: 20).contains { $0.body == "forbidden" && $0.sendState == .failed }
        }
        let stats = try await control("pass")
        XCTAssertEqual(stats["rejected"], 1)
        try await Task.sleep(for: .seconds(6))
        let later = try await control("stats")
        XCTAssertNil(later["recoveryMs"], "a permanently refused send must never be retried automatically")
        let received = try await serverBodies(account, room)
        XCTAssertFalse(received.contains("forbidden"))
        let messages = try await account.messages(roomId: room, limit: 20)
        let refused = try XCTUnwrap(messages.first { $0.body == "forbidden" })
        try await account.retry(roomId: room, messageId: refused.id)
        try await expectDelivery(account, room, ["forbidden"])
    }

    /// the app ends while an alert tells of a refused edit: the queue on disk still has it, and the one behind it.
    func testRefusedEditsAreToldAgainAfterARelaunch() async throws {
        var (account, room, folder) = try await openRoom()
        var store = folder.appendingPathComponent("store")
        try await account.sendAndWait(roomId: room, text: "original one")
        try await account.sendAndWait(roomId: room, text: "original two")
        let originals = try await account.messages(roomId: room, limit: 20)
        _ = try await control("event/403")
        try await account.edit(roomId: room, messageId: try XCTUnwrap(originals.first { $0.body == "original one" }).id, text: "**edited** one")
        try await account.edit(roomId: room, messageId: try XCTUnwrap(originals.first { $0.body == "original two" }).id, text: "edited two")

        for text in ["**edited** one", "edited two"] {
            _ = try await refusedEdit(account, room, text)
            (account, store) = try await relaunched(account, store)
            let told = try await refusedEdit(account, room, text)
            XCTAssertTrue(told.messageId.hasPrefix("$"), "a row's id names another message once the chat opens anew")
            if text == "edited two" { _ = try await control("pass") }
            try await account.withdrawEdit(roomId: room, messageId: told.messageId)
            let next = try await account.opening(roomId: room, limit: 20).refusedEdit
            XCTAssertNotEqual(next?.text, text, "the edit is told a second time after its alert was answered")
        }
        try await account.send(roomId: room, text: "after both")
        try await expectDelivery(account, room, ["original one", "original two", "after both"])
        let received = try await serverBodies(account, room)
        XCTAssertFalse(received.contains { $0.contains("edited") })
    }

    /// the alert is answered while the server cannot be reached, or fails: the edit goes, and the queue moves on.
    func testARefusedEditIsWithdrawnWithoutTheServer() async throws {
        let (account, room, _) = try await openRoom()
        for (index, fault) in ["all/-1", "all/500"].enumerated() {
            try await account.sendAndWait(roomId: room, text: "original \(index)")
            let sent = try await account.messages(roomId: room, limit: 20)
            let message = try XCTUnwrap(sent.first { $0.body == "original \(index)" })
            _ = try await control("event/403")
            try await account.edit(roomId: room, messageId: message.id, text: "edited \(index)")
            let told = try await refusedEdit(account, room, "edited \(index)")
            _ = try await control(fault)
            try await account.withdrawEdit(roomId: room, messageId: told.messageId)
            let left = try await account.opening(roomId: room, limit: 20).refusedEdit
            XCTAssertNil(left, fault)
            _ = try await control("pass")
            try await account.send(roomId: room, text: "after \(index)")
            try await expectDelivery(account, room, ["original \(index)", "after \(index)"])
        }
        let received = try await serverBodies(account, room)
        XCTAssertFalse(received.contains { $0.contains("edited") })
    }

    /// what Edit puts in the composer for a formatted message, with a word added, keeps the formatting.
    func testEditingAFormattedMessageKeepsItsFormatting() async throws {
        let (account, room, _) = try await openRoom()
        try await account.send(roomId: room, text: "**bold3** and _it3_ [docs](https://a.example/b)")
        var sent: Message?
        try await waitUntil {
            sent = try await account.messages(roomId: room, limit: 20).first { $0.body.hasPrefix("bold3 and it3") && $0.sendState == .sent }
            return sent != nil
        }
        let message = try XCTUnwrap(sent)
        XCTAssertEqual(message.editText, "**bold3** and *it3* [docs](https://a.example/b)")
        try await account.edit(roomId: room, messageId: message.id, text: message.editText + " more")
        try await waitUntil { try await serverContents(account, room).count == 2 }
        let edited = try await serverContents(account, room)[1]
        XCTAssertEqual(edited["formatted_body"] as? String, #"<strong>bold3</strong> and <em>it3</em> <a href="https://a.example/b">docs</a> more"#)
        // the shown words alone, as Edit gave them before, leave the server nothing of it.
        try await account.edit(roomId: room, messageId: message.id, text: "bold3 and it3")
        try await waitUntil { try await serverContents(account, room).count == 3 }
        let stripped = try await serverContents(account, room)[2]
        XCTAssertNil(stripped["formatted_body"])
    }

    private func refusedEdit(_ account: MatrixAccount, _ room: String, _ text: String) async throws -> RefusedEdit {
        var found: RefusedEdit?
        try await waitUntil {
            found = try await account.opening(roomId: room, limit: 20).refusedEdit
            return found?.text == text
        }
        return try XCTUnwrap(found)
    }

    /// the account as a new launch finds it: from what the ended app left on disk.
    private func relaunched(_ account: MatrixAccount, _ store: URL) async throws -> (MatrixAccount, URL) {
        await account.stopSync()
        let left = store.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try FileManager.default.copyItem(at: store, to: left)
        let again = try await MatrixAccount.restore(try account.savedSession(), storeDirectory: left)
        _ = try await again.rooms()
        return (again, left)
    }

    private func openRoom() async throws -> (MatrixAccount, String, URL) {
        let env = ProcessInfo.processInfo.environment
        let homeserver = try proxy.absoluteString
        guard let user = env["MUX_SEND_TEST_USER"], user.hasPrefix("@w19_"), user.hasSuffix(":mux.test"),
              let password = env["MUX_SEND_TEST_PASSWORD"] else {
            throw XCTSkip("Set the credentials of a fresh w19_ synthetic mux.test user.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // a store can still be writing its last files as its session ends.
        addTeardownBlock {
            try await self.waitUntil { (try? FileManager.default.removeItem(at: folder)) != nil || !FileManager.default.fileExists(atPath: folder.path) }
        }
        _ = try await control("pass")
        let account = try await MatrixAccount.signIn(homeserver: homeserver, user: user, password: password,
                                                     deviceName: "send queue test", storeDirectory: folder.appendingPathComponent("store"))
        addTeardownBlock {
            _ = try await self.control("pass")
            try await account.signOut()
        }
        XCTAssertEqual(URL(string: try account.savedSession().homeserverUrl)?.port, try proxy.port)
        _ = try await account.rooms()
        let room = try await account.createRoom(name: "send queue recovery")
        return (account, room, folder)
    }

    private func waitForPausedQueue(_ account: MatrixAccount, _ room: String) async throws {
        let sdkRoom = try await account.room(room, timeout: 10)
        try await waitUntil { !sdkRoom.isSendQueueEnabled() }
    }

    private func expectDelivery(_ account: MatrixAccount, _ room: String, _ expected: [String]) async throws {
        try await waitUntil {
            let received = try await serverBodies(account, room)
            return expected.allSatisfy { received.contains($0) }
        }
        let received = try await serverBodies(account, room)
        XCTAssertEqual(received.filter(expected.contains), expected)
        try await Task.sleep(for: .seconds(2))
        let settled = try await serverBodies(account, room)
        XCTAssertEqual(settled.filter(expected.contains), expected)
    }

    private func serverBodies(_ account: MatrixAccount, _ room: String) async throws -> [String] {
        try await serverContents(account, room).compactMap { $0["body"] as? String }
    }

    private func serverContents(_ account: MatrixAccount, _ room: String) async throws -> [[String: Any]] {
        let path = try proxy.appendingPathComponent("_matrix/client/v3/rooms").appendingPathComponent(room).appendingPathComponent("messages")
        var url = try XCTUnwrap(URLComponents(url: path, resolvingAgainstBaseURL: false))
        url.queryItems = [.init(name: "dir", value: "b"), .init(name: "limit", value: "20")]
        var request = URLRequest(url: try XCTUnwrap(url.url))
        let session = try account.savedSession()
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let events = try XCTUnwrap(json["chunk"] as? [[String: Any]])
        return events.reversed().compactMap { event in
            guard event["type"] as? String == "m.room.message", let content = event["content"] as? [String: Any] else { return nil }
            return content["m.new_content"] as? [String: Any] ?? content
        }
    }

    private func control(_ path: String) async throws -> [String: Int] {
        let (data, response) = try await URLSession.shared.data(from: proxy.appendingPathComponent("fixture").appendingPathComponent(path))
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        return try JSONDecoder().decode([String: Int].self, from: data)
    }

    private func waitUntil(_ ready: () async throws -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while try await !ready() {
            guard ContinuousClock.now < deadline else {
                XCTFail("Timed out waiting for the send queue", file: file, line: line)
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(100))
        }
    }
}
