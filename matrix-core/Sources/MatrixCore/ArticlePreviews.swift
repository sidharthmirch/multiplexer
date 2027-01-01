import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

/// Metadata embedded in a text event. The UI matches it against the authored link before using it.
public struct ArticlePreview: Equatable, Sendable {
    public var matchedURL: String
    public var title: String
    public var summary: String
    public var width: Int
    public var height: Int
    // The encrypted file description stays in MatrixCore and is never sent to the UI or its snapshots.
    var imageSource: String?

    public var imageKey: String { imageSource.map(mediaKey) ?? "" }

    static func from(_ event: EventTimelineItem, edited: Bool) -> [Self] {
        guard event.editSendState == nil, let json = event.lazyProvider.latestJson() else { return [] }
        return parse(json, edited: edited)
    }

    static func parse(_ json: String, edited: Bool) -> [Self] {
        guard let raw = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              raw["type"] as? String == "m.room.message", let content = raw["content"] as? [String: Any] else { return [] }
        let actual = edited ? content["m.new_content"] as? [String: Any] : content
        guard let actual, actual["msgtype"] as? String == "m.text",
              let previews = actual["com.beeper.linkpreviews"] as? [[String: Any]] else { return [] }
        return previews.prefix(8).compactMap { attributes in
            guard let match = (attributes["matched_url"] as? String) ?? (attributes["og:url"] as? String),
                  !match.isEmpty else { return nil }
            let title = attributes["og:title"] as? String ?? ""
            let summary = attributes["og:description"] as? String ?? ""
            let image = imageSource(in: attributes)
            guard !title.isEmpty || !summary.isEmpty || image != nil else { return nil }
            return Self(matchedURL: match, title: title, summary: summary,
                        width: image == nil ? 0 : dimension(attributes["og:image:width"]),
                        height: image == nil ? 0 : dimension(attributes["og:image:height"]), imageSource: image)
        }
    }

    private static func dimension(_ value: Any?) -> Int {
        let number = (value as? Int) ?? (value as? String).flatMap { Int($0) } ?? 0
        return (1...16_384).contains(number) ? number : 0
    }

    private static func imageSource(in attributes: [String: Any]) -> String? {
        let source: [String: Any]
        if let encryption = attributes["beeper:image:encryption"] {
            guard let file = encryption as? [String: Any], let url = file["url"] as? String,
                  url.hasPrefix("mxc://"),
                  attributes["og:image"] == nil || attributes["og:image"] as? String == url else { return nil }
            source = ["file": file]
        } else if let url = attributes["og:image"] as? String, url.hasPrefix("mxc://") {
            source = ["url": url]
        } else { return nil }
        guard let data = try? JSONSerialization.data(withJSONObject: source, options: .sortedKeys),
              let json = String(data: data, encoding: .utf8), (try? MediaSource.fromJson(json: json)) != nil else { return nil }
        return json
    }
}

extension MatrixAccount {
    /// Read from the current room's loaded event so edits and redactions replace any previous source.
    public func articlePreviewImage(roomId: String, eventId: String, matchedURL: String, imageKey: String) async throws -> Data? {
        guard let event = readyTimeline(roomId)?.items.event(of: eventId),
              case .eventId(let id) = event.eventOrTransactionId, id == eventId,
              case .msgLike(let like) = event.content, case .message(let message) = like.kind,
              case .text = message.msgType else { return nil }
        guard let json = ArticlePreview.from(event, edited: message.isEdited).first(where: {
            $0.matchedURL == matchedURL && $0.imageKey == imageKey
        })?.imageSource else { return nil }
        return try await client.getMediaContent(mediaSource: MediaSource.fromJson(json: json))
    }
}
