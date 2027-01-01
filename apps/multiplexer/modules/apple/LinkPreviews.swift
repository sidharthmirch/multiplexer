import CryptoKit
import Foundation
import LinkPresentation
#if os(macOS)
import AppKit
typealias PreviewImage = NSImage
#else
import UIKit
typealias PreviewImage = UIImage
#endif

/// Link previews (R11): a card with a page's title and picture for a link in a message. The phone
/// fetches the page itself with Apple's LinkPresentation, never the Matrix server's preview, so a
/// link in an end-to-end encrypted chat does not reach the server. Each preview is kept in the
/// cache with the downloaded pictures (`matrix-media`), so a chat opened again shows it at once,
/// and Sign Out deletes it with them.
extension Matrix {
    /// `known`: the links of the open chat's loaded messages, whose kept previews are answered.
    /// `fetch`: those of the messages on screen, fetched when no preview is kept yet. Answers the
    /// kept previews: `state` "ready" (a title or a picture) or "none" (the page gave neither, or
    /// could not be read).
    @MainActor func linkPreviews(_ request: [String: Any]) -> [String: Any] {
        let known = (request["known"] as? [String]) ?? [], fetch = Set((request["fetch"] as? [String]) ?? [])
        var items: [[String: Any]] = []
        for url in Set(known) {
            guard let page = URL(string: url), ["http", "https"].contains(page.scheme?.lowercased() ?? "") else { continue }
            let name = Self.linkPreviewName(url)
            if let kept = Self.keptLinkPreview(name, in: media) {
                items.append(kept)
            } else if fetch.contains(url) {
                // a fetch at most once at a time per link; `cached` tells the view's sources (topic
                // "links") when it ends, and leaves a link that failed alone until the next launch.
                _ = cached(name, topic: "links") { [media] in
                    try await Self.fetchLinkPreview(page, url: url, name: name, directory: media)
                }
            }
        }
        return ["items": items]
    }

    /// Only visible, matched previews request media. The SDK resolves and decrypts the event's MXC
    /// attachment. The UI passes an opaque cache key, never a remote image URL or decryption fields.
    @MainActor func articleImages(_ request: [String: Any], account: MatrixAccount) -> [String: Any] {
        let room = request["roomId"] as? String ?? ""
        let visible = Set(request["visible"] as? [String] ?? [])
        let known = request["known"] as? [[String: String]] ?? []
        let items = known.compactMap { item -> [String: Any]? in
            guard let event = item["event"], let url = item["url"], let key = item["key"],
                  !event.isEmpty, !key.isEmpty else { return nil }
            let identity = "\(room)\n\(event)\n\(key)"
            let name = Self.linkPreviewName(identity).replacingOccurrences(of: ".json", with: ".jpg")
            let file = media.appendingPathComponent(name)
            let path: String
            if visible.contains(event) {
                path = cached(name, topic: "articleImages", origin: MediaOrigin(room: room, own: nil, kind: nil),
                              notifyOnFailure: true) {
                    guard let data = try await account.articlePreviewImage(roomId: room, eventId: event, matchedURL: url, imageKey: key),
                          data.count <= 12 * 1024 * 1024, let image = PreviewImage(data: data),
                          let jpeg = Self.smaller(image) else { throw URLError(.cannotDecodeContentData) }
                    try Task.checkCancellation()
                    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try jpeg.data.write(to: file, options: .atomic)
                }
            } else {
                path = FileManager.default.fileExists(atPath: file.path) ? "app:/cache/matrix-media/\(name)" : ""
            }
            let failed = path.isEmpty && downloadIsCoolingDown(name)
            guard !path.isEmpty || failed else { return nil }
            return ["event": event, "key": key, "path": path, "failed": failed]
        }
        return ["items": items]
    }

    /// The kept preview, or nil when there is none: none yet, or a page that gave nothing a day
    /// ago, which is then fetched again. Plain file reads, so a synchronous call can ask too.
    nonisolated static func keptLinkPreview(_ name: String, in media: URL) -> [String: Any]? {
        let file = media.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: file),
              let kept = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let at = (kept["at"] as? NSNumber)?.doubleValue ?? 0
        if kept["state"] as? String == "none", Date().timeIntervalSince1970 - at > 24 * 60 * 60 {
            try? FileManager.default.removeItem(at: file)
            return nil
        }
        let image = kept["image"] as? String ?? ""
        // the disk limit may have expired the picture before the metadata.
        if !image.isEmpty && !FileManager.default.fileExists(atPath: media.appendingPathComponent(image).path) {
            try? FileManager.default.removeItem(at: file)
            return nil
        }
        return ["url": kept["url"] as? String ?? "", "title": kept["title"] as? String ?? "", "summary": "", "imageKey": "",
                "image": image.isEmpty ? "" : "app:/cache/matrix-media/\(image)",
                "width": kept["width"] as? Int ?? 0, "height": kept["height"] as? Int ?? 0,
                "state": kept["state"] as? String ?? "none"]
    }

    /// The preview's file name: the same for the same link.
    nonisolated static func linkPreviewName(_ url: String) -> String {
        "link-" + SHA256.hash(data: Data(url.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined() + ".json"
    }

    /// Fetches the page's title and picture, keeps the picture as a JPEG of at most 900 points a
    /// side, and writes the preview (`state` "none" when the page gave neither, or failed).
    @MainActor static func fetchLinkPreview(_ page: URL, url: String, name: String, directory: URL) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var title = "", imageName = "", width = 0, height = 0
        let provider = LPMetadataProvider()
        provider.timeout = 12
        var metadata: LPLinkMetadata?
        do { metadata = try await provider.startFetchingMetadata(for: page) } catch { moduleLog("matrix: link preview failed for \(page.host ?? ""): \(error)") }
        if let metadata {
            title = (metadata.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if let image = await loadImage(metadata.imageProvider), let jpeg = smaller(image) {
                imageName = name.replacingOccurrences(of: ".json", with: ".jpg")
                try jpeg.data.write(to: directory.appendingPathComponent(imageName), options: .atomic)
                (width, height) = (jpeg.width, jpeg.height)
            }
        }
        let kept: [String: Any] = ["url": url, "title": title, "image": imageName, "width": width, "height": height,
                                   "state": title.isEmpty && imageName.isEmpty ? "none" : "ready",
                                   "at": Date().timeIntervalSince1970]
        let data = try JSONSerialization.data(withJSONObject: kept)
        try data.write(to: directory.appendingPathComponent(name), options: .atomic)
        moduleLog("matrix: link preview \(kept["state"] ?? "") for \(page.host ?? "")")
    }

    private static func loadImage(_ provider: NSItemProvider?) async -> PreviewImage? {
        guard let provider, provider.canLoadObject(ofClass: PreviewImage.self) else { return nil }
        return await withCheckedContinuation { done in
            provider.loadObject(ofClass: PreviewImage.self) { object, _ in done.resume(returning: object as? PreviewImage) }
        }
    }

    private static func smaller(_ image: PreviewImage) -> (data: Data, width: Int, height: Int)? {
        let side = max(image.size.width, image.size.height)
        guard side > 0 else { return nil }
        let scale = min(1, 900 / side)
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        #if os(macOS)
        // one pixel per point, as on the phone: the bitmap is the jpeg's exact size.
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: CGRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { return nil }
        #else
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let drawn = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        guard let data = drawn.jpegData(compressionQuality: 0.8) else { return nil }
        #endif
        return (data, Int(size.width), Int(size.height))
    }
}
