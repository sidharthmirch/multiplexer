import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

struct PushRulesServer {
    let session: SavedSession

    static func endpoint(_ base: URL, id: String? = nil, position: GroupMute.Position? = nil,
                         enabled: Bool = false) throws -> URL {
        guard var url = URLComponents(url: base, resolvingAgainstBaseURL: false) else { throw URLError(.badURL) }
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func escape(_ text: String) -> String {
            text.addingPercentEncoding(withAllowedCharacters: unreserved)!
        }
        if !url.percentEncodedPath.hasSuffix("/") { url.percentEncodedPath += "/" }
        url.percentEncodedPath += "_matrix/client/v3/pushrules/"
        if let id { url.percentEncodedPath += "global/override/" + escape(id) }
        if enabled { url.percentEncodedPath += "/enabled" }
        switch position {
        case .after(let parent): url.percentEncodedQuery = "after=" + escape(parent)
        case .before(let next): url.percentEncodedQuery = "before=" + escape(next)
        default: url.percentEncodedQuery = nil
        }
        guard let result = url.url else { throw URLError(.badURL) }
        return result
    }

    private struct Failure: LocalizedError {
        let method: String
        let status: Int
        var errorDescription: String? {
            if status == 401 { return "Your session has expired. Sign in again to sync notification rules." }
            return "Notification rules could not finish syncing (\(method), HTTP \(status)). Retry the change."
        }
    }

    @discardableResult
    private func request(_ method: String, id: String? = nil, position: GroupMute.Position? = nil,
                         enabled: Bool = false, body: NSDictionary? = nil) async throws -> Data {
        guard let base = URL(string: session.homeserverUrl) else { throw URLError(.badURL) }
        let url = try Self.endpoint(base, id: id, position: position, enabled: enabled)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Failure(method: method, status: status) }
        return data
    }

    func snapshot() async throws -> GroupMute.Snapshot {
        try await GroupMute.Snapshot(data: request("GET"))
    }

    func apply(_ operations: [GroupMute.Operation]) async throws {
        for operation in operations { try await apply(operation) }
    }

    func apply(_ operation: GroupMute.Operation) async throws {
        switch operation {
        case .delete(let id): try await request("DELETE", id: id)
        case .put(let rule, let position): try await request("PUT", id: rule.id, position: position, body: rule.body)
        case .enable(let id, let value): try await request("PUT", id: id, enabled: true, body: ["enabled": value])
        }
    }
}

#if !MATRIX_CORE_PURE_TESTS
extension MatrixAccount {
    func groupMutes(_ rooms: [RoomSummary], settings: ScopeSettings,
                    current: GroupMute.Snapshot) async throws -> GroupMute.Desired {
        let labels = settings.hasMute("label") ? try await self.labels() : []
        var spaces: [String: [String]] = [:]
        if settings.hasMute("space") {
            for space in await communities(among: rooms) {
                for id in space.rooms { spaces[id, default: []].append(space.id) }
            }
        }
        return GroupMute.desired(rooms, settings: settings, labels: labels, spaces: spaces,
                                 user: try client.userId(), current: current)
    }

    public func enableGroupMuteReconciliation() { groupMuteSync.enable() }

    public func retryGroupMutes() {
        if groupMuteSync.retry() { scheduleGroupMutes() }
    }

    // Coalesce bursts and serialize with explicit edits. Read the latest scopes
    // and rooms inside the queue so a delayed pass cannot undo a reset.
    func scheduleGroupMutes() {
        Task { [weak self] in
            while let self {
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard self.groupMuteSync.takeWork() else { return }
                do {
                    try await self.chats.serially {
                        try await self.applyGroupMutes(self.scopeSettings(), allowDeletes: false)
                    }
                } catch {
                    self.groupMuteSync.recordFailure()
                }
            }
        }
    }

    func applyGroupMutes(_ settings: ScopeSettings, allowDeletes: Bool = true,
                         beforeWrites: () async throws -> Void = {}) async throws {
        // Room, space and receiver membership can still be incomplete during sync.
        // Background deletes require an explicit pass that never planned, a reset, or exact rule IDs.
        let canDelete = allowDeletes || groupMuteSync.deletesOwed
        let reset = !settings.hasMutedScopes && (canDelete || groupMuteSync.needsReset)
        let pendingDeleteIDs = groupMuteSync.pendingDeleteIDs
        guard settings.hasMutedScopes || reset || !pendingDeleteIDs.isEmpty else { return }
        try await groupMuteSync.reconcile(reset: reset, allowDeletes: canDelete) {
            let (server, operations) = try await groupMuteSync.plan(allowDeletes: canDelete && !reset) {
                let server = PushRulesServer(session: try savedSession())
                let current = try await server.snapshot()
                if reset { return (server, GroupMute.clearGroupMutes(current.overrides)) }
                let rooms = try await roomsForSearch()
                let desired = try await groupMutes(rooms, settings: settings, current: current)
                return (server, GroupMute.plan(desired, current: current.overrides, allowDeletes: canDelete,
                                               pendingDeleteIDs: pendingDeleteIDs.union(GroupMute.mergedMuteIDs(rooms))))
            }
            try await groupMuteSync.apply(operations, beforeWrites: beforeWrites) { try await server.apply($0) }
        }
    }

    public func refreshGroupMutes(kind: String, deletedLabel: String? = nil) async throws {
        if kind == "label" {
            await groupMuteSync.afterLabelSave {
                try await self.refreshScopes(kind: kind, deletedLabel: deletedLabel)
            }
        } else {
            try await refreshScopes(kind: kind, deletedLabel: deletedLabel)
        }
    }

    private func refreshScopes(kind: String, deletedLabel: String?) async throws {
        try await chats.serially {
            // nothing to save and no mute to update: the space or label change is done without a read.
            if deletedLabel == nil, try await !self.scopeSettings().hasMute(kind) { return }
            var settings = try ScopeSettings(json: try await self.accountDataForChange(ScopeSettings.type))
            self.scopeStates.wrote(settings)
            let needsUpdate = settings.hasMute(kind)
            if let deletedLabel, let json = try settings.deletingLabel(deletedLabel) {
                try await self.client.setAccountData(eventType: ScopeSettings.type, content: json)
                settings = try ScopeSettings(json: json)
                self.scopeStates.wrote(settings)
            }
            if needsUpdate { try await self.applyGroupMutes(settings) }
        }
    }

    public func clearGroupMutes() async throws {
        try await chats.serially {
            var scopes = try ScopeSettings(json: try await self.accountDataForChange(ScopeSettings.type))
            // the background pass reads these: an older copy would bring the mutes back.
            self.scopeStates.wrote(scopes)
            if scopes.hasMutes {
                let json = try scopes.clearingMutes()
                try await self.client.setAccountData(eventType: ScopeSettings.type, content: json)
                scopes = try ScopeSettings(json: json)
                self.scopeStates.wrote(scopes)
            }
            defer { self.notify(.rooms) }
            try await self.applyGroupMutes(scopes)
        }
    }
}
#endif
