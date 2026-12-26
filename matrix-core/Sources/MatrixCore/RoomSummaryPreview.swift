import Foundation

extension RoomSummary {
    /// Shows a message as the newest; every field the preview shows is replaced together.
    mutating func showLast(message: String, kind: String, senderName: String, senderPicture: String, isOwn: Bool) {
        lastMessage = message
        lastKind = kind
        lastSenderName = senderName
        lastSenderPicture = senderPicture
        lastIsOwn = isOwn
    }

    mutating func showDeleted(senderName: String, isOwn: Bool) {
        showLast(message: "Message deleted", kind: "", senderName: senderName, senderPicture: "", isOwn: isOwn)
    }
}
