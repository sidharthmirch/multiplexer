import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

test('inbox rows stay ready during stalled authenticated avatars and sign-out cancels them', () => {
  const directory = mkdtempSync(join(tmpdir(), 'mux-avatars-'));
  const core = (file: string) => readFileSync(join(import.meta.dir, '../matrix-core/Sources/MatrixCore', file + '.swift'), 'utf8');
  const matrix = readFileSync(join(import.meta.dir, '../apps/multiplexer/modules/apple/Matrix.swift'), 'utf8');
  function method(signature: string) {
    const start = matrix.indexOf(signature);
    expect(start).toBeGreaterThan(-1);
    return matrix.slice(start, matrix.indexOf('\n    }', start) + 6);
  }
  try {
    const swift = join(directory, 'Check.swift'), binary = join(directory, 'check');
    writeFileSync(swift, String.raw`
import Foundation
import CryptoKit
${core('SavedSession')}
enum ConversationError: Error { case untrustedEndpoint }
final class ConversationRedirects${core('Conversations').split('final class ConversationRedirects')[1].split('    static func isMatrixID')[0]}
}
${core('PushAvatar').split('extension MatrixPush')[0]}
${core('AvatarDownloads')}
${core('RoomKinds').split('extension RoomSummary')[0]}
${core('RoomName')}
${core('PhoneNumber')}
${core('RoomSummary')}
public struct MergedRoom: Equatable, Sendable { var id: String, network: String, numberLabel: String }
extension RoomSummary { var networks: [String] { [network] }; var opensRoom: String { opens ?? id } }
func mediaKey${core('MatrixAccount').split('func mediaKey')[1].split('extension MessageImage')[0]}

let gif = Data(base64Encoded: "R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7")!
let svg = Data("<svg xmlns='http://www.w3.org/2000/svg' width='9' height='9'><path d='M0 0h9v9z'/></svg>".utf8)

// A synthetic homeserver at the URL loading boundary. Unanswered requests stay open until cancelled.
final class Server: URLProtocol, @unchecked Sendable {
    static let lock = NSLock()
    static var first = [String: Date]()
    static var hits = [String: Int](), cancelled = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let id = request.url!.lastPathComponent
        precondition(request.url!.host == "home.invalid" && request.value(forHTTPHeaderField: "Authorization") != nil)
        precondition(request.timeoutInterval == 15, "avatars need time for a slow first byte")
        precondition(request.url!.query!.contains("timeout_ms=14500"), "the homeserver needs the same allowance")
        // Synapse's default crop thumbnails stop at 96 pixels. Only scaled ones reach the size asked for.
        let original = request.url!.path.contains("/media/download/")
        precondition(original || request.url!.query!.contains("width=160&height=160&method=scale"))
        let count = Self.lock.withLock {
            Self.hits[id, default: 0] += 1
            if Self.hits[id] == 1 { Self.first[id] = Date() }
            return Self.hits[id]!
        }
        if id.hasPrefix("ats") {
            client!.urlProtocol(self, didFailWithError: URLError(.appTransportSecurityRequiresSecureConnection))
            return
        }
        if id.hasPrefix("stall") { return }
        if id.hasPrefix("dead") {
            // the homeserver gives up on a remote server that does not answer.
            DispatchQueue.global().asyncAfter(deadline: .now() + 6) { [self] in
                client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 504, httpVersion: nil, headerFields: [:])!, cacheStoragePolicy: .notAllowed)
                client?.urlProtocolDidFinishLoading(self)
            }
            return
        }
        if id == "late" || id.hasPrefix("body-stall") {
            let answer = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                         headerFields: ["Content-Type": "image/jpeg", "Content-Length": id == "late" ? "\(gif.count)" : "4096"])!
            if id == "late" {
                DispatchQueue.global().asyncAfter(deadline: .now() + 6) { [self] in
                    client?.urlProtocol(self, didReceive: answer, cacheStoragePolicy: .notAllowed)
                    client?.urlProtocol(self, didLoad: gif)
                    client?.urlProtocolDidFinishLoading(self)
                }
            } else {
                client!.urlProtocol(self, didReceive: answer, cacheStoragePolicy: .notAllowed)
                client!.urlProtocol(self, didLoad: Data(repeating: 1, count: 2048))
            }
            return
        }
        if id == "slow" {
            // A picture that keeps arriving for longer than the body idle timeout.
            let answer = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                         headerFields: ["Content-Type": "image/jpeg", "Content-Length": "12288"])!
            client!.urlProtocol(self, didReceive: answer, cacheStoragePolicy: .notAllowed)
            for step in 1...6 {
                DispatchQueue.global().asyncAfter(deadline: .now() + 1.2 * Double(step)) { [self] in
                    client?.urlProtocol(self, didLoad: step == 1 ? gif + Data(count: 2048 - gif.count) : Data(count: 2048))
                    if step == 6 { client?.urlProtocolDidFinishLoading(self) }
                }
            }
            return
        }
        if count == 1 && (id == "timeout" || id == "lost") {
            client!.urlProtocol(self, didFailWithError: URLError(id == "timeout" ? .timedOut : .networkConnectionLost))
            return
        }
        let status = id == "down" ? 503 : count == 1 ? Int(id) ?? 200 : 200
        precondition(original == (id == "400" && count == 2))
        var headers = ["Content-Type": original ? "application/octet-stream" : "image/jpeg"]
        if status == 429 { headers["Retry-After"] = "1" }
        if id == "429" && count == 2 { precondition(Self.lock.withLock { -Self.first[id]!.timeIntervalSinceNow >= 0.99 }) }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
        client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client!.urlProtocol(self, didLoad: id == "svg" ? svg : gif)
        client!.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() { Self.lock.withLock { Self.cancelled += 1 } }
}

final class MatrixAccount {
    let avatars: AvatarDownloads
    init() {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Server.self]
        avatars = AvatarDownloads(configuration: config)
    }
    func savedSession() -> SavedSession {
        SavedSession(userId: "fixture", deviceId: "test", homeserverUrl: "https://home.invalid",
                     accessToken: UUID().uuidString, nativeSlidingSync: true)
    }
    func sdkPicture(url: String, side: UInt64) async throws -> Data { url.hasSuffix("svg") ? svg : gif }
    func avatarFile(roomId: String, directory: URL) async throws -> URL {
        try await pictureFile(url: "mxc://remote.invalid/" + roomId, directory: directory)
    }
    public func pictureFile${core('MatrixAccount').split('public func pictureFile')[1].split('    /// Sends a read receipt')[0]}
}

struct MediaOrigin {}
@MainActor final class Downloads {
    var rooms = [String: String]()
    func downloaded(_ file: URL, origin: MediaOrigin?) {}
}

@main @MainActor final class Check {
    let downloads = Downloads()
    let media = URL(fileURLWithPath: CommandLine.arguments[1])
    var pictureTasks = [String: Task<Void, Never>](), waiting = [String: Set<String>]()
    var failedDownloads: [String: Date] = [:], shownThumbnails = [String: String]()
    let clock: () -> Date = { Date() }
    var changes = [String]()
    func changed(topic: String) { changes.append(topic) }
    ${method('@MainActor private func roomRecord')}
    ${method('@MainActor func cached(_ name: String, topic: String,')}
    ${method('@MainActor private func resetPictures()')}

    static func main() async throws {
        let inbox = Check(), account = MatrixAccount()
        let rooms = (0..<10).map { i in
            RoomSummary(id: "stall\(i)", name: "Chat", isDirect: true, lastMessage: "ready",
                        lastSenderName: "", lastIsOwn: false, lastTimestamp: 1,
                        avatarName: avatarFileName("mxc://remote.invalid/stall\(i)"))
        }
        func rows() -> [[String: Any]] {
            rooms.map { inbox.roomRecord($0, listed: true, account, topic: "rooms/pictures") }
        }
        _ = rows()
        for _ in 0..<100 where Server.lock.withLock({ Server.hits.count < 4 }) {
            try await Task.sleep(for: .milliseconds(10))
        }
        let ready = rows()
        precondition(ready.count == 10 && ready.allSatisfy { $0["avatar"] as? String == "" && $0["lastMessage"] as? String == "ready" })
        precondition(Server.lock.withLock { Server.hits.count == 4 && Server.hits.values.allSatisfy { $0 == 1 } })
        await account.avatars.stop()
        inbox.resetPictures()
        try await Task.sleep(for: .milliseconds(100))
        precondition(Server.lock.withLock { Server.cancelled == 4 && Server.hits.count == 4 })
        precondition(inbox.waiting.isEmpty && inbox.failedDownloads.isEmpty && inbox.changes.isEmpty)
        precondition(!FileManager.default.fileExists(atPath: inbox.media.path))

        let directory = inbox.media
        let congested = MatrixAccount()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<4 {
                group.addTask {
                    _ = try? await congested.avatarFile(roomId: "body-stall\(i)", directory: directory)
                }
            }
            for _ in 0..<100 where Server.lock.withLock({ Server.hits.keys.filter { $0.hasPrefix("body-stall") }.count < 4 }) {
                try await Task.sleep(for: .milliseconds(10))
            }
            precondition(Server.lock.withLock { Server.hits.keys.filter { $0.hasPrefix("body-stall") }.count == 4 })
            let started = ContinuousClock.now
            let fast = try? await congested.avatarFile(roomId: "fast", directory: directory)
            precondition(fast != nil && started.duration(to: .now) < .seconds(8), "stalled bodies kept all slots busy")
            precondition(Server.lock.withLock { Server.cancelled >= 5 }, "a queued request ran without a slot being released")
            await congested.avatars.stop()
        }

        // A server that never answers keeps one slot once it is known, not all four of each round.
        let starved = Task {
            let account = MatrixAccount()
            for i in 0..<12 {
                Task { _ = try? await account.pictureFile(url: "mxc://dead.invalid/dead\(i)", directory: directory) }
            }
            for _ in 0..<100 where Server.lock.withLock({ Server.hits.keys.filter { $0.hasPrefix("dead") }.count < 4 }) {
                try await Task.sleep(for: .milliseconds(10))
            }
            let started = ContinuousClock.now
            _ = try await account.avatarFile(roomId: "healthy", directory: directory)
            precondition(started.duration(to: .now) < .seconds(9), "a dead server kept a healthy one's picture waiting")
            await account.avatars.stop()
        }
        let next = MatrixAccount()
        await withTaskGroup(of: Void.self) { group in
            for id in ["late", "slow", "400", "429", "503", "timeout", "lost", "down", "403"] + Array(repeating: "503", count: 10) {
                group.addTask {
                    let result = try? await next.avatarFile(roomId: id, directory: directory)
                    precondition((result == nil) == (id == "down" || id == "403"))
                }
            }
        }
        try await starved.value
        for id in ["400", "429", "503", "timeout", "lost"] {
            precondition(Server.lock.withLock { Server.hits[id] == 2 })
        }
        precondition(Server.lock.withLock { Server.hits["slow"] == 1 && Server.hits["late"] == 1 })
        precondition(Server.lock.withLock { Server.hits["down"] == 3 && Server.hits["403"] == 1 })
        let cached = inbox.cached(avatarFileName("mxc://remote.invalid/503"), topic: "rooms") { fatalError() }
        precondition(cached.hasPrefix("app:/cache/matrix-media/"))
        // The sync refreshes an expired token, so the picture can load later in this launch.
        do { _ = try await next.avatarFile(roomId: "401", directory: directory); preconditionFailure() }
        catch { precondition((error as? URLError)?.code == .resourceUnavailable) }
        precondition(Server.lock.withLock { Server.hits["401"] == 1 })
        let missing = try? await next.avatarFile(roomId: "404", directory: directory)
        precondition(missing == nil)
        // Exact can freeze the app after it draws an SVG, so one never reaches the cache.
        let vector = try? await next.avatarFile(roomId: "svg", directory: directory)
        precondition(vector == nil && Server.lock.withLock { Server.hits["svg"] == 1 })
        precondition(!FileManager.default.fileExists(atPath: directory.appendingPathComponent(avatarFileName("mxc://remote.invalid/svg")).path))
        // iOS refuses http to a server on the internet: its pictures come through the sdk, SVGs still refused.
        let plain = try await next.avatarFile(roomId: "ats", directory: directory)
        precondition((try? Data(contentsOf: plain)) == gif && Server.lock.withLock { Server.hits["ats"] == 1 })
        let plainVector = try? await next.avatarFile(roomId: "ats-svg", directory: directory)
        precondition(plainVector == nil)
        await next.avatars.stop()
        // A new account object over the same signed-in cache simulates a relaunch.
        let restored = MatrixAccount()
        let again = try? await restored.avatarFile(roomId: "404", directory: directory)
        precondition(again == nil && Server.lock.withLock { Server.hits["404"] == 1 })
        _ = try await restored.avatarFile(roomId: "changed", directory: directory)
        precondition(Server.lock.withLock { Server.hits["changed"] == 1 })
        let marker = directory.appendingPathComponent(mediaKey("mxc://remote.invalid/404") + ".missing")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3601)], ofItemAtPath: marker.path)
        _ = try await restored.avatarFile(roomId: "404", directory: directory)
        precondition(Server.lock.withLock { Server.hits["404"] == 2 })
        precondition(!FileManager.default.fileExists(atPath: marker.path))
        await restored.avatars.stop()
    }
}
`);
    const compile = Bun.spawnSync(['swiftc', '-parse-as-library', '-module-cache-path', join(tmpdir(), 'mux-swift-module-cache'), swift, '-o', binary]);
    expect(compile.exitCode, compile.stderr.toString()).toBe(0);
    const run = Bun.spawnSync([binary, join(directory, 'media')], { timeout: 25_000 });
    expect(run.exitCode, run.stderr.toString()).toBe(0);
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
}, 60_000);
