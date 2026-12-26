import Darwin
import Foundation

struct MediaPolicy: Codable, Equatable, Sendable {
    var automatic = false
    var videoMB = 50
    var limited = false
    var limitMB = 1000

    var budget: Int? { limited ? limitMB * 1_000_000 : nil }

    func allowsVideo(bytes: Int) -> Bool {
        automatic && bytes > 0 && bytes <= videoMB * 1_000_000 && bytes <= (budget ?? Int.max)
    }

    private static let key = "mux.mediaPolicy"
    static func load(_ defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: key), let value = try? JSONDecoder().decode(Self.self, from: data),
              (1...100).contains(value.videoMB), (100...10000).contains(value.limitMB) else { return Self() }
        return value
    }

    func save(_ defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}

enum MediaKind: String, CaseIterable, Codable, Sendable {
    case images = "Images", videos = "Videos", audio = "Audio", other = "Other"

    static func infer(_ file: URL) -> Self {
        switch file.pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "avif", "bmp", "tiff": .images
        case "mov", "m4v", "mp4", "webm", "3gp", "mkv", "avi", "mpeg": .videos
        case "ogg", "opus", "m4a", "mp3", "aac", "wav", "amr", "flac", "caf", "aiff": .audio
        default: .other
        }
    }
}

enum MediaBucket: String, CaseIterable, Sendable {
    case attachments = "Attachments", avatars = "Avatars", thumbnails = "Thumbnails"

    static func infer(_ file: URL) -> Self {
        let stem = file.deletingPathExtension().lastPathComponent
        if ["-avatar", "-picture", "-portrait"].contains(where: stem.hasSuffix) { return .avatars }
        if stem.hasSuffix("-thumbnail") || stem.hasSuffix("-poster") || stem.hasPrefix("link-") { return .thumbnails }
        return .attachments
    }
}

// metadata follows the inode, including share links, and disappears with the cache file.
// older files without a tag remain clearable by type, without guessing who sent them.
struct MediaOrigin: Codable, Equatable, Sendable {
    let room: String
    let own: Bool?
    let kind: MediaKind?

    private static let attribute = "com.ramimaalouf.mux.media"
    func attach(to file: URL) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        _ = data.withUnsafeBytes {
            setxattr(file.path, Self.attribute, $0.baseAddress, data.count, 0, XATTR_NOFOLLOW | XATTR_CREATE)
        }
    }

    static func read(_ file: URL) -> Self? {
        var buffer = [UInt8](repeating: 0, count: 2048)
        let count = getxattr(file.path, attribute, &buffer, buffer.count, 0, XATTR_NOFOLLOW)
        guard count > 0 else { return nil }
        return try? JSONDecoder().decode(Self.self, from: Data(buffer.prefix(count)))
    }
}

struct MediaEntry: Sendable {
    let inode: UInt64
    var paths: [URL]
    let bytes: Int
    let modified: Date
    let kind: MediaKind
    let bucket: MediaBucket
    let origin: MediaOrigin?
}

extension Array where Element == MediaEntry {
    var bytes: Int { reduce(0) { $0 + $1.bytes } }
}

// serialize maintenance off the main thread. only enumerate the two download roots,
// never the sdk databases, temporary recordings, uploads or the rest of caches.
actor MediaDisk {
    let media: URL
    let files: URL
    private let fm = FileManager.default

    init(cache: URL) {
        let cache = cache.resolvingSymlinksInPath()
        media = cache.appendingPathComponent("matrix-media", isDirectory: true)
        files = cache.appendingPathComponent("matrix-files", isDirectory: true)
    }

    private func children(_ directory: URL) throws -> [URL] {
        guard fm.fileExists(atPath: directory.path) else { return [] }
        guard try fm.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory else {
            return []
        }
        return try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
    }

    func attribute(_ origins: [String: MediaOrigin]) {
        for (name, origin) in origins {
            let path = media.appendingPathComponent(name)
            if fm.fileExists(atPath: path.path) { origin.attach(to: path) }
        }
    }

    func scan() throws -> [MediaEntry] {
        var entries: [UInt64: MediaEntry] = [:]
        func add(_ path: URL, shared: Bool) throws {
            let attrs: [FileAttributeKey: Any]
            do { attrs = try fm.attributesOfItem(atPath: path.path) }
            catch CocoaError.fileReadNoSuchFile { return }
            guard attrs[.type] as? FileAttributeType == .typeRegular,
                  let inode = attrs[.systemFileNumber] as? UInt64,
                  let size = attrs[.size] as? Int, let modified = attrs[.modificationDate] as? Date else { return }
            if entries[inode] != nil {
                entries[inode]?.paths.append(path)
                return
            }
            let origin = MediaOrigin.read(path)
            let bucket: MediaBucket = shared ? .attachments : .infer(path)
            let kind = !shared && path.lastPathComponent.hasPrefix("link-") ? MediaKind.other : origin?.kind ?? .infer(path)
            entries[inode] = MediaEntry(inode: inode, paths: [path], bytes: size, modified: modified,
                                        kind: kind, bucket: bucket, origin: origin)
        }
        for path in try children(media) { try add(path, shared: false) }
        for folder in try children(files) {
            for path in try children(folder) { try add(path, shared: true) }
        }
        return Array(entries.values)
    }

    // recheck identity after confirmation. unlink cannot recursively remove a directory.
    func remove(_ entries: [MediaEntry]) throws -> Int {
        var removed = 0
        for entry in entries {
            var complete = true
            for path in entry.paths {
                let parent = path.standardizedFileURL.deletingLastPathComponent()
                guard parent.path == media.path || parent.deletingLastPathComponent().path == files.path,
                      path.resolvingSymlinksInPath().path == path.standardizedFileURL.path,
                      let info = try? fm.attributesOfItem(atPath: path.path),
                      info[.type] as? FileAttributeType == .typeRegular,
                      info[.systemFileNumber] as? UInt64 == entry.inode,
                      info[.modificationDate] as? Date == entry.modified else { complete = false; continue }
                if unlink(path.path) != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                if parent.deletingLastPathComponent().path == files.path { rmdir(parent.path) }
            }
            if complete { removed += entry.bytes }
        }
        return removed
    }

    @discardableResult
    func trim(to budget: Int, protecting recent: Set<URL> = []) throws -> Int {
        try Task.checkCancellation()
        let entries = try scan()
        var excess = entries.bytes - budget
        guard excess > 0 else { return 0 }
        var expired: [MediaEntry] = []
        for entry in entries.sorted(by: { $0.modified < $1.modified }) where excess > 0 {
            if entry.paths.contains(where: recent.contains) { continue }
            expired.append(entry)
            excess -= entry.bytes
        }
        try Task.checkCancellation()
        return try remove(expired)
    }
}
