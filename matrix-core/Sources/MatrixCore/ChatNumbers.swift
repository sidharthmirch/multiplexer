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
        for i in rooms.indices where rooms[i].network == "whatsapp" && rooms[i].isOneToOne {
            let label = labels[rooms[i].receiver]
            rooms[i].numberLabel = label?.text ?? ""
            rooms[i].hasCustomNumberName = label?.isCustom ?? false
        }
    }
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

    public func nameNumber(roomId: String, name: String) async throws {
        guard let room = try await roomsForSearch().first(where: { $0.id == roomId }),
              room.network == "whatsapp", room.isOneToOne, !room.receiver.isEmpty, !room.numberLabel.isEmpty
        else { throw MatrixCoreError.noRoom(roomId) }
        try await writeName(roomId: roomId, key: "whatsapp:" + room.receiver, name: name,
                            type: ChatNumbers.type, states: numberStates)
    }
}
