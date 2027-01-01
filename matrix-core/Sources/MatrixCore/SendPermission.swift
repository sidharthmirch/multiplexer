import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

public enum SendPermission: Equatable, Sendable {
    case unknown, allowed, denied
}

extension MatrixAccount {
    /// Read effective send capability from this account's Matrix room state as it changes.
    public func sendPermissionUpdates(roomId: String) async throws -> AsyncStream<SendPermission> {
        let target = try await room(roomId, timeout: 30)
        try Task.checkCancellation()
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { updates in
            let (changes, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
            let listener = SendPermissionListener(signal)
            let handles = ["m.room.power_levels", "m.room.encryption", "m.room.create"].map {
                target.subscribeToStateEvents(eventType: stateEventTypeFromString(s: $0), listener: listener)
            }
            signal.yield(())
            let refresh = Task {
                for await _ in changes {
                    if Task.isCancelled { break }
                    updates.yield(await Self.sendPermission(in: target))
                }
                updates.finish()
            }
            updates.onTermination = { _ in
                refresh.cancel()
                for handle in handles { handle.cancel() }
                signal.finish()
            }
        }
    }

    static func sendPermission(in room: Room) async -> SendPermission {
        guard room.membership() == .joined, let levels = try? await room.getPowerLevels(),
              room.membership() == .joined else { return .unknown }
        let eventType: String
        switch room.encryptionState() {
        case .notEncrypted: eventType = "m.room.message"
        case .encrypted: eventType = "m.room.encrypted"
        case .unknown: return .unknown
        }
        return levels.canOwnUserSendMessage(message: messageLikeEventTypeFromString(s: eventType)) ? .allowed : .denied
    }
}

private final class SendPermissionListener: RoomStateEventsListener {
    private let signal: AsyncStream<Void>.Continuation

    init(_ signal: AsyncStream<Void>.Continuation) { self.signal = signal }

    func onUpdate(events: [RoomStateEvent]) { signal.yield(()) }
}
