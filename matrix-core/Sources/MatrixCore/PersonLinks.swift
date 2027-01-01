import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Local records keep opaque endpoint identities and room references. Names and address-book
/// fields are looked up again from current permissions whenever the review is shown.
struct PersonLinkState: Codable, Equatable, Sendable {
    struct Member: Codable, Equatable, Sendable {
        let endpoint: String
        let room: String
    }

    struct Link: Codable, Equatable, Sendable {
        let id: String
        let members: [Member]
        var attemptedMerge: Bool? = nil
        var defaultRoom: String? = nil
        var alwaysReplyOnDefault: Bool? = nil
        var separateInInbox: Bool? = nil

        // Older records wrote false after an explicit Unmerge.
        var groupsInInbox: Bool { !(separateInInbox ?? (attemptedMerge == false)) }
    }

    struct Pair: Codable, Hashable, Sendable {
        let first: String
        let second: String

        init(_ a: String, _ b: String) {
            first = min(a, b)
            second = max(a, b)
        }
    }

    private(set) var links: [Link] = []
    private(set) var dismissed: Set<Pair> = []

    func isDismissed(_ a: String, _ b: String) -> Bool { dismissed.contains(Pair(a, b)) }

    mutating func keepSeparate(_ endpoints: [String], dismissed: Bool) {
        for (i, a) in endpoints.enumerated() {
            for b in endpoints.dropFirst(i + 1) {
                if dismissed { self.dismissed.insert(Pair(a, b)) }
                else { self.dismissed.remove(Pair(a, b)) }
            }
        }
    }

    mutating func link(_ members: [Member]) throws -> Link {
        let selected = Set(members.map(\.endpoint))
        guard members.count >= 2, selected.count == members.count else { throw PersonLinkError.changed }
        let overlaps = links.filter { !selected.isDisjoint(with: $0.members.map(\.endpoint)) }
        if let existing = overlaps.first, overlaps.count == 1,
           Set(existing.members.map(\.endpoint)) == selected {
            guard Set(existing.members.map(\.room)) == Set(members.map(\.room)),
                  members.allSatisfy(existing.members.contains) else { throw PersonLinkError.changed }
            return existing
        }
        guard overlaps.isEmpty else { throw PersonLinkError.overlap }
        let result = Link(id: UUID().uuidString.lowercased(), members: members)
        links.append(result)
        keepSeparate(members.map(\.endpoint), dismissed: false)
        return result
    }

    mutating func unlink(_ id: String) { links.removeAll { $0.id == id } }

    mutating func markMerge(_ id: String, attempted: Bool) {
        if let index = links.firstIndex(where: { $0.id == id }) { links[index].attemptedMerge = attempted }
    }

    mutating func separateInbox(_ id: String) {
        if let index = links.firstIndex(where: { $0.id == id }) {
            links[index].separateInInbox = true
        }
    }

    mutating func setInboxDefaults(_ id: String, room: String?, always: Bool? = nil) {
        guard let index = links.firstIndex(where: { $0.id == id }) else { return }
        if let room, links[index].members.contains(where: { $0.room == room }) {
            links[index].defaultRoom = room
        }
        if let always { links[index].alwaysReplyOnDefault = always }
    }
}

enum PersonLinkError: LocalizedError {
    case changed, overlap

    var errorDescription: String? {
        switch self {
        case .changed: return "These chats changed. Review the current chats and try again."
        case .overlap: return "A chat is already linked. Unlink it before choosing a different set of chats."
        }
    }
}

public struct PersonLinkReview: Sendable {
    public let suggestions: [MergeSuggestion]
    public let linked: [LinkedPerson]
    public let dismissed: [MergeSuggestion]
    public let eligible: [String]
    public let emailRooms: [String]
}

public struct LinkedPerson: Sendable {
    public let id: String
    public let name: String
    public let rooms: [String]
    public let merge: String
}

public struct PersonLinkChange: Sendable {
    public let id: String
    public let problem: String
}

#if !MATRIX_CORE_PURE_TESTS
/// Persists next to the account's SDK store, in its own no-backup directory. The queue also
/// keeps an unlink from racing a link followed by a write to the existing synced merge store.
final class DevicePersonLinks: @unchecked Sendable {
    private let directory: URL
    private let lock = NSLock()
    let writes = PersonLinkWrites()

    init(storeDirectory: URL) { directory = storeDirectory.appendingPathComponent("private-people", isDirectory: true) }

    func read() throws -> PersonLinkState {
        try lock.withLock {
            let file = directory.appendingPathComponent("links-v1.json")
            do { return try JSONDecoder().decode(PersonLinkState.self, from: Data(contentsOf: file)) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile { return PersonLinkState() }
        }
    }

    func save(_ state: PersonLinkState) throws {
        try lock.withLock {
            var folder = directory
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try folder.setResourceValues(flags)
            try JSONEncoder().encode(state).write(to: folder.appendingPathComponent("links-v1.json"),
                                                  options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    static func key(_ identity: PersonEndpoint) -> String {
        let parts = [identity.network, identity.login, identity.peer]
        let framed = parts.map { "\($0.utf8.count):\($0)" }.joined()
        return SHA256.hash(data: Data(framed.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

actor PersonLinkWrites {
    private var pending: Task<PersonLinkChange, Error>?

    func run(_ work: @escaping @Sendable () async throws -> PersonLinkChange) async throws -> PersonLinkChange {
        let before = pending
        let next = Task {
            _ = try? await before?.value
            return try await work()
        }
        pending = next
        return try await next.value
    }
}
#endif
