import { expect, test } from 'bun:test';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

function checkSwift(sources: string[], code: string) {
  const scratch = mkdtempSync(join(tmpdir(), 'mux-storage-'));
  try {
    const fixture = join(scratch, 'Fixture.swift');
    writeFileSync(fixture, code);
    const exe = join(scratch, 'check');
    const files = sources.map(name => join(import.meta.dir, '../apps/multiplexer/modules/apple', name + '.swift'));
    for (const cmd of [['swiftc', ...files, fixture, '-o', exe], [exe, scratch]]) {
      const result = Bun.spawnSync(cmd, { stderr: 'pipe' });
      expect(result.exitCode, result.stderr.toString()).toBe(0);
    }
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
}

test('media cleanup counts hard links once and only removes the selected downloads', () => {
  checkSwift(['MediaDisk'], `import Foundation
@main struct Check {
    static func main() async throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let disk = MediaDisk(cache: root)
        func create(_ name: String, _ bytes: Int) throws -> URL {
            let path = root.appendingPathComponent(name)
            try fm.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 1, count: bytes).write(to: path, options: .atomic)
            return path
        }
        let empty = try await disk.scan()
        precondition(empty.isEmpty)
        let draft = try create("voice-notes/take.ogg", 300)
        let queue = try create("store/cache/db", 500)
        let sent = try create("matrix-media/a.webm", 11)
        MediaOrigin(room: "first", own: true, kind: .audio).attach(to: sent)
        let received = try create("matrix-media/b.ogg", 14)
        await disk.attribute(["b.ogg": MediaOrigin(room: "second", own: false, kind: .audio)])
        precondition(MediaOrigin.read(received)?.room == "second")
        let video = try create("matrix-files/v/clip.mp4", 90)
        let alias = video.deletingLastPathComponent().appendingPathComponent("second.mp4")
        try fm.linkItem(at: video, to: alias)
        let avatar = try create("matrix-media/c-avatar.jpg", 3)
        let poster = try create("matrix-media/d-poster.jpg", 6)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 10)], ofItemAtPath: poster.path)
        try fm.createSymbolicLink(at: root.appendingPathComponent("matrix-media/escape"), withDestinationURL: draft)
        try fm.createSymbolicLink(at: root.appendingPathComponent("matrix-files/linked"), withDestinationURL: queue.deletingLastPathComponent())
        let entries = try await disk.scan()
        precondition(entries.bytes == 124 && entries.count == 5)
        precondition(entries.filter { $0.bucket == .avatars }.bytes == 3)
        precondition(entries.filter { $0.bucket == .thumbnails }.bytes == 6)
        precondition(entries.filter { $0.kind == .audio }.bytes == 25)
        let freed = try await disk.remove(entries.filter { $0.origin?.own == true })
        precondition(freed == 11 && fm.fileExists(atPath: received.path))
        let trimmed = try await disk.trim(to: 107)
        precondition(trimmed == 6 && !fm.fileExists(atPath: poster.path))
        let files = try await disk.scan()
        try Data([1,2]).write(to: avatar, options: .atomic)
        let cleared = try await disk.remove(files)
        precondition(cleared == 104 && fm.fileExists(atPath: avatar.path))
        precondition(!fm.fileExists(atPath: video.path) && !fm.fileExists(atPath: alias.path))
        precondition(fm.fileExists(atPath: queue.path) && fm.fileExists(atPath: draft.path))
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var policy = MediaPolicy.load(defaults)
        precondition(!policy.allowsVideo(bytes: 1))
        policy.automatic = true
        policy.limited = true
        policy.limitMB = 500
        policy.save(defaults)
        precondition(MediaPolicy.load(defaults) == policy && policy.budget == 500_000_000)
        precondition(!policy.allowsVideo(bytes: 0) && policy.allowsVideo(bytes: 50_000_000))
        precondition(!policy.allowsVideo(bytes: 50_000_001))
    }
}
`);
}, 30_000);

test('automatic downloads skip unsent, older, oversized and unknown-size videos', () => {
  checkSwift(['MediaDisk', 'MediaDownloads'], `import Foundation
enum StateOfSend { case sent, sending }
struct Asset {
    let fileName: String
    var size = 0
    var posterName: String { "" }
    var fullName: String { fileName }
    var thumbnailName: String { fileName + "-thumbnail" }
}
struct Message {
    let id: String
    var video: Asset?
    var image: Asset?
    var audio: Asset?
    var file: Asset?
    var sendState: StateOfSend = .sent
    var isDeleted = false
    var isOwn = false
}
func moduleLog(_ line: String) { print(line) }

@MainActor final class MatrixAccount {
    var received = [String]()
    func videoFile(roomId: String, messageId: String, directory: URL) async throws -> URL { try write(messageId, directory) }
    func audioFile(roomId: String, messageId: String, directory: URL) async throws -> URL { try write(messageId, directory) }
    func imageFile(roomId: String, messageId: String, full: Bool, directory: URL) async throws -> URL { try write(messageId, directory) }

    func write(_ id: String, _ directory: URL) throws -> URL {
        received.append(id)
        let file = directory.appendingPathComponent(id)
        try Data([2]).write(to: file)
        return file
    }
}

@main struct Check {
    @MainActor static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let directory = root.appendingPathComponent("matrix-media")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let account = MatrixAccount(), cache = MediaDownloads(cache: root)
        defer { UserDefaults.standard.removeObject(forKey: "mux.mediaPolicy") }
        let messages = [Message(id: "old", audio: Asset(fileName: "old"))]
            + (0..<14).map { Message(id: String($0)) }
            + [
                Message(id: "video", video: Asset(fileName: "video", size: 50_000_000)),
                Message(id: "large", video: Asset(fileName: "large", size: 50_000_001)),
                Message(id: "unknown", video: Asset(fileName: "unknown")),
                Message(id: "queued", audio: Asset(fileName: "queued"), sendState: .sending),
                Message(id: "voice", audio: Asset(fileName: "voice"), isOwn: true),
                Message(id: "photo", image: Asset(fileName: "photo"))
            ]
        func read() { cache.observe(messages, room: "one", account: account, directory: directory) }
        cache.update(MediaPolicy())
        read()
        await Task.yield()
        precondition(account.received.isEmpty)
        cache.update(MediaPolicy(automatic: true))
        read()
        read()
        for _ in 0..<100 where account.received.count < 3 { try await Task.sleep(for: .milliseconds(10)) }
        precondition(account.received == ["photo", "voice", "video"])
        let entries = try await cache.disk.scan()
        precondition(entries.filter { $0.origin?.own == true }.count == 1)
    }
}
`);
}, 30_000);
