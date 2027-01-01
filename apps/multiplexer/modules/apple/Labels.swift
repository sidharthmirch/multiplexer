import Foundation

extension Matrix {
    @MainActor func labelRequest(_ request: [String: Any]) async throws -> [String: Any] {
        let account = try await signedIn()
        if request["op"] as? String == "labels" {
            let snapshot = try await account.labelsWithRows()
            let rows = snapshot.rows.map { row in
                ["kind": row.kind.rawValue, "id": row.id, "icon": row.icon,
                 "color": row.color, "order": row.order, "hidden": row.hidden] as [String: Any]
            }
            let labels = snapshot.labels.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            guard !labels.isEmpty else { return ["labels": [[String: Any]](), "rows": rows] }
            let rooms = try await account.rooms()
            return ["labels": labels.map { label in
                ["id": label.id, "name": label.name, "rooms": label.roomIds,
                 "unread": rooms.filter {
                     label.contains($0) && !$0.isHidden && !$0.isNumberHidden && $0.foldedInto == nil && $0.isLoudlyUnread
                 }.count] as [String: Any]
            }, "rows": rows]
        }
        guard try sendsReadReceipts(account) else { throw ExactNativeRefusal("a drive changes only a test user's spaces") }
        if let owner = request["owner"] as? String, try account.userId != owner {
            throw ExactNativeRefusal("the account that asked for this has signed out")
        }
        do {
            // the label written: the one asked for, or the new one's id.
            var id = request["id"] as? String ?? ""
            switch request["action"] as? String {
            case "create": id = try await account.createLabel(name: request["name"] as? String ?? "").id
            case "rename": try await account.renameLabel(id: id, name: request["name"] as? String ?? "")
            case "delete": try await account.deleteLabel(id: id)
            case "assign":
                try await account.setLabel(id: id, roomIds: request["rooms"] as? [String] ?? [], included: request["included"] as? Bool ?? false)
            case "look":
                let icon = request["icon"] as? String, color = request["color"] as? String
                guard (request["icon"] == nil || icon != nil), (request["color"] == nil || color != nil) else {
                    throw LabelError.invalidRowSetting
                }
                try await account.setLabelLook(id: id, icon: icon, color: color)
            case "order":
                guard let kind = (request["kind"] as? String).flatMap(LabelRowKind.init(rawValue:)),
                      let order = request["order"] as? String else { throw LabelError.invalidRowSetting }
                try await account.setLabelRowOrder(kind: kind, id: id, order: order)
            case "hide":
                guard let kind = (request["kind"] as? String).flatMap(LabelRowKind.init(rawValue:)),
                      let hidden = request["hidden"] as? Bool else { throw LabelError.invalidRowSetting }
                try await account.setLabelRowHidden(kind: kind, id: id, hidden: hidden)
            default: throw ExactNativeRefusal("unknown space action")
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
