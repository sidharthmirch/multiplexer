import Foundation

extension RoomSummary {
    /// Shows a message as the newest: its line, kind and sender (and the sender's picture, if the
    /// event carried it); every field the preview shows is replaced together.
    mutating func showLast(message: String, kind: String, senderName: String, senderPicture: String, isOwn: Bool) {
        lastMessage = message
        lastKind = kind
        lastSenderName = senderName
        lastSenderPicture = senderPicture
        lastIsOwn = isOwn
    }

    /// Shows "Message deleted" as the newest: it has no kind, and no picture of its sender.
    mutating func showDeleted(senderName: String, isOwn: Bool) {
        showLast(message: "Message deleted", kind: "", senderName: senderName, senderPicture: "", isOwn: isOwn)
    }
}
