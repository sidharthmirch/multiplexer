import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

// Exact can freeze the app after it draws an SVG, so none may be left in the cache its images read.
test('an svg reaches no cached picture, whatever type its sender gave it', () => {
  const directory = mkdtempSync(join(tmpdir(), 'mux-svg-'));
  const core = (file: string) => readFileSync(join(import.meta.dir, '../matrix-core/Sources/MatrixCore', file + '.swift'), 'utf8');
  function method(file: string, signature: string) {
    const source = core(file), start = source.indexOf(signature);
    expect(start).toBeGreaterThan(-1);
    return source.slice(start, source.indexOf('\n    }', start) + 6);
  }
  try {
    const swift = join(directory, 'Check.swift'), binary = join(directory, 'check');
    writeFileSync(swift, String.raw`
import Foundation
import ImageIO
${core('AvatarDownloads').split('import ImageIO')[1].split('/// One transport per account')[0]}
enum MatrixCoreError: Error { case noImage(String) }
struct Picture { let source: Data?; let thumbnail: Data?; let name: String }
struct Image { var thumbnailName = "a.gif", fullName = "a.gif", isSticker = false, isAnimated = true }
struct Items { let source: Data; func image(of id: String) -> (Data, Data?, Image)? { (source, nil, Image()) } }
struct Search { let source: Data; func picture(_ id: String) -> Picture? { Picture(source: nil, thumbnail: source, name: "found.jpg") } }
struct Client {
    func getMediaContent(mediaSource: Data) async throws -> Data { mediaSource }
    func getMediaThumbnail(mediaSource: Data, width: UInt64, height: UInt64) async throws -> Data { mediaSource }
}
final class Account {
    let client = Client(), search: Search, items: Items
    init(_ data: Data) { search = Search(source: data); items = Items(source: data) }
    func liveTimeline(_ id: String, limit: Int, timeout: TimeInterval) async throws -> (items: Items, Void) { (items, ()) }
    func mediaItems(_ id: String, for message: String) async -> Items? { nil }
    ${method('MatrixAccount', 'public func imageFile(')}
    ${method('Search', 'public func searchPicture(')}
}

@main struct Check {
    static func main() async throws {
        let gif = Data(base64Encoded: "R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7")!
        let svg = Data("<svg xmlns='http://www.w3.org/2000/svg' width='9' height='9'/>".utf8)
        let root = URL(fileURLWithPath: CommandLine.arguments[1]), files = FileManager.default
        for (data, drawn) in [(gif, true), (svg, false)] {
            let account = Account(data)
            let found = try? await account.searchPicture(eventId: "e", directory: root)
            precondition((found != nil) == drawn, "a search result")
            // an animated picture's original is the file its chat shows.
            let photo = try? await account.imageFile(roomId: "r", messageId: "m", full: true, directory: root)
            precondition((photo != nil) == drawn, "an opened photo")
            try files.removeItemIfThere(root)
        }
        // what an older build kept.
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let vectors = ["plain": svg, "prolog": Data("\u{FEFF} \n<?xml version='1.0'?><!-- a --><svg/>".utf8), "padded": Data(String(repeating: " ", count: 9000).utf8) + svg]
        let kept = ["photo": gif, "x.missing": Data(), "link.json": Data("{}".utf8), "sound": Data([0x4f, 0x67, 0x67, 0x53])]
        for (name, data) in vectors.merging(kept, uniquingKeysWith: { a, _ in a }) { try data.write(to: root.appendingPathComponent(name)) }
        removeVectorPictures(in: root)
        func names() -> Set<String> { Set(try! files.contentsOfDirectory(atPath: root.path).filter { !$0.hasPrefix(".") }) }
        precondition(names() == Set(kept.keys), "left \(names())")
        // once: later downloads are checked as they come.
        try svg.write(to: root.appendingPathComponent("later"))
        removeVectorPictures(in: root)
        precondition(names().contains("later"))
        removeVectorPictures(in: root.appendingPathComponent("none"))
        precondition(!files.fileExists(atPath: root.appendingPathComponent("none").path))
    }
}
extension FileManager { func removeItemIfThere(_ url: URL) throws { if fileExists(atPath: url.path) { try removeItem(at: url) } } }
`);
    const compile = Bun.spawnSync(['swiftc', '-parse-as-library', '-module-cache-path', join(tmpdir(), 'mux-swift-module-cache'), swift, '-o', binary]);
    expect(compile.exitCode, compile.stderr.toString()).toBe(0);
    const run = Bun.spawnSync([binary, join(directory, 'media')], { timeout: 20_000 });
    expect(run.exitCode, run.stderr.toString()).toBe(0);
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
}, 60_000);
