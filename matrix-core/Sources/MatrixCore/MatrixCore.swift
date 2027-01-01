import Foundation
// a swift package build imports the sdk as a module; the exact app compiles
// these files into the same module as the sdk's bindings, so there is nothing to import.
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

/// The only code that calls matrix-rust-sdk. Its public API uses plain types,
/// so the app (Exact today, Expo as the fallback) never sees an sdk type.
public enum MatrixCore {
    /// The matrix-rust-sdk commit the linked library was built from.
    public static func sdkCommit() -> String {
        sdkGitSha()
    }
}

/// What changed, for `MatrixAccount.onChange`.
public enum MatrixChange: Hashable, Sendable {
    /// A room came or went, or its name, last message or time changed.
    case rooms
    /// The messages of an open chat changed.
    case room(String)
    /// The account's own picture arrived.
    case profile
    /// What a chat's info page shows changed: its photos and videos, or its own name (ChatInfo.swift).
    case info(String)
    /// A kind's page of the search in a chat has a message more or less: its files, links or
    /// audio (Search.swift; its photos and videos are the info page's).
    case search
    /// The messages waiting on the server changed (Send Later, ScheduledMessages.swift).
    case scheduled
    /// The saved messages changed (Bookmarks.swift).
    case bookmarks
}

public struct Message: Equatable, Sendable {
    /// What every action names it by: its event id, or before the server has it, its `presentationId`. Never
    /// the timeline's number for the row, which is another message's after a relaunch.
    public var id: String
    /// the caller's transient identity (else the sdk's transaction), retained from local enqueue through acknowledgement.
    public var presentationId: String = ""
    /// The sdk's transaction of a message this launch has seen unsent, kept once it is sent; "" otherwise.
    /// It also names the message after a relaunch, while it stays unsent.
    public var transactionId: String = ""
    /// Its event id once the server has it ("" before): what a bookmark keeps.
    public var eventId: String = ""
    public var sender: String
    public var senderName: String
    public var body: String
    /// HTML anchor boundaries for the timeline. Other callers use the plain body.
    public var textSpans: [MessageTextSpan]? = nil
    public var isText: Bool = false
    public var articlePreviews: [ArticlePreview] = []
    /// Milliseconds since 1970.
    public var timestamp: UInt64
    public var isOwn: Bool
    public var sendState: SendState
    /// The picture of a photo message; nil for text. `body` is then its caption, or "".
    public var image: MessageImage?
    /// An encrypted message this device has no key for yet (`body` is ""). It turns into
    /// the message when the key comes: from the sender, or from the key backup (`recover`).
    public var waitingForKey: Bool = false
    /// The sender changed the text after sending it.
    public var isEdited: Bool = false
    /// Deleted for everyone (`MatrixAccount.delete`): `body` is "", and it has no picture or file.
    public var isDeleted: Bool = false
    /// Your own text message, which `MatrixAccount.edit` can change.
    public var isEditable: Bool = false
    /// What an edit starts from: `body`, or a formatted message's Markdown, which sends its formatting again.
    public var editText: String = ""
    /// The message has formatting that Markdown cannot say, so an edit starts from its plain words and drops it.
    public var editLosesFormatting: Bool = false
    /// The message this one answers; nil when it answers none.
    public var reply: QuotedMessage?
    /// Each emoji someone reacted with, in the order the first reaction came.
    public var reactions: [MessageReaction] = []
    /// The sender's picture as a media url for `MatrixAccount.pictureFile`; "" when they have none.
    public var senderPicture: String = ""
    /// The file of a file message; nil for others. `body` is then its caption, or "".
    public var file: MessageFile? = nil
    /// How much of a photo or file on its way is uploaded, from 0 to 1; nil when nothing uploads.
    public var uploadProgress: Double? = nil
    /// The video of a video message; nil for others. `body` is then its caption, or "".
    public var video: MessageVideo? = nil
    /// The sound of a voice message or an audio file (Voice.swift); nil for others. `body` is then its caption, or "".
    public var audio: MessageAudio? = nil
    /// A sticker: `image` is its picture, which shows with no bubble; `body` is "".
    public var isSticker: Bool = false
    /// Who has read the chat up to this message, besides its sender and this account
    /// (ChatDetails.swift); the earliest reader first.
    public var readBy: [MessageReader] = []
    /// Your own message reached a recipient's device, as its bridge reported (Deliveries.swift).
    /// False on a network whose bridge reports no delivery: the message is then "sent" until read.
    public var isDelivered: Bool = false
}

/// What a file message shows of its file (`MatrixAccount.fileContent` downloads it).
public struct MessageFile: Equatable, Sendable {
    /// The name the sender gave it ("Notes.pdf").
    public var name: String
    /// In bytes; 0 when the sender did not say.
    public var size: Int
    /// "" when the sender did not say.
    public var mimetype: String
}

/// A photo or a file to send (`MatrixAccount.sendAttachment`): a file on this device, and what
/// other clients show of it.
public struct Attachment: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// A picture, its size in pixels.
        case photo(width: Int, height: Int)
        case file
    }

    /// A smaller copy of a photo, which other clients show until they need the photo itself.
    public struct Thumbnail: Equatable, Sendable {
        public var file: URL
        public var mimetype: String
        public var size: Int
        public var width: Int
        public var height: Int

        public init(file: URL, mimetype: String, size: Int, width: Int, height: Int) {
            self.file = file
            self.mimetype = mimetype
            self.size = size
            self.width = width
            self.height = height
        }
    }

    public var file: URL
    /// The name other clients show ("Trip plan.pdf"); the file's own name unless said.
    public var name: String
    public var mimetype: String
    /// In bytes.
    public var size: Int
    public var kind: Kind
    public var thumbnail: Thumbnail?

    public init(file: URL, name: String? = nil, mimetype: String, size: Int, kind: Kind, thumbnail: Thumbnail? = nil) {
        self.file = file
        self.name = name ?? file.lastPathComponent
        self.mimetype = mimetype
        self.size = size
        self.kind = kind
        self.thumbnail = thumbnail
    }
}

/// What a reply shows of the message it answers.
public struct QuotedMessage: Equatable, Sendable {
    /// "" while the message is not loaded yet.
    public var senderName: String
    /// Its text, or what it is ("Photo") when it has none.
    public var body: String
    public var isOwn: Bool
    /// The quoted message's event id, so a tap on the quote can go to it.
    public var eventId: String
}

/// A chat's unsent text, kept in the account's store (`MatrixAccount.saveDraft`), so it outlives
/// the app. Signing out removes the store, and the drafts with it.
public struct Draft: Equatable, Sendable {
    public var text: String
    /// The message it answers, with what a reply bar shows of it; nil for none.
    public var reply: DraftReply?
}

public struct DraftReply: Equatable, Sendable {
    /// What `send` takes as `replyTo`: the message's id in the open chat, or its event id ("$…")
    /// when the chat has not loaded it.
    public var messageId: String
    public var senderName: String
    /// Its text, or what it is ("Photo") when it has none.
    public var body: String
    public var isOwn: Bool
}

public struct RefusedEdit: Equatable, Sendable {
    public var messageId: String, text: String
}

public struct MessageReaction: Equatable, Sendable {
    public var key: String
    public var count: Int
    /// This account is one of those who reacted with it.
    public var isMine: Bool
}

/// Whether the account keeps its message keys in a backup that a recovery key opens.
public enum RecoveryStatus: String, Sendable {
    /// This device can read the backup.
    case enabled
    /// The account has no recovery set up.
    case disabled
    /// The account has recovery, but this device cannot read it yet: it needs the recovery key.
    case incomplete
    case unknown
}

public struct MessageImage: Equatable, Sendable {
    /// In pixels; 0 when the sender did not say.
    public var width: Int
    public var height: Int
    /// File names for `MatrixAccount.imageFile`: the same for the same picture, so a
    /// downloaded file can be found again.
    public var thumbnailName: String
    public var fullName: String
    /// A sticker's picture: its thumbnail is the picture itself.
    public var isSticker: Bool = false
    /// An animated GIF (or an image its sender says is animated): its thumbnail is the picture
    /// itself too, as a server's thumbnail of it is one still frame.
    public var isAnimated: Bool = false
}

/// Where a message is on its way to the server. Others' messages are `sent`.
public enum SendState: String, Sendable {
    case sending
    /// Still in the SDK's send queue and eligible to go out automatically.
    case waiting
    case sent
    /// The SDK stopped retrying this message. The user can retry or delete it.
    case failed
}

public enum MatrixCoreError: Error, Equatable {
    case noRoom(String)
    case invalidSpaceName
    /// A merge needs two chats or more.
    case mergeNeedsTwo
    case noMerge, notInMerge
    case timedOut(String)
    /// The server no longer knows this login: only a new sign-in syncs again.
    case loginEnded
    case automaticDestinationUnavailable
    case sendFailed(String)
    /// The message is not a photo, or not in the open chat.
    case noImage(String)
    /// The message is not a file message, or not in the open chat.
    case noFile(String)
    /// The message is not your own text message, or not in the open chat.
    case notEditable(String)
    /// The message has no content to send again (a deleted one), or is not in the open chat.
    case notForwardable(String)
    /// The message is not a video message (or its video has no poster), or not in the open chat.
    case noVideo(String)
    /// The message is not a voice message or an audio file, or not in the open chat.
    case noAudio(String)
    /// The message is not in the open chat (a reaction to it, for one).
    case noMessage(String)
    /// A Keychain call failed with this `OSStatus`.
    case keychain(Int32)
    /// Send Later: the chat is end-to-end encrypted, and a message that waits on the server
    /// cannot be (ScheduledMessages.swift).
    case scheduleEncrypted(String)
    /// Send Later: the time is past, or further than the server keeps a message (its
    /// `max_event_delay_duration`).
    case scheduleRefused(String)
    /// Send Later: the scheduled message is no longer waiting: it went, or was cancelled.
    case scheduleGone(String)
    /// A bookmark needs a message the server has, in the open chat.
    case notBookmarkable(String)
}

/// Why `MatrixAccount.signIn` failed.
public enum SignInError: Error, Equatable {
    /// The server refused the user name and password.
    case wrongPassword
    /// No Matrix server answered at that name or address.
    case serverNotFound
    /// The server has no native sliding sync, which the sdk needs.
    case serverNotSupported
    /// Too many tries: the server asks the client to wait.
    case rateLimited
    /// Anything else, in the sdk's words.
    case other(String)
}
