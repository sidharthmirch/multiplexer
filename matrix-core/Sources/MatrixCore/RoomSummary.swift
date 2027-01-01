public struct RoomSummary: Equatable, Sendable {
    public var id: String
    /// The name it shows: the account's own name for it when it has one (`setCustomName`).
    public var name: String
    /// The name everyone in the chat sees.
    public var roomName: String = ""
    // the original display name when the one on screen came from the local address book.
    public var nameBeforeContacts: String?
    var phonesBeforeContacts: [String]?
    var mergeNameSource: String?
    var hasCustomName = false
    public var counterpart: String = ""
    // Verified portal evidence. Neither proves contact identity on its own.
    var verifiedIMessage: IMessageDirect?
    var hasExplicitIMessageRoomName = false
    var bridgedContactKind: BridgedKind?
    var verifiedIMessageHandle: IMessageHandle? { verifiedIMessage?.handle }
    public var phones: [String] = []
    public var isDirect: Bool
    /// The newest message as one line ("" when the room has none): its text, or its kind ("Photo").
    public var lastMessage: String
    // Native only. Channel posts keep their event sender but have no sender byline.
    var channelSenders: Set<String> = []
    public var lastSenderName: String
    public var lastIsOwn: Bool
    /// What the newest message is, for a small icon before its line: `photo`, `video`, `voice`,
    /// `audio`, `file`, `location`, `sticker` or `poll`; "" for text and anything else.
    public var lastKind: String = ""
    /// The newest message sender's picture as a media url (`MatrixAccount.pictureFile`); "" when
    /// unknown. It comes with the latest event: no extra request. Native only.
    public var lastSenderPicture: String = ""
    /// Milliseconds since 1970; 0 when the room has no message.
    public var lastTimestamp: UInt64
    // Native only. The time may be an edit's, until the message behind it is looked up: no mark is dropped on it.
    var isTimeUnresolved = false
    /// An own newest message's receipt: "sent", "delivered" (a bridge's report, known by an open chat),
    /// "seen" (another member's read receipt), or "" (not own, sending, failed or deleted).
    public var lastStatus: String = ""
    /// The file name of the room's picture for `MatrixAccount.avatarFile`; "" when it has none.
    public var avatarName: String = ""
    /// Messages after this account's read receipt.
    public var unreadCount: Int = 0
    /// The chat network a bridge brings the room from: `whatsapp`, `instagram`, `messenger`,
    /// `telegram`, `signal`, `discord`, `linkedin` or `imessage`; `matrix` when no bridge serves it.
    public var network: String = "matrix"
    /// Marked unread by hand (`m.marked_unread`), whatever its count says.
    public var isMarkedUnread: Bool = false
    /// A chat with one other person (`RoomFilter.people`); every other chat is a group.
    public var isOneToOne: Bool = false
    /// False while `isOneToOne` is only the member count's guess: a bridged chat whose bridge is not asked yet.
    public var isKindKnown: Bool = false
    // Native only. The UI gets just the masked or user-provided label.
    var receiver = ""
    public var numberLabel = ""
    public var hasCustomNumberName = false
    /// Pinned (`MatrixAccount.pin`): it shows above the list, not in it.
    public var isPinned: Bool = false
    /// The pin's place among the pinned chats, from 0 to 1; nil when it has none.
    public var pinOrder: Double? = nil
    /// Muted (`MatrixAccount.mute`), or left to mentions only, as a bridge mutes a chat muted on
    /// its network: its messages do not notify.
    public var isMuted: Bool = false
    /// Unread messages that mention this account; a muted chat counts them too.
    public var unreadMentions: Int = 0
    /// In Low Priority (`m.lowpriority`), not in the inbox.
    public var isLowPriority: Bool = false
    /// Archived, and no newer message since (a muted chat stays): in the Archive list, not the inbox.
    public var isArchived: Bool = false
    /// Deleted from this app (`MatrixAccount.hide`), and no newer message since: shown nowhere.
    public var isHidden: Bool = false
    /// A network, number, space or label setting keeps it out of the inbox's unfiltered list.
    public var isInboxHidden: Bool = false
    /// Visibility of the WhatsApp login independent of other inbox scopes.
    public var isNumberHidden: Bool = false
    /// When the account asked to be reminded to answer this chat (`setReminder`), in milliseconds
    /// since 1970; nil for none, or once answered.
    public var reminderAt: UInt64? = nil
    /// A merged chat (Merge Chats) and its folded rooms: the merge's id; nil for any other chat.
    public var mergeId: String? = nil
    /// A merged chat's rooms with their networks, in the merge's order; empty for any other chat.
    public var mergeRooms: [MergedRoom] = []
    public var mergeDefault = ""
    public var mergeDefaultHidden = false
    public var mergeAlways = false
    /// The room a merged chat opens (`MergeStore.fold`); nil for any other chat.
    public var opens: String? = nil
    /// A room shown inside a merged chat (this merge's id): it is in no list of its own.
    public var foldedInto: String? = nil
}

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

    /// A channel post's sender is the bridge's bot: neither its name nor its picture shows.
    mutating func hideChannelSender() {
        lastSenderName = ""
        lastSenderPicture = ""
    }

    /// Shows "Message deleted" as the newest: it has no kind, and no picture of its sender.
    mutating func showDeleted(senderName: String, isOwn: Bool) {
        showLast(message: "Message deleted", kind: "", senderName: senderName, senderPicture: "", isOwn: isOwn)
    }
}
