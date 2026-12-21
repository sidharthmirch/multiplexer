import Foundation

// stand-ins for the few matrix-rust-sdk types the staged sources name, with the shapes the real
// ones have where the sources read them. Nothing else of the sdk is used.
public struct MergedRoom: Equatable, Sendable { public init() {} }
typealias Timestamp = UInt64

enum ProfileDetails: Equatable { case unavailable, pending, ready(String?, Bool, String?, String?, String?), error(String) }

struct AudioStub: Equatable { var voice: Int? }
enum MessageType: Equatable {
    case text(String), notice(String), emote(String), image, gallery, video, audio(AudioStub), file, location
    case other(String, String)
}
struct MessageStub: Equatable { var msgType: MessageType; var body: String }
enum MsgLikeKind: Equatable {
    case message(MessageStub), sticker, poll(String), redacted, unableToDecrypt, liveLocation, other
}
struct MsgLike: Equatable { var kind: MsgLikeKind }
enum TimelineItemContent: Equatable { case msgLike(MsgLike), roomMembership, state }

/// The one-line text `preview(_:)` gives, as far as these tests need it.
func preview(_ content: TimelineItemContent) -> String? {
    guard case .msgLike(let like) = content else { return nil }
    switch like.kind {
    case .message(let message):
        switch message.msgType {
        case .image: return "Photo"
        case .gallery: return "Photos"
        case .video: return "Video"
        case .audio(let audio): return audio.voice == nil ? "Audio" : "Voice message"
        case .file: return "File"
        case .location: return "Location"
        default: return message.body
        }
    case .sticker: return "Sticker"
    case .poll(let question): return question
    case .redacted: return "Message deleted"
    case .unableToDecrypt: return "Encrypted message"
    case .liveLocation: return "Live location"
    case .other: return "Message"
    }
}

/// The parts of `Message` the staged code reads.
struct Message {
    var sender = "", senderName = "", timestamp: UInt64 = 0, isOwn = false, isDeleted = false
}
