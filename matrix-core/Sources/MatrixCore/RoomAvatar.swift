import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

extension MatrixAccount {
    /// The inbox projects these alongside its room records. Only joined, local
    /// memberships and thumbnails already used by this account can contribute.
    public func cachedGroupAvatarNames(
        for rooms: [RoomSummary], settings: ScopeSettings?, directory: URL
    ) async -> [String: [String]] {
        guard let settings, let me = try? client.userId(), !me.isEmpty else { return [:] }
        var result: [String: [String]] = [:]
        for summary in rooms where settings.allowsGroupAvatar(summary) {
            guard !Task.isCancelled, !loginHasEnded else { return [:] }
            guard let room = try? client.getRoom(roomId: summary.id), room.membership() == .joined,
                  (room.avatarUrl() ?? "").isEmpty, let info = try? await room.roomInfo(),
                  !info.isDirect, info.activeMembersCount > 2,
                  let members = try? await room.membersNoSync() else { continue }
            let service = Set(info.serviceMembers)
            var names = Set<String>()
            while let chunk = members.nextChunk(chunkSize: 32) {
                for member in chunk where member.membership == .join && member.userId != me
                    && !member.isServiceMember && !service.contains(member.userId) {
                    if let url = member.avatarUrl, url.hasPrefix("mxc://") {
                        names.insert(avatarFileName(url))
                    }
                }
            }
            let photos = names.sorted().lazy.filter {
                FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path)
            }
            let kept = Array(photos.prefix(4))
            if kept.count >= 2 { result[summary.id] = kept }
        }
        return result
    }

    /// A picture through the sdk's own connection. A redirect to another origin loses the access token.
    func sdkPicture(url: String, side: UInt64) async throws -> Data {
        let source = try MediaSource.fromUrl(url: url)
        do {
            return try await client.getMediaThumbnail(mediaSource: source, width: side, height: side)
        } catch {
            return try await client.getMediaContent(mediaSource: source)
        }
    }

    // bridges can publish the person's profile picture without publishing m.room.avatar.
    // resolve from the same state in the inbox, chat info and image downloads.
    func roomAvatar(_ room: Room, info supplied: RoomInfo? = nil, oneToOne: Bool? = nil,
                    iMessage suppliedDirect: IMessageDirect? = nil) async -> String? {
        if let url = room.avatarUrl(), !url.isEmpty { return url }
        let resolved: RoomInfo?
        if let supplied { resolved = supplied }
        else { resolved = try? await room.roomInfo() }
        guard let info = resolved else { return nil }
        let me = (try? client.userId()) ?? ""
        var iMessage = suppliedDirect
        let direct: Bool
        if let oneToOne { direct = oneToOne }
        else {
            iMessage = await iMessageDirect(room, info: info, ownUserId: me)
            var summary = RoomSummary(id: room.id(), name: "", isDirect: await room.isDirect(),
                                      lastMessage: "", lastSenderName: "", lastIsOwn: false, lastTimestamp: 0)
            summary.fillKind(info, pins: pins, kinds: roomKinds, iMessage: iMessage)
            direct = summary.isOneToOne
        }
        guard direct else { return nil }
        let heroes = info.heroes.filter {
            if let iMessage { return $0.userId == iMessage.counterpart }
            return $0.userId != me && !info.serviceMembers.contains($0.userId)
        }
        if heroes.count == 1, let url = heroes[0].avatarUrl, !url.isEmpty { return url }
        // named bridge rooms may have no heroes; use their already-synced memberships.
        guard let members = try? await room.membersNoSync() else { return nil }
        var others: [RoomMember] = []
        while let chunk = members.nextChunk(chunkSize: 32) {
            others += chunk.filter {
                guard $0.membership == .join else { return false }
                if let iMessage { return $0.userId == iMessage.counterpart }
                return $0.userId != me && !$0.isServiceMember && !info.serviceMembers.contains($0.userId)
            }
            if others.count > 1 { return nil }
        }
        guard others.count == 1, let url = others[0].avatarUrl, !url.isEmpty else { return nil }
        return url
    }
}
