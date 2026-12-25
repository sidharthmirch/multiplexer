import Foundation
import ImageIO

/// Whether a downloaded picture is safe for a chat to draw. ImageIO reads no SVG, which Exact would
/// draw on a background thread that leaves a Core Animation transaction open: that can freeze the app.
func isDrawable(_ data: Data) -> Bool {
    CGImageSourceCreateWithData(data as CFData, nil).flatMap(CGImageSourceGetType) != nil
}

/// Removes the SVGs an older build kept among the downloaded pictures, once: later downloads pass
/// `isDrawable`. An SVG starts with a tag, which no other file kept there does.
func removeVectorPictures(in directory: URL) {
    let files = FileManager.default, marker = directory.appendingPathComponent(".svg-checked")
    guard !files.fileExists(atPath: marker.path),
          let kept = try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
    for file in kept {
        guard let handle = try? FileHandle(forReadingFrom: file) else { continue }
        defer { try? handle.close() }
        guard let start = try? handle.read(upToCount: 4096), !start.isEmpty else { continue }
        let first = String(decoding: start, as: UTF8.self).unicodeScalars.first { !$0.properties.isWhitespace && $0 != "\u{FEFF}" }
        if first == nil || first == "<" { try? files.removeItem(at: file) }
    }
    try? Data().write(to: marker)
}

/// One transport per account. A stalled remote thumbnail never occupies an SDK request.
actor AvatarDownloads {
    private static let firstByteTimeout: TimeInterval = 15
    private let transferQueue = DispatchQueue(label: "matrix.avatar-downloads")
    private let transport: URLSession
    private var downloads: [URL: Task<URL, Error>] = [:]
    private var retryAfter: [URL: Date] = [:]
    private var stopped = false
    /// The picture server of each transfer under way, and of each that waits for a slot.
    private var active: [String] = []
    private var queued: [(server: String, start: CheckedContinuation<Void, Never>)] = []
    /// Servers whose last picture failed after a long wait. They share one slot until one answers.
    private var slow: Set<String> = []

    init(configuration: URLSessionConfiguration = .ephemeral) {
        // Give the homeserver time to generate a thumbnail within the overall transfer cap.
        configuration.timeoutIntervalForResource = 30
        configuration.urlCache = nil
        let delegates = OperationQueue()
        delegates.maxConcurrentOperationCount = 1
        delegates.underlyingQueue = transferQueue
        transport = URLSession(configuration: configuration, delegate: ConversationRedirects(), delegateQueue: delegates)
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        for task in downloads.values { task.cancel() }
        transport.invalidateAndCancel()
        for waiter in queued { waiter.start.resume() }
        queued.removeAll()
    }

    func load(file: URL, avatar: String, side: UInt64, session: SavedSession) async throws -> URL {
        guard !stopped else { throw CancellationError() }
        if FileManager.default.fileExists(atPath: file.path) { return file }
        if let task = downloads[file] { return try await task.value }
        if let date = retryAfter[file], date > Date() { throw URLError(.resourceUnavailable) }
        retryAfter[file] = nil
        // Synapse's default crop thumbnails stop at 96 pixels, too small for the inbox and Info.
        guard let request = try PushAvatar.request(session: session, avatar: avatar, side: side, method: "scale", timeout: Self.firstByteTimeout),
              let original = try PushAvatar.request(session: session, avatar: avatar, side: nil, timeout: Self.firstByteTimeout) else {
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

    private func hasSlot(_ server: String) -> Bool {
        active.count < 4 && !(slow.contains(server) && active.contains(where: slow.contains))
    }

    // Hand each slot to the oldest waiter that may have it. Retries rejoin after sleeping, behind other pictures.
    private func fetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
        // the path ends with the picture's server and its id there.
        let server = request.url?.deletingLastPathComponent().lastPathComponent ?? ""
        if hasSlot(server) {
            active.append(server)
        } else {
            await withCheckedContinuation { queued.append((server, $0)) }
            guard !stopped else { throw CancellationError() }
        }
        let started = ContinuousClock.now
        var answered = false
        defer {
            if answered { slow.remove(server) } else if started.duration(to: .now) >= .seconds(5) { slow.insert(server) }
            active.remove(at: active.firstIndex(of: server)!)
            while let next = queued.firstIndex(where: { hasSlot($0.server) }) {
                let waiter = queued.remove(at: next)
                active.append(waiter.server)
                waiter.start.resume()
            }
        }
        try Task.checkCancellation()
        // stop() cancels both the shared jobs and their URLSession tasks.
        let result: (Data, URLResponse) = try await withCheckedThrowingContinuation { completion in
            let task = transport.dataTask(with: request)
            task.delegate = Transfer(queue: transferQueue, completion: completion)
            task.resume()
        }
        answered = (result.1 as? HTTPURLResponse).map { $0.statusCode < 500 } ?? false
        return result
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

    // URLSession delivers response/data/completion and the idle timer on the same serial queue.
    // Redirects still go to the session delegate, ConversationRedirects.
    private final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private static let idleTimeout: DispatchTimeInterval = .seconds(5)
        private let queue: DispatchQueue
        private let completion: CheckedContinuation<(Data, URLResponse), Error>
        private var body = Data()
        private var timer: DispatchSourceTimer?
        private var timedOut = false

        init(queue: DispatchQueue, completion: CheckedContinuation<(Data, URLResponse), Error>) {
            self.queue = queue
            self.completion = completion
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.setEventHandler { [weak self, weak dataTask] in
                self?.timedOut = true
                dataTask?.cancel()
            }
            timer.schedule(deadline: .now() + Self.idleTimeout)
            self.timer = timer
            timer.activate()
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            body.append(data)
            timer?.schedule(deadline: .now() + Self.idleTimeout)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            timer?.cancel()
            if timedOut {
                completion.resume(throwing: URLError(.timedOut))
            } else if let error {
                completion.resume(throwing: error)
            } else if let response = task.response {
                completion.resume(returning: (body, response))
            } else {
                completion.resume(throwing: URLError(.badServerResponse))
            }
        }
    }
}
