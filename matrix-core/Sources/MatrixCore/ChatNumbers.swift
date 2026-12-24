import Foundation

enum ChatNumbers {
    static func fill(_ rooms: inout [RoomSummary]) {
        let numbers = Set(rooms.filter { $0.network == "whatsapp" && $0.isOneToOne }
            .map(\.receiver).filter { !$0.isEmpty }).sorted()
        guard numbers.count > 1 else { return }
        let suffixes = NumberMask.suffixes(numbers)
        for i in rooms.indices where rooms[i].network == "whatsapp" && rooms[i].isOneToOne {
            rooms[i].numberLabel = suffixes[rooms[i].receiver].map { "WhatsApp \($0)" } ?? ""
        }
    }
}

extension MatrixAccount {
    func fillNumbers(_ rooms: inout [RoomSummary]) {
        for i in rooms.indices where rooms[i].network == "whatsapp" && rooms[i].isOneToOne {
            rooms[i].receiver = roomKinds.receiver(rooms[i].id) ?? ""
        }
        ChatNumbers.fill(&rooms)
    }
}
