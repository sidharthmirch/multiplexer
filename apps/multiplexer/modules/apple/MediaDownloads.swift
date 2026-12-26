import Foundation

// the thread can refresh many times per second. keep just the newest batch and
// fetch one original at a time. scrolling back never downloads the entire history.
@MainActor final class MediaDownloads {
    let disk: MediaDisk
    var rooms: [String: String] = [:]
    private(set) var policy = MediaPolicy.load()
    private var origins: [String: MediaOrigin] = [:]
    private var batch: Task<Void, Never>?
    private var cleanup: Task<Void, Never>?
    private var lastBatch: [String] = []
    private var protected: Set<URL> = []
    private var trimRequested = false

    init(cache: URL) {
        disk = MediaDisk(cache: cache)
        scheduleTrim()
    }

    func update(_ value: MediaPolicy) {
        batch?.cancel()
        lastBatch = []
        policy = value
        policy.save()
        cleanup?.cancel()
        cleanup = nil
        scheduleTrim()
    }

    func reset() {
        batch?.cancel()
        cleanup?.cancel()
        cleanup = nil
        lastBatch = []
        origins = [:]
        rooms = [:]
        protected = []
    }

    func prepareForClear() {
        batch?.cancel()
    }

    func downloaded(_ file: URL, origin: MediaOrigin? = nil, opened: Bool = false) {
        origin?.attach(to: file)
        if opened && policy.limited { protected.insert(file.resolvingSymlinksInPath()) }
        scheduleTrim()
    }

    func opened(_ file: URL, request: [String: Any], kind: MediaKind? = nil) {
        let room = request["roomId"] as? String ?? ""
        let id = request["messageId"] as? String ?? ""
        let known = origins[room + "/" + id]
        downloaded(file, origin: MediaOrigin(room: room, own: known?.own, kind: kind ?? known?.kind), opened: true)
    }

    // coalesce bursts of avatar and thumbnail writes. give a player or share sheet
    // time to open a file even when that one file exceeds the entire budget.
    private func scheduleTrim() {
        guard let budget = policy.budget else { return }
        trimRequested = true
        guard cleanup == nil else { return }
        cleanup = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(2))
                guard let self else { return }
                self.trimRequested = false
                let recent = self.protected
                self.protected = []
                defer {
                    if !Task.isCancelled {
                        self.cleanup = nil
                        if !recent.isEmpty || self.trimRequested { self.scheduleTrim() }
                    }
                }
                try await self.disk.trim(to: budget, protecting: recent)
            } catch is CancellationError {
            } catch {
                moduleLog("media cache cleanup failed")
            }
        }
    }

    func observe(_ messages: [Message], room: String, account: MatrixAccount, directory: URL) {
        var current: [String: MediaOrigin] = [:]
        var existing: [String: MediaOrigin] = [:]
        for message in messages {
            let kind: MediaKind? = message.audio != nil ? .audio : message.video != nil ? .videos : message.image != nil ? .images : nil
            guard kind != nil || message.file != nil else { continue }
            let key = room + "/" + message.id
            let origin = MediaOrigin(room: room, own: message.isOwn, kind: kind)
            current[key] = origin
            // recover attribution for pre-upgrade downloads as chats are revisited.
            guard origins[key] == nil else { continue }
            if let name = message.audio?.fileName ?? message.video?.fileName ?? message.image?.fullName {
                existing[name] = origin
            }
            if let name = message.image?.thumbnailName ?? message.video?.posterName, !name.isEmpty {
                existing[name] = MediaOrigin(room: room, own: message.isOwn, kind: .images)
            }
        }
        origins = current
        if !existing.isEmpty { Task { await disk.attribute(existing) } }
        guard policy.automatic else { return }
        let recent = messages.suffix(20).reversed().filter { message in
            guard message.sendState == .sent && !message.isDeleted else { return false }
            if let video = message.video { return policy.allowsVideo(bytes: video.size) }
            if let audio = message.audio { return audio.size <= (policy.budget ?? Int.max) }
            return message.image != nil && message.image?.fullName != message.image?.thumbnailName
        }
        let ids = [room] + recent.map(\.id)
        guard ids != lastBatch else { return }
        lastBatch = ids
        batch?.cancel()
        batch = Task { [weak self] in
            for message in recent {
                guard !Task.isCancelled, let self else { return }
                guard let name = message.video?.fileName ?? message.audio?.fileName ?? message.image?.fullName,
                      !FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path) else { continue }
                let origin = self.origins[room + "/" + message.id]
                do {
                    let file: URL
                    if message.video != nil {
                        file = try await account.videoFile(roomId: room, messageId: message.id, directory: directory)
                    } else if message.audio != nil {
                        file = try await account.audioFile(roomId: room, messageId: message.id, directory: directory)
                    } else {
                        file = try await account.imageFile(roomId: room, messageId: message.id, full: true, directory: directory)
                    }
                    self.downloaded(file, origin: origin)
                } catch {
                    // manual playback can retry a failed download.
                    continue
                }
            }
        }
    }
}
