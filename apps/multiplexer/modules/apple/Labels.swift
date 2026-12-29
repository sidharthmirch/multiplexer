import Foundation

extension Matrix {
    @MainActor func labelRequest(_ request: [String: Any]) async throws -> [String: Any] {
        let account = try await signedIn()
        if request["op"] as? String == "labels" {
            let labels = try await account.labels().sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            guard !labels.isEmpty else { return ["labels": [[String: Any]]()] }
            let rooms = try await account.rooms()
            return ["labels": labels.map { label in
                ["id": label.id, "name": label.name, "rooms": label.roomIds,
                 "unread": rooms.filter { label.contains($0) && !$0.isHidden && $0.foldedInto == nil && $0.isLoudlyUnread }.count] as [String: Any]
            }]
        }
        guard try sendsReadReceipts(account) else { throw ExactNativeRefusal("a drive changes only a test user's labels") }
        do {
            // the label written: the one asked for, or the new one's id.
            var id = request["id"] as? String ?? ""
            switch request["action"] as? String {
            case "create": id = try await account.createLabel(name: request["name"] as? String ?? "").id
            case "rename": try await account.renameLabel(id: id, name: request["name"] as? String ?? "")
            case "delete": try await account.deleteLabel(id: id)
            case "assign":
                try await account.setLabel(id: id, roomIds: request["rooms"] as? [String] ?? [], included: request["included"] as? Bool ?? false)
            default: throw ExactNativeRefusal("a label action is create, rename, delete or assign")
            }
            if let action = request["action"] as? String, ["assign", "delete"].contains(action) {
                try await account.refreshGroupMutes(kind: "label", deletedLabel: action == "delete" ? id : nil)
            }
            return ["ok": true, "id": id, "error": ""]
        } catch let error as LabelError {
            return ["ok": false, "id": "", "error": error.localizedDescription]
        }
    }
}
