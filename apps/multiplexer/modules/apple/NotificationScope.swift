import CryptoKit
import Foundation

// shared by the app and the notification service. the random store uuid changes
// on sign-in. keep the local directory name and account id out of the payload.
enum NotificationScope {
    static func identifier(store: String) -> String {
        let digest = SHA256.hash(data: Data("mux-apns:\(store)".utf8))
        return Data(digest).base64EncodedString()
    }
}
