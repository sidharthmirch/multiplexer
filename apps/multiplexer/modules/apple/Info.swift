import Foundation

/// A chat's info page (B20): what app.ts's info sources ask, answered with MatrixCore's ChatInfo.swift.
extension Matrix {
    @MainActor func info(_ request: [String: Any]) async throws -> [String: Any] {
        let account = try await signedIn()
        let roomId = request["roomId"] as? String ?? ""
        func int(_ value: Any?) -> Int { (value as? NSNumber)?.intValue ?? 0 }
        switch request["op"] as? String {
        case "portrait":
            // keep the larger image separate from the inbox and profile thumbnails.
            guard let url = request["url"] as? String, url.hasPrefix("mxc://") else { return ["path": ""] }
            let file = try await account.pictureFile(url: url, directory: media, side: 1440,
                                                     name: "\(mediaKey(url))-portrait.jpg")
            downloads.downloaded(file, opened: true)
            return ["path": "app:/cache/matrix-media/\(file.lastPathComponent)"]
        case "chatInfo":
            let info = try await account.chatInfo(roomId: roomId)
            return ["id": info.id, "name": info.name, "roomName": info.roomName, "customName": info.customName,
                    "topic": info.topic, "network": info.network, "isOneToOne": info.isOneToOne,
                    "memberCount": info.memberCount, "canRename": info.canRename,
                    "canChangePicture": info.canChangePicture, "canInvite": info.canInvite,
                    "pictureUrl": info.pictureUrl,
                    "picture": cached(MatrixAccount.largePictureName(info.pictureUrl), topic: "info:\(roomId)/picture") {
                        _ = try await account.chatPicture(roomId: roomId, directory: self.media) }]
        case "chatMembers":
            // the first `limit` by name, each with their picture, and how many there are.
            let all = try await account.chatMembers(roomId: roomId)
            // a profile selects by identity before limiting or downloading pictures.
            let userId = request["userId"] as? String ?? ""
            let selected = userId.isEmpty ? all : all.filter { $0.userId == userId }
            return ["total": all.count, "members": selected.prefix(int(request["limit"])).map { member in
                ["id": member.userId, "name": member.name, "isOwn": member.isOwn,
                 "pictureUrl": userId.isEmpty ? "" : member.pictureUrl,
                 "picture": cached(member.pictureName, topic: "info:\(roomId)/members") {
                     _ = try await account.pictureFile(url: member.pictureUrl, directory: self.media) }]
            }]
        case "memberIdentifiers":
            // what the person's bridge says identifies them on their network, for a link to their
            // profile there (MatrixCore Profile.swift).
            return ["identifiers": try await account.networkIdentifiers(userId: request["userId"] as? String ?? "")]
        case "expiry":
            let expiry = try await account.messageExpiry(roomId: roomId)
            return ["offered": expiry != nil, "timer": expiry?.timer ?? 0, "choices": expiry?.choices ?? []]
        case "setExpiry":
            // the timer is for everyone in the chat: a drive sets one only as a test user.
            guard try sendsReadReceipts(account) else { throw ExactNativeRefusal("a drive sets message expiry only as a test user") }
            try await account.setMessageExpiry(roomId: roomId, timer: int(request["timer"]))
            return ["ok": true]
        case "chatMedia":
            let media = try await account.recentMedia(roomId: roomId, limit: int(request["limit"]))
            return ["media": media.map { item in
                ["id": item.id, "isVideo": item.isVideo, "time": Double(item.timestamp), "senderName": item.senderName,
                 "isOwn": item.isOwn, "caption": item.caption, "width": item.width, "height": item.height,
                 "duration": item.duration,
                 "image": cached(item.thumbnailName, topic: "info:\(roomId)/media", origin: MediaOrigin(room: roomId, own: item.isOwn, kind: .images)) {
                     if item.isVideo {
                         _ = try await account.videoPoster(roomId: roomId, messageId: item.id, directory: self.media)
                     } else {
                         _ = try await account.imageFile(roomId: roomId, messageId: item.id, full: false, directory: self.media)
                     }
                 }]
            }]
        default:
            // the writes: a drive makes them only as a test user, as it reacts. A new name and a
            // new picture reach the chat's network through its bridge; a name only you see does not.
            guard try sendsReadReceipts(account) else { throw ExactNativeRefusal("a drive changes only a test user's chats") }
            switch request["op"] as? String {
            case "rename": try await account.setRoomName(roomId: roomId, name: request["name"] as? String ?? "")
            case "customName": try await account.setCustomName(roomId: roomId, name: request["name"] as? String ?? "")
            case "nameNumber":
                guard request["store"] == nil || currentStore == request["store"] as? String else {
                    throw ExactNativeRefusal("the session changed")
                }
                do { try await account.nameNumber(roomId: roomId, name: request["name"] as? String ?? "", lineId: request["line"] as? String) }
                catch { throw ExactNativeRefusal("Could not save the number name.") }
            case "invite": try await account.invite(roomId: roomId, userId: request["userId"] as? String ?? "")
            case "setPicture":
                guard let file = appFile(request["path"] as? String ?? "") else { throw ExactNativeRefusal("setPicture takes an app:/tmp path") }
                try await account.setRoomPicture(roomId: roomId, file: file, mimetype: request["mimetype"] as? String ?? "image/jpeg",
                                                 width: int(request["width"]), height: int(request["height"]))
            default: throw ExactNativeRefusal("info answers chatInfo, chatMembers, chatMedia, rename, customName, nameNumber, invite and setPicture")
            }
            return ["ok": true]
        }
    }
}
