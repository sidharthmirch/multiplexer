import Foundation
import ImageIO

/// Whether a downloaded picture is safe for a chat to draw. ImageIO reads no SVG, which Exact would
/// draw on a background thread that leaves a Core Animation transaction open: that can freeze the app.
func isDrawable(_ data: Data) -> Bool {
    CGImageSourceCreateWithData(data as CFData, nil).flatMap(CGImageSourceGetType) != nil
}

/// One transport per account. A stalled remote thumbnail never occupies an SDK request.
actor AvatarDownloads {
    private let transport: URLSession
    private var downloads: [URL: Task<URL, Error>] = [:]
    private var retryAfter: [URL: Date] = [:]
    private var stopped = false
    private var active = 0
    private var queued: [CheckedContinuation<Void, Never>] = []

    init(configuration: URLSessionConfiguration = .ephemeral) {
        // Each request gives up after 5 silent seconds. A slow link that still delivers gets longer.
        configuration.timeoutIntervalForResource = 30
        configuration.urlCache = nil
        transport = URLSession(configuration: configuration, delegate: ConversationRedirects(), delegateQueue: nil)
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        for task in downloads.values { task.cancel() }
        transport.invalidateAndCancel()
        for waiter in queued { waiter.resume() }
        queued.removeAll()
    }

    func load(file: URL, avatar: String, side: UInt64, session: SavedSession) async throws -> URL {
        guard !stopped else { throw CancellationError() }
        if FileManager.default.fileExists(atPath: file.path) { return file }
        if let task = downloads[file] { return try await task.value }
        if let date = retryAfter[file], date > Date() { throw URLError(.resourceUnavailable) }
        retryAfter[file] = nil
        // Synapse's default crop thumbnails stop at 96 pixels, too small for the inbox and Info.
        guard let request = try PushAvatar.request(session: session, avatar: avatar, side: side, method: "scale", timeout: 5),
              let original = try PushAvatar.request(session: session, avatar: avatar, side: nil, timeout: 5) else {
            throw URLError(.badURL)
        }
        // A missing MXC applies to all sizes. Only the URL digest survives a relaunch.
        let marker = file.deletingLastPathComponent().appendingPathComponent(mediaKey(avatar) + ".missing")
        if let date = try? marker.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
            guard date.timeIntervalSinceNow <= -3600 else { throw URLError(.resourceUnavailable) }
            try? FileManager.default.removeItem(at: marker)
        }
        let task = Task {
            try await download(request, original: original, to: file, marker: marker)
            return file
        }
        downloads[file] = task
        defer { downloads[file] = nil }
        return try await task.value
    }

    // Limit requests even on multiplexed connections. Backoff never holds a slot.
    private func fetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
        if active == 4 {
            await withCheckedContinuation { queued.append($0) }
            guard !stopped else { throw CancellationError() }
        } else {
            active += 1
        }
        defer {
            if queued.isEmpty { active -= 1 } else { queued.removeFirst().resume() }
        }
        try Task.checkCancellation()
        return try await transport.data(for: request)
    }

    private func download(_ request: URLRequest, original: URLRequest?, to file: URL, marker: URL) async throws {
        for attempt in 0...2 {
            var minimum: TimeInterval = 0
            do {
                let (data, response) = try await fetch(request)
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                switch http.statusCode {
                case 200:
                    let type = http.mimeType ?? ""
                    // The original keeps the type its uploader gave, which can be generic.
                    guard type.hasPrefix("image/") || (original == nil && type == "application/octet-stream"), isDrawable(data) else { throw URLError(.badServerResponse) }
                    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: file, options: .atomic)
                    return
                case 400, 413:
                    // The server has no thumbnail of this picture: its format or size is not supported.
                    guard let original else { throw URLError(.badServerResponse) }
                    return try await download(original, original: nil, to: file, marker: marker)
                case 404:
                    try FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try Data().write(to: marker, options: .atomic)
                    throw URLError(.resourceUnavailable)
                case 401:
                    // An expired token fails every attempt. A later ask uses the one the sync refreshed.
                    minimum = 60
                case 429, 500...599:
                    minimum = Self.delay(http.value(forHTTPHeaderField: "Retry-After"))
                default:
                    throw URLError(.badServerResponse)
                }
            } catch let error as URLError where [.timedOut, .networkConnectionLost, .notConnectedToInternet,
                                                 .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed].contains(error.code) {
                try Task.checkCancellation()
            }
            // A long server delay still applies on the next render without keeping a sleeper alive.
            guard attempt < 2, minimum <= 30 else {
                retryAfter[file] = Date().addingTimeInterval(max(60, minimum))
                throw URLError(.resourceUnavailable)
            }
            let backoff = 0.5 * Double(1 << attempt) * Double.random(in: 0.8...1.2)
            try await Task.sleep(for: .seconds(max(backoff, minimum)))
        }
    }

    private static func delay(_ header: String?) -> TimeInterval {
        guard let header else { return 0 }
        if let seconds = UInt(header) { return Double(seconds) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: header)?.timeIntervalSinceNow ?? 0
    }
}
