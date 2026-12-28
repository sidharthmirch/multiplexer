import Foundation
import UserNotifications

struct ChatNotifications: Equatable {
    let userId: String
    let roomId: String
    let scope: String

    init?(userId: String, roomId: String, store: String) {
        guard !userId.isEmpty, !roomId.isEmpty, !store.isEmpty else { return nil }
        self.userId = userId
        self.roomId = roomId
        scope = NotificationScope.identifier(store: store)
    }

    func matches(_ request: UNNotificationRequest) -> Bool {
        let info = request.content.userInfo
        guard info["room_id"] as? String == roomId, info["navigate"] == nil,
              let eventId = info["event_id"] as? String, !eventId.isEmpty else { return false }
        // a raw push can bypass the extension. only trust it with this sign-in's marker.
        if let marker = info["mux_session"] {
            guard marker as? String == scope else { return false }
            if info["exact"] == nil { return true }
        }
        // older enriched pushes still carry their account in the tap destination.
        let tag = "chat:\(userId):\(roomId)"
        guard let entry = info["exact"] as? [String: Any],
              entry["extension"] as? String == "notifications",
              entry["event"] as? String == "notificationclick",
              let encoded = entry["args"] as? String,
              let args = try? JSONSerialization.jsonObject(with: Data(encoded.utf8)) as? [Any],
              args.count == 2, args[0] as? String == tag,
              let event = args[1] as? [String: Any] else { return false }
        return event["tag"] as? String == tag && event["data"] as? String == roomId
    }

    @MainActor static func clear(userId: String, roomId: String, reading: Bool,
                                 currentStore: () -> String?) async -> Int {
        let center = UNUserNotificationCenter.current()
        guard !userId.isEmpty, !roomId.isEmpty,
              let chat = ChatNotifications(userId: userId, roomId: roomId, store: currentStore() ?? "") else {
            ForegroundChat.show(nil, in: center)
            return 0
        }
        ForegroundChat.show(reading ? chat : nil, in: center)
        let delivered = await center.deliveredNotifications()
        guard let store = currentStore(), NotificationScope.identifier(store: store) == chat.scope else { return 0 }
        let ids = delivered.map(\.request).filter(chat.matches).map(\.identifier)
        if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        return ids.count
    }

    /// at sign-out: what was delivered or waits to be (reminders) names the account's chats, and the
    /// badge counts them.
    @MainActor static func clearAll() {
        let center = UNUserNotificationCenter.current()
        ForegroundChat.show(nil, in: center)
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
        center.setBadgeCount(0)
    }
}

// the host presents even a push that finishes after the chat was cleared.
// interpose only while reading, preserving its click handling and all unrelated alerts.
final class ForegroundChat: NSObject, UNUserNotificationCenterDelegate {
    @MainActor private static var active: ForegroundChat?
    private let chat: ChatNotifications
    private let presenter: UNUserNotificationCenterDelegate

    private init(chat: ChatNotifications, presenter: UNUserNotificationCenterDelegate) {
        self.chat = chat
        self.presenter = presenter
    }

    @MainActor static func show(_ chat: ChatNotifications?, in center: UNUserNotificationCenter) {
        if let active, center.delegate === active {
            if active.chat == chat { return }
            center.delegate = active.presenter
        }
        active = nil
        guard let chat, let presenter = center.delegate else { return }
        active = ForegroundChat(chat: chat, presenter: presenter)
        center.delegate = active
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        if chat.matches(notification.request) {
            completionHandler([])
        } else {
            presenter.userNotificationCenter?(center, willPresent: notification, withCompletionHandler: completionHandler)
                ?? completionHandler([])
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        presenter.userNotificationCenter?(center, didReceive: response, withCompletionHandler: completionHandler)
            ?? completionHandler()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, openSettingsFor notification: UNNotification?) {
        presenter.userNotificationCenter?(center, openSettingsFor: notification)
    }
}
