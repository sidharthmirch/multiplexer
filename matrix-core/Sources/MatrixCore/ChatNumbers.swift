import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

enum ChatNumbers {
    static let type = "com.ramimaalouf.multiplexer.numbers"

    static func fill(_ rooms: inout [RoomSummary], names: [String: String]) {
        let numbers = Set(rooms.filter { $0.network == "whatsapp" && $0.isOneToOne }
            .map(\.receiver).filter { !$0.isEmpty }).sorted()
        guard numbers.count > 1 else { return }
        var labels: [String: (text: String, isCustom: Bool)] = [:]
        for (index, number) in numbers.enumerated() {
            var length = 4
            while length < number.count && numbers.contains(where: { $0 != number && $0.hasSuffix(number.suffix(length)) }) {
                length += 1
            }
            // A short ID or a collision up to the first digit must never expose the entire ID.
            let fallback = length < number.count ? "WhatsApp ··\(number.suffix(length))" : "WhatsApp #\(index + 1)"
            let name = names["whatsapp:" + number] ?? ""
            let digits = name.filter(\.isNumber)
            let isCustom = !name.isEmpty && !numbers.contains(where: { digits.contains($0) })
            labels[number] = (isCustom ? name : fallback, isCustom)
        }
        for i in rooms.indices where rooms[i].network == "whatsapp" && rooms[i].isOneToOne {
            let label = labels[rooms[i].receiver]
            rooms[i].numberLabel = label?.text ?? ""
            rooms[i].hasCustomNumberName = label?.isCustom ?? false
        }
    }
}

extension MatrixAccount {
    func fillNumbers(_ rooms: inout [RoomSummary]) async {
        for i in rooms.indices where rooms[i].network == "whatsapp" && rooms[i].isOneToOne {
            rooms[i].receiver = roomKinds.receiver(rooms[i].id) ?? ""
        }
        guard Set(rooms.map(\.receiver).filter { !$0.isEmpty }).count > 1 else { return }
        let stored = CustomNames.names(json: try? await client.accountData(eventType: ChatNumbers.type))
        ChatNumbers.fill(&rooms, names: numberStates.names(stored: stored))
    }

    public func nameNumber(roomId: String, name: String) async throws {
        guard let room = try await roomsForSearch().first(where: { $0.id == roomId }),
              room.network == "whatsapp", room.isOneToOne, !room.receiver.isEmpty, !room.numberLabel.isEmpty
        else { throw MatrixCoreError.noRoom(roomId) }
        try await writeName(roomId: roomId, key: "whatsapp:" + room.receiver, name: name,
                            type: ChatNumbers.type, states: numberStates)
    }
}
