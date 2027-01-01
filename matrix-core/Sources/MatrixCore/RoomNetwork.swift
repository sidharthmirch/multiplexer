import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

/// The chat networks a bridge can bring a room from, by the word in its users' ids. The sdk
/// does not sync a bridge's own state (`m.bridge`), so a room's network comes from those users
/// (`matrix-core/NOTES.md`, "A chat's network").
enum RoomNetwork {
    /// WhatsApp posts newsletters as a service member. Require a confirmed group portal:
    /// the same bot also speaks for itself in its management DM.
    static func channelSenders(serviceMembers: [String], isDirect: Bool, groupPortal: Bool) -> Set<String> {
        guard !isDirect, groupPortal else { return [] }
        return Set(serviceMembers.filter { network(ofBridgeUser: $0) == "whatsapp" })
    }

    /// A room no bridge serves.
    static let matrix = "matrix"

    /// Each network, and the words its bridges name their users with: the bot (`whatsappbot`)
    /// and its ghosts (`whatsapp_<id>`). Messenger's older bridge said "facebook".
    static let words: [(network: String, words: [String])] = [
        ("whatsapp", ["whatsapp"]), ("instagram", ["instagram"]), ("messenger", ["messenger", "facebook"]),
        ("telegram", ["telegram"]), ("signal", ["signal"]), ("discord", ["discord"]), ("linkedin", ["linkedin"]),
    ]

    /// Every network, in the filter sheet's order: Matrix first, as Beeper lists its own
    /// network first, then the bridged ones.
    static var all: [String] { [matrix] + words.map(\.network) + ["imessage"] }

    // These IDs only queue a state lookup. A bot-like ID is no proof of a portal.
    static func mayBeIMessage(serviceMembers: [String], heroes: [String], ownUserId: String) -> Bool {
        let ownServer = server(ownUserId)
        return (serviceMembers + heroes.filter { !ownServer.isEmpty && server($0) == ownServer }).contains {
            let local = $0.prefix { $0 != ":" }
            return local == "@imessagebot" || local.hasPrefix("@imessage_")
        }
    }

    /// A room's network, from the bridge bot it names as a service member (a mautrix bridge
    /// puts `io.element.functional_members` in each room it makes), else from its heroes: a
    /// ghost or a bot of a bridge on this account's own server. `matrix` when none is a bridge's.
    static func of(serviceMembers: [String], heroes: [String], ownUserId: String) -> String {
        let ownServer = server(ownUserId)
        let candidates = serviceMembers + heroes.filter { !ownServer.isEmpty && server($0) == ownServer }
        for userId in candidates {
            if let network = network(ofBridgeUser: userId) { return network }
        }
        return matrix
    }

    #if !MATRIX_CORE_PURE_TESTS
    static func of(_ info: RoomInfo, ownUserId: String) -> String {
        of(serviceMembers: info.serviceMembers, heroes: info.heroes.map(\.userId), ownUserId: ownUserId)
    }
    #endif

    /// The network of a bridge's bot (`@whatsappbot:server`) or ghost (`@whatsapp_123:server`).
    static func network(ofBridgeUser userId: String) -> String? {
        let local = userId.dropFirst().prefix { $0 != ":" }.lowercased()
        return words.first { $0.words.contains { local == "\($0)bot" || local.hasPrefix("\($0)_") } }?.network
    }

    private static func server(_ userId: String) -> String {
        userId.firstIndex(of: ":").map { String(userId[userId.index(after: $0)...]) } ?? ""
    }
}
