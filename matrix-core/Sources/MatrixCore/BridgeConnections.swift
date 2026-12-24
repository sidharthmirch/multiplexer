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

struct BridgeConnectionPoll: Sendable {
    var logins: [BridgeConnection]
    var networksByBase: [URL: String]
    var failedBases: Set<URL> = []
    var complete = true

    var reachable: Set<String> { Set(networksByBase.values) }
}

enum BridgeConnections {
    static func status(event: String?, timestamp: TimeInterval?, now: Date, grace: TimeInterval = 600) -> BridgeStatus {
        switch event {
        case "TRANSIENT_DISCONNECT", "STOPPED", "UNKNOWN_ERROR":
            guard let timestamp, now.timeIntervalSince1970 - timestamp >= grace else { return .reconnecting }
            return .disconnected
        case "BAD_CREDENTIALS", "LOGGED_OUT": return .disconnected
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

    static func mergeIssues(_ previous: [BridgeConnection], with current: [BridgeConnection],
                            failedNetworks: Set<String>) -> [BridgeConnection] {
        let fresh = Set(current)
        return current + previous.filter { issue in
            // A missing-login issue uses the chat network, which can differ from the bridge ID.
            let networks = issue.login.isEmpty ? ConversationHTTP.networkIDs(for: issue.network) : [issue.network]
            return !networks.isDisjoint(with: failedNetworks) && !fresh.contains(issue)
        }
    }
}

extension ConversationWhoami {
    func connections(now: Date = Date()) -> [BridgeConnection] {
        labeledLogins.map { login, label in
            let status = BridgeConnections.status(event: login.state?.state_event ?? login.state_event,
                                                  timestamp: login.state?.timestamp ?? login.state_ts, now: now)
            return BridgeConnection(network: network.network_id, login: login.id, label: label, status: status)
        }
    }
}

/// Account-local and memory-only. A failed discovery says nothing about login health.
final class BridgeHealth: @unchecked Sendable {
    static let freshness: TimeInterval = 60
    static let retryDelay: TimeInterval = 30
    private let lock = NSLock()
    private var issues: [BridgeConnection] = []
    private var networksByBase: [URL: String] = [:]
    private var retryAfter: Date?
    private var running: Task<Void, Never>?
    private var stopped = false

    func snapshot() -> [BridgeConnection] {
        lock.withLock { issues }
    }

    @discardableResult
    func refresh(now: Date? = nil, chatNetworks: Set<String>, fetch: @escaping @Sendable () async -> BridgeConnectionPoll?,
                 done: @escaping @Sendable () -> Void = {}) -> Task<Void, Never>? {
        lock.withLock {
            guard !stopped else { return nil }
            if let running { return running }
            guard retryAfter.map({ (now ?? Date()) >= $0 }) ?? true else { return nil }
            running = Task.detached(priority: .utility) { [weak self] in
                let result = Task.isCancelled ? nil : await fetch()
                guard let self else { return }
                let changed = self.lock.withLock {
                    defer { self.running = nil }
                    guard !self.stopped, !Task.isCancelled else { return false }
                    self.retryAfter = (now ?? Date()).addingTimeInterval(result?.complete == true ? Self.freshness : Self.retryDelay)
                    guard let result else { return false }
                    let failed = self.networksByBase.filter { result.failedBases.contains($0.key) }
                    self.networksByBase = result.networksByBase.merging(failed) { current, _ in current }
                    let failedNetworks = Set(failed.values)
                    let current = BridgeConnections.issues(result.logins, reachable: result.reachable.subtracting(failedNetworks),
                                                           chatNetworks: chatNetworks)
                    let updated = BridgeConnections.mergeIssues(self.issues, with: current, failedNetworks: failedNetworks)
                    // A bridge may list the same logins in a different order on each request.
                    guard Set(updated) != Set(self.issues) else { return false }
                    self.issues = updated
                    return true
                }
                if changed, !Task.isCancelled { done() }
            }
            return running
        }
    }

    func cancelRefresh() {
        lock.withLock { running?.cancel() }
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
