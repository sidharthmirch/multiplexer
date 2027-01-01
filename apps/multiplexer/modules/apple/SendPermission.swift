import Foundation

/// One permission stream for the conversation in front. Replacing it drops any old answer.
@MainActor final class OpenRoomSendPermission {
    let room: String
    let owner: String
    private(set) var permission: SendPermission = .unknown
    private var listener: Task<Void, Never>?

    init(room: String, owner: String, module: Matrix) {
        self.room = room
        self.owner = owner
        listener = Task { [weak self, weak module] in
            guard let account = try? await module?.signedIn(), !Task.isCancelled,
                  (try? account.userId) == owner,
                  let updates = try? await account.sendPermissionUpdates(roomId: room) else { return }
            for await permission in updates {
                guard !Task.isCancelled, let self else { return }
                if self.permission != permission {
                    self.permission = permission
                    module?.context.changed("sendPermission")
                }
            }
        }
    }

    deinit { listener?.cancel() }
}
