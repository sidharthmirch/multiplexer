import Foundation

enum ChatNumbers {
    static func fill(_ rooms: inout [RoomSummary], whoamiNames: [String: String] = [:]) {
        let numbers = Set(rooms.filter { $0.network == "whatsapp" && $0.isOneToOne }
            .map(\.receiver).filter { !$0.isEmpty }).sorted()
        guard numbers.count > 1 else { return }
        func usable(_ raw: String?) -> String? {
            guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
            return NumberMask.exposesKnownNumber(trimmed, numbers: numbers) ? nil : trimmed
        }
        let suffixes = NumberMask.suffixes(numbers)
        var profileLabels: [String: String] = [:]
        for number in numbers {
            if let profile = usable(whoamiNames["whatsapp:" + number]) {
                profileLabels[number] = profile
            }
        }
        var taken: [String: Int] = [:]
        for value in profileLabels.values { taken[value.lowercased(), default: 0] += 1 }
        var labels: [String: String] = [:]
        for number in numbers {
            let suffix = suffixes[number] ?? ""
            if let profile = profileLabels[number] {
                labels[number] = (taken[profile.lowercased()] ?? 0) > 1 ? "\(profile) \(suffix)" : profile
            } else {
                labels[number] = "WhatsApp \(suffix)"
            }
        }
        for i in rooms.indices where rooms[i].network == "whatsapp" && rooms[i].isOneToOne {
            rooms[i].numberLabel = labels[rooms[i].receiver] ?? ""
        }
    }
}

extension MatrixAccount {
    func fillNumbers(_ rooms: inout [RoomSummary]) {
        for i in rooms.indices where rooms[i].network == "whatsapp" && rooms[i].isOneToOne {
            rooms[i].receiver = roomKinds.receiver(rooms[i].id) ?? ""
        }
        ChatNumbers.fill(&rooms, whoamiNames: whoamiNames.snapshot())
    }
}
