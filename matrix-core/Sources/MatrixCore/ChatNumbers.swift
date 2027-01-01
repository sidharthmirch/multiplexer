import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

enum ChatNumbers {
    static let type = "com.ramimaalouf.multiplexer.numbers"

    static func fill(_ rooms: inout [RoomSummary], names: [String: String], whoamiNames: [String: String] = [:]) {
        let numbers = Set(rooms.filter { $0.network == "whatsapp" && $0.isOneToOne }
            .map(\.receiver).filter { !$0.isEmpty }).sorted()
        guard numbers.count > 1 else { return }
        let labels = labels(numbers, names: names, whoamiNames: whoamiNames)
        for i in rooms.indices where rooms[i].network == "whatsapp" && rooms[i].isOneToOne {
            let label = labels[rooms[i].receiver]
            rooms[i].numberLabel = label?.text ?? ""
            rooms[i].hasCustomNumberName = label?.isCustom ?? false
        }
    }

    static func labels(_ numbers: [String], names: [String: String], whoamiNames: [String: String])
        -> [String: (text: String, isCustom: Bool)] {
        func usable(_ raw: String?) -> String? {
            guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
            return NumberMask.exposesKnownNumber(trimmed, numbers: numbers) ? nil : trimmed
        }
        let suffixes = NumberMask.suffixes(numbers)
        var customLabels: [String: String] = [:]
        var profileLabels: [String: String] = [:]
        for number in numbers {
            let key = "whatsapp:" + number
            if let custom = usable(names[key]) {
                customLabels[number] = custom
            } else if let profile = usable(whoamiNames[key]) {
                profileLabels[number] = profile
            }
        }
        var taken: [String: Int] = [:]
        for value in customLabels.values { taken[value.lowercased(), default: 0] += 1 }
        for value in profileLabels.values { taken[value.lowercased(), default: 0] += 1 }
        var labels: [String: (text: String, isCustom: Bool)] = [:]
        for number in numbers {
            let suffix = suffixes[number] ?? ""
            if let custom = customLabels[number] {
                labels[number] = (custom, true)
            } else if let profile = profileLabels[number] {
                labels[number] = ((taken[profile.lowercased()] ?? 0) > 1 ? "\(profile) \(suffix)" : profile, false)
            } else {
                labels[number] = ("WhatsApp \(suffix)", false)
            }
        }
        return labels
    }
}

/// Opaque selections are tied to one MatrixAccount and never embed the phone number.
final class NumberSelections: @unchecked Sendable {
    private let lock = NSLock()
    private var handles: [String: String] = [:]

    func handle(for key: String) -> String {
        lock.withLock {
            if let id = handles[key] { return id }
            let id = UUID().uuidString
            handles[key] = id
            return id
        }
    }

    func keys(for ids: Set<String>) -> Set<String> {
        lock.withLock { Set(handles.compactMap { ids.contains($0.value) ? $0.key : nil }) }
    }
}

public struct WhatsAppLine: Sendable {
    public let id: String
    public let label: String
    public let hasCustomName: Bool
    public let roomId: String
    public let inbox: String
    public let mute: String
    public let includesPinned: Bool
    public let chats: [RoomSummary]
}

extension MatrixAccount {
    /// Returns whether multiple WhatsApp numbers need profile names.
    func fillNumbers(_ rooms: inout [RoomSummary]) async -> Bool {
        for i in rooms.indices where rooms[i].network == "whatsapp" && rooms[i].isOneToOne {
            rooms[i].receiver = roomKinds.receiver(rooms[i].id) ?? ""
        }
        guard Set(rooms.map(\.receiver).filter { !$0.isEmpty }).count > 1 else { return false }
        let stored = CustomNames.names(json: try? await client.accountData(eventType: ChatNumbers.type))
        ChatNumbers.fill(&rooms, names: numberStates.names(stored: stored), whoamiNames: whoamiPoller.names.snapshot())
        return true
    }

    public func nameNumber(roomId: String, name: String, lineId: String? = nil) async throws {
        let key = try await numberKey(roomId: roomId, lineId: lineId)
        try await writeName(roomId: roomId, key: key, name: name,
                            type: ChatNumbers.type, states: numberStates)
    }

    func numberKey(roomId: String, lineId: String?) async throws -> String {
        guard var room = try await roomsForSearch().first(where: { $0.id == roomId }),
              client.rooms().contains(where: { $0.id() == roomId && $0.membership() == .joined }) else {
            throw MatrixCoreError.noRoom(roomId)
        }
        room.receiver = roomKinds.receiver(roomId) ?? ""
        guard let key = ScopeSettings.numberKey(room),
              lineId.map({ numberSelections.keys(for: [$0]).contains(key) }) ?? true else {
            throw MatrixCoreError.noRoom(roomId)
        }
        return key
    }

    public func whatsAppLines() async throws -> (lines: [WhatsAppLine], unresolvedGroups: Int) {
        let rooms = try await roomsForSearch().filter {
            $0.network == "whatsapp" && $0.mergeId == nil && !$0.isHidden
        }
        let chats = try await currentNumberVisibility(rooms)
        let byLine = Dictionary(grouping: chats.filter { ScopeSettings.numberKey($0) != nil }, by: \.receiver)
        let stored = CustomNames.names(json: try? await client.accountData(eventType: ChatNumbers.type))
        let settings = try await scopeSettings()
        let names = ChatNumbers.labels(byLine.keys.sorted(), names: numberStates.names(stored: stored),
                                       whoamiNames: whoamiPoller.names.snapshot())
        let lines = byLine.compactMap { number, rooms -> WhatsAppLine? in
            guard let room = rooms.first, let name = names[number], let key = ScopeSettings.numberKey(room) else { return nil }
            let rule = settings.numberRule(key)
            return WhatsAppLine(id: numberSelections.handle(for: key), label: name.text, hasCustomName: name.isCustom,
                                roomId: room.id, inbox: rule.inbox, mute: rule.mute, includesPinned: rule.includesPinned,
                                chats: rooms)
        }.sorted { ($0.label.lowercased(), $0.id) < ($1.label.lowercased(), $1.id) }
        return (lines, chats.filter { !$0.isOneToOne }.count)
    }
}
