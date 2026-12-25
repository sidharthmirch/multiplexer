import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

/// Starts the sync again after an error. The sdk's sync service ends at its first one (the network
/// lost, a session the server expired while the app was in the background) and waits to be started;
/// until then rooms and chats answer from the store, so nothing else would show that it ended.
/// Its own offline mode asks again at once while the server refuses the session: this waits longer each time.
final class SyncKeeper: SyncServiceStateObserver, @unchecked Sendable {
    private let firstDelay: TimeInterval, longestDelay: TimeInterval
    private let lock = NSLock()
    // the service holds this as its observer; the account holds the service.
    private weak var service: SyncService?
    private var handle: TaskHandle?
    private var restart: Task<Void, Never>?
    private var delay: TimeInterval
    private var runningSince = Date()

    init(firstDelay: TimeInterval = 1, longestDelay: TimeInterval = 10) {
        (self.firstDelay, self.longestDelay, delay) = (firstDelay, longestDelay, firstDelay)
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
        lock.withLock {
            guard service != nil else { return }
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
            case .idle, .offline: break
            }
        }
    }
}
