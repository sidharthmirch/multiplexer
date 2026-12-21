import Foundation

public enum BridgeStatus: String, Sendable {
    case ok, reconnecting, disconnected, signedOut
}

public struct BridgeConnection: Hashable, Sendable {
    public var network: String
    public var login: String
    public var label: String
    public var status: BridgeStatus
}

enum BridgeConnections {
    static func status(event: String?, timestamp: TimeInterval?, now: Date, grace: TimeInterval = 600) -> BridgeStatus {
        switch event {
        case "TRANSIENT_DISCONNECT", "STOPPED":
            guard let timestamp, now.timeIntervalSince1970 - timestamp >= grace else { return .reconnecting }
            return .disconnected
        case "BAD_CREDENTIALS", "LOGGED_OUT", "UNKNOWN_ERROR": return .disconnected
        case "UNCONFIGURED": return .signedOut
        default: return .ok
        }
    }

    static func affectedChatNetworks(_ bridgeNetwork: String) -> [String] {
        bridgeNetwork == "facebook" ? ["instagram", "messenger"] : [bridgeNetwork]
    }

    static func issues(_ logins: [BridgeConnection], reachable: Set<String>, chatNetworks: Set<String>) -> [BridgeConnection] {
        var issues = logins.filter { $0.status == .disconnected || $0.status == .signedOut }
        let empty = reachable.subtracting(logins.map(\.network))
        for network in chatNetworks.sorted() where !ConversationHTTP.networkIDs(for: network).isDisjoint(with: empty) {
            issues.append(BridgeConnection(network: network, login: "", label: "", status: .signedOut))
        }
        return issues
    }
}

/// Account-local and memory-only. A failed discovery says nothing about login health.
final class BridgeHealth: @unchecked Sendable {
    static let freshness: TimeInterval = 60
    static let retryDelay: TimeInterval = 30
    private let lock = NSLock()
    private var issues: [BridgeConnection] = []
    private var retryAfter: Date?
    private var running: Task<Void, Never>?
    private var stopped = false

    func snapshot() -> [BridgeConnection] {
        lock.withLock { issues }
    }

    @discardableResult
    func refresh(now: Date? = nil, fetch: @escaping @Sendable () async -> [BridgeConnection]?,
                 done: @escaping @Sendable () -> Void = {}) -> Task<Void, Never>? {
        lock.withLock {
            guard !stopped, running == nil, retryAfter.map({ (now ?? Date()) >= $0 }) ?? true else { return nil }
            running = Task.detached(priority: .utility) { [weak self] in
                let result = await fetch()
                guard let self else { return }
                let changed = self.lock.withLock {
                    defer { self.running = nil }
                    guard !self.stopped else { return false }
                    self.retryAfter = (now ?? Date()).addingTimeInterval(result == nil ? Self.retryDelay : Self.freshness)
                    guard let result else { return false }
                    // A bridge may list the same logins in a different order on each request.
                    guard Set(result) != Set(self.issues) else { return false }
                    self.issues = result
                    return true
                }
                if changed { done() }
            }
            return running
        }
    }

    func stop() async {
        let task = lock.withLock {
            stopped = true
            return running
        }
        task?.cancel()
        await task?.value
    }
}
