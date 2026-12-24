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
    /// WhatsApp push names (`WhoamiNames`), from the same answers.
    var profileNames: [String: String] = [:]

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
    private let lock = NSLock()
    private var issues: [BridgeConnection] = []
    private var networksByBase: [URL: String] = [:]

    func snapshot() -> [BridgeConnection] {
        lock.withLock { issues }
    }

    /// Takes one round's answers. True when the issues changed.
    func apply(_ result: BridgeConnectionPoll, chatNetworks: Set<String>) -> Bool {
        lock.withLock {
            let failed = networksByBase.filter { result.failedBases.contains($0.key) }
            networksByBase = result.networksByBase.merging(failed) { current, _ in current }
            let failedNetworks = Set(failed.values)
            let current = BridgeConnections.issues(result.logins, reachable: result.reachable.subtracting(failedNetworks),
                                                   chatNetworks: chatNetworks)
            let updated = BridgeConnections.mergeIssues(issues, with: current, failedNetworks: failedNetworks)
            // A bridge may list the same logins in a different order on each request.
            guard Set(updated) != Set(issues) else { return false }
            issues = updated
            return true
        }
    }
}

/// The one scheduled reader of the bridges' `whoami`. A round asks each bridge once and updates
/// `health` and `names` from the same answers, so they share one cooldown, retry and stop.
final class WhoamiPoller: @unchecked Sendable {
    /// What asks for a round, which sets how old a complete round may be before the next.
    enum Demand {
        case health, names
        var freshness: TimeInterval { self == .health ? 60 : 600 }
    }
    static let retryDelay: TimeInterval = 30
    let health = BridgeHealth()
    let names: WhoamiNames
    private let lock = NSLock()
    private var last: (at: Date, complete: Bool)?
    private var running: Task<Void, Never>?
    /// The running round is also due for the names, so leaving the foreground keeps it.
    private var namesWaiting = false
    private var stopped = false

    init(names: WhoamiNames) { self.names = names }

    /// Starts a round when `demand` is due, or joins the one running. `done`: something changed.
    @discardableResult
    func refresh(_ demand: Demand, now: Date? = nil, chatNetworks: Set<String>,
                 fetch: @escaping @Sendable () async -> BridgeConnectionPoll?,
                 done: @escaping @Sendable () -> Void = {}) -> Task<Void, Never>? {
        lock.withLock {
            guard !stopped else { return nil }
            let due = last.map {
                (now ?? Date()) >= $0.at.addingTimeInterval($0.complete ? demand.freshness : Self.retryDelay)
            } ?? true
            if let running {
                if demand == .names, due { namesWaiting = true }
                return running
            }
            guard due else { return nil }
            namesWaiting = demand == .names
            running = Task.detached(priority: .utility) { [weak self] in
                let result = Task.isCancelled ? nil : await fetch()
                guard let self else { return }
                let changed = self.lock.withLock {
                    defer { self.running = nil }
                    guard !self.stopped, !Task.isCancelled else { return false }
                    self.last = (now ?? Date(), result?.complete == true)
                    guard let result else { return false }
                    let namesChanged = self.names.apply(result.profileNames, complete: result.complete)
                    let issuesChanged = self.health.apply(result, chatNetworks: chatNetworks)
                    return namesChanged || issuesChanged
                }
                if changed, !Task.isCancelled { done() }
            }
            return running
        }
    }

    /// Leaving the foreground: drops a round that only the connection issues wait for.
    func cancelRefresh() {
        lock.withLock {
            if !namesWaiting { running?.cancel() }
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
