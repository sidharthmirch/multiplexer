import ObjectiveC
import UserNotifications
import XCTest

/// The app's own `ChatNotifications` (linked into this folder), on a stand-in for the notification
/// centre: the real one needs an app bundle.
final class SignOutNotificationsTests: XCTestCase {
    @MainActor func testSignOutClearsScheduledAndDeliveredNotificationsAndTheBadge() throws {
        let method = try XCTUnwrap(class_getClassMethod(UNUserNotificationCenter.self, NSSelectorFromString("currentNotificationCenter")))
        let center = Center()
        let stand: @convention(block) (AnyObject) -> AnyObject = { _ in center }
        let real = method_setImplementation(method, imp_implementationWithBlock(stand))
        defer { method_setImplementation(method, real) }

        ChatNotifications.clearAll()

        XCTAssertEqual(center.pending, [], "a signed-out account's reminder still comes")
        XCTAssertEqual(center.delivered, [])
        XCTAssertEqual(center.badge, 0)
    }
}

private final class Center: NSObject {
    var pending = ["Reply to Maya"], delivered = ["Maya: a private line"], badge = 3
    @objc func removeAllPendingNotificationRequests() { pending = [] }
    @objc func removeAllDeliveredNotifications() { delivered = [] }
    @objc(setBadgeCount:withCompletionHandler:) func setBadgeCount(_ count: Int, completion: ((Error?) -> Void)?) { badge = count }
}
