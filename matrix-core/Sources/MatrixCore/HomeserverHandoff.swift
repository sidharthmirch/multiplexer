import Foundation

/// The app keeps serving the current client during discovery. At publication, finish existing
/// native requests and hold new ones until the client and the Keychain have the same route.
@MainActor final class HomeserverHandoff {
    private var users = 0
    private var switching = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func enter() async {
        while switching { await waitForChange() }
        users += 1
    }

    func waitForClient() async {
        while switching { await waitForChange() }
    }

    func leave() {
        users -= 1
        if users == 0 { wakeWaiters() }
    }

    func whenIdle(_ change: @MainActor () async -> Void) async {
        while users != 0 || switching { await waitForChange() }
        guard !Task.isCancelled else { return }
        switching = true
        defer {
            switching = false
            wakeWaiters()
        }
        await change()
    }

    private func waitForChange() async {
        await withCheckedContinuation { waiters.append($0) }
    }

    private func wakeWaiters() {
        let waiting = waiters
        waiters.removeAll()
        for waiter in waiting { waiter.resume() }
    }
}
