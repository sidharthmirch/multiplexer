import Foundation

/// One transport per account. A stalled remote thumbnail never occupies an SDK request.
actor AvatarDownloads {
    private let transport: URLSession
    private var downloads: [URL: Task<URL, Error>] = [:]
    private var stopped = false
    private var active = 0
    private var queued: [CheckedContinuation<Void, Never>] = []

    init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.timeoutIntervalForResource = 5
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
        guard let request = try PushAvatar.request(session: session, avatar: avatar, side: side, timeout: 5) else {
            throw URLError(.badURL)
        }
        let task = Task {
            try await download(request, to: file)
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

    private func download(_ request: URLRequest, to file: URL) async throws {
        let (data, response) = try await fetch(request)
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              response.mimeType?.hasPrefix("image/") == true, !data.isEmpty else { throw URLError(.badServerResponse) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }
}
