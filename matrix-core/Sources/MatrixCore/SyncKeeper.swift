import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

/// Restarts the sync after an error: the sdk's sync service stops at the first one while the store
/// still answers. It backs off, unlike the sdk's offline mode.
final class SyncKeeper: SyncServiceStateObserver, @unchecked Sendable {
    private let firstDelay: TimeInterval, longestDelay: TimeInterval
    private let onFailure: @Sendable (Bool) -> Void
    private let lock = NSLock()
    // the service holds this as its observer; the account holds the service.
    private weak var service: SyncService?
    private var handle: TaskHandle?
    private var restart: Task<Void, Never>?
    private var delay: TimeInterval
    private var runningSince = Date()

    init(firstDelay: TimeInterval = 1, longestDelay: TimeInterval = 10, onFailure: @escaping @Sendable (Bool) -> Void = { _ in }) {
        (self.firstDelay, self.longestDelay, delay) = (firstDelay, longestDelay, firstDelay)
        self.onFailure = onFailure
    }

    /// Call before the service's first start.
    func start(_ service: SyncService) {
        lock.withLock { self.service = service }
        let handle = service.state(listener: self)
        lock.withLock { self.handle = handle }
    }

    /// No start is under way, and none comes, once this returns.
    func stop() async {
        let restart = lock.withLock { () -> Task<Void, Never>? in
            handle?.cancel()
            (service, handle) = (nil, nil)
            return self.restart
        }
        restart?.cancel()
        await restart?.value
    }

    func onUpdate(state: SyncServiceState) {
        let repeatedFailure = lock.withLock { () -> Bool? in
            guard service != nil else { return nil }
            switch state {
            case .running: runningSince = Date()
            case .error, .terminated:
                if Date().timeIntervalSince(runningSince) > longestDelay { delay = firstDelay }
                let wait = delay
                delay = min(delay * 2, longestDelay)
                restart?.cancel()
                restart = Task { [weak service] in
                    try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    if !Task.isCancelled { await service?.start() }
                }
                return wait >= min(firstDelay * 4, longestDelay)
            case .idle, .offline: break
            }
            return nil
        }
        if let repeatedFailure { onFailure(repeatedFailure) }
    }
}
