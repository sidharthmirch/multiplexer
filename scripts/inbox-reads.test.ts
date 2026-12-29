import { test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

test('native inbox lists read rooms only for populated results and surface bookmark sync errors', () => {
  const root = resolve(import.meta.dir, '..');
  const source = (file: string) => readFileSync(join(root, 'apps/multiplexer/modules/apple', file), 'utf8');
  const sendLater = source('Matrix.swift').match(/    @MainActor private func sendLater\([\s\S]*?\n    \}/)?.[0];
  if (!sendLater) throw new Error('missing sendLater handler');
  const directory = mkdtempSync(join(tmpdir(), 'mux-inbox-'));
  try {
    const fixture = join(directory, 'Fixture.swift');
    writeFileSync(fixture, `
${source('Labels.swift')}
${source('Bookmarks.swift')}
struct ExactNativeRefusal: Error { init(_ reason: String) {} }
enum LabelError: Error { case invalidRowSetting }
enum LabelRowKind: String { case network }
struct LabelRow {
    let kind = LabelRowKind.network, id = "signal", icon = "", color = "", order = "bq", hidden = true
}
enum MatrixCoreError: Error { case offline, scheduleEncrypted, scheduleGone, scheduleRefused(String) }
func moduleLog(_ line: String) {}
struct Room {
    let id = "r", name = "Chat", network = "matrix", avatarName = ""
    let isHidden = false, foldedInto: String? = nil, isLoudlyUnread = true
}
struct Label {
    let id = "l", name = "Label", roomIds = ["r"]
    func contains(_ room: Room) -> Bool { roomIds.contains(room.id) }
}
struct Bookmark {
    enum Kind: String { case text }
    let roomId = "r", eventId = "e", senderName = "", isOwn = false, body = "", kind = Kind.text, fileName = "", timestamp = 1
}
struct ScheduledMessage {
    let id = "m", roomId = "r", body = "", sendAt = 1, replyTo: String? = nil
    static func date(for value: String) -> Date? { nil }
}
@MainActor final class MatrixAccount {
    let userId = "@test:x"
    var populated = false, offline = false, reads = 0
    func startSync(timeout: TimeInterval) async throws {
        precondition(timeout == 30)
        if offline { throw MatrixCoreError.offline }
    }
    func rooms() async throws -> [Room] {
        reads += 1
        try await startSync(timeout: 30)
        return [Room()]
    }
    func labelsWithRows() async throws -> (labels: [Label], rows: [LabelRow]) { (populated ? [Label()] : [], [LabelRow()]) }
    func bookmarks() async -> [Bookmark] { populated && !offline ? [Bookmark()] : [] }
    func scheduledMessages() async throws -> [ScheduledMessage] { populated ? [ScheduledMessage()] : [] }

    func refreshGroupMutes(kind: String, deletedLabel: String? = nil) async throws { fatalError() }
    func createLabel(name: String) async throws -> Label { fatalError() }
    func renameLabel(id: String, name: String) async throws { fatalError() }
    func deleteLabel(id: String) async throws { fatalError() }
    func setLabel(id: String, roomIds: [String], included: Bool) async throws { fatalError() }
    func setLabelLook(id: String, icon: String?, color: String?) async throws { fatalError() }
    func setLabelRowOrder(kind: LabelRowKind, id: String, order: String) async throws { fatalError() }
    func setLabelRowHidden(kind: LabelRowKind, id: String, hidden: Bool) async throws { fatalError() }
    func bookmark(roomId: String, messageId: String) async throws { fatalError() }
    func removeBookmark(roomId: String, eventId: String) async throws { fatalError() }
    func avatarFile(roomId: String, directory: URL) async throws { fatalError() }
    func canSendLater(roomId: String) async throws -> Bool { fatalError() }
    func sendLater(roomId: String, text: String, replyTo: String?, at: Date) async throws -> String { fatalError() }
    func reschedule(id: String, at: Date) async throws -> String { fatalError() }
    func sendScheduledNow(id: String) async throws { fatalError() }
    func cancelScheduled(id: String) async throws { fatalError() }
}
@main @MainActor final class Matrix {
    let account = MatrixAccount()
    var media: URL { fatalError() }
    func signedIn() async throws -> MatrixAccount { account }
    func sendsReadReceipts(_ account: MatrixAccount) throws -> Bool { false }
    func cached(_ name: String, topic: String, load: () async throws -> Void) -> String { "" }
    enum Change { case scheduled }
    func changed(_ change: Change) { fatalError() }
${sendLater}

    static func main() async throws {
        let matrix = Matrix()
        let account = matrix.account
        for count in [0, 1] {
            account.populated = count == 1
            func check(_ result: [String: Any], _ key: String) {
                precondition((result[key] as? [[String: Any]])?.count == count, key + " response")
                precondition(account.reads == count, key + " room reads")
                account.reads = 0
            }
            let labels = try await matrix.labelRequest(["op": "labels"])
            check(labels, "labels")
            let rows = labels["rows"] as? [[String: Any]]
            precondition(rows?.first?["id"] as? String == "signal" && rows?.first?["order"] as? String == "bq"
                && rows?.first?["hidden"] as? Bool == true, "row settings survive an empty label list")
            check(try await matrix.bookmarks(["op": "bookmarks"]), "bookmarks")
            check(try await matrix.sendLater("scheduled", [:]), "messages")
        }
        account.offline = true
        do {
            _ = try await matrix.bookmarks(["op": "bookmarks"])
            fatalError("bookmark sync failure swallowed")
        } catch MatrixCoreError.offline {
            precondition(account.reads == 0)
        }
    }
}
`);
    const binary = join(directory, 'regression');
    const compile = Bun.spawnSync(['swiftc', '-parse-as-library', fixture, '-o', binary]);
    if (compile.exitCode !== 0) throw new Error(compile.stderr.toString());
    const run = Bun.spawnSync([binary]);
    if (run.exitCode !== 0) throw new Error(run.stderr.toString().split('\n')[0]);
  } finally { rmSync(directory, { recursive: true, force: true }); }
}, 60_000);
