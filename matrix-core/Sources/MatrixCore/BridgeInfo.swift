import Foundation

/// Reads many rooms' bridge state by its own sliding sync request: the sdk's syncs cannot ask for it.
/// Its own connection id and no extensions leave sdk positions, to-device messages and receipts alone (`NOTES.md`).
struct BridgeInfoServer {
    let session: SavedSession
    var timeout: TimeInterval = 15

    /// The rooms the server answered for, one with no bridge state too; nil when it could not.
    func chats(_ roomIds: [String]) async -> [String: BridgedChat]? {
        await state(roomIds, types: BridgedChat.stateTypes)?.mapValues(BridgedChat.init(events:))
    }

    /// Each room's state events of these types, under any state key (a bridge uses its own); nil when the server could not answer.
    func state(_ roomIds: [String], types: [String]) async -> [String: [[String: Any]]]? {
        guard let base = URL(string: session.homeserverUrl) else { return nil }
        var request = URLRequest(url: base.appendingPathComponent("_matrix/client/unstable/org.matrix.simplified_msc3575/sync"),
                                 timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // with no position, each request starts the connection again.
        let room: [String: Any] = ["timeline_limit": 0, "required_state": types.map { [$0, "*"] }]
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "conn_id": "mux-bridge-info", "room_subscriptions": Dictionary(uniqueKeysWithValues: roomIds.map { ($0, room) }),
        ])
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rooms = answer["rooms"] as? [String: [String: Any]] else { return nil }
        return rooms.mapValues { $0["required_state"] as? [[String: Any]] ?? [] }
    }
}
