import Foundation
import CryptoKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The module's log line, on standard error. Exact's mac host answers a drive on standard
/// output, so a `print` there would be read as the drive's reply.
func moduleLog(_ line: String) {
    FileHandle.standardError.write(Data((line + "\n").utf8))
}

/// Answers app.ts's asks with MatrixCore (the core-*.swift files beside this one).
/// the session is in the keychain; its store is in data or the app group's container.
final class Matrix: ExactModule {
    override class var views: [String: ExactNativeFactory] {
        var views = ["accent-picker": ExactNativeFactory { _, props, events in AccentPickerInstance(props, events) }]
        #if os(iOS)
        views["composer-keyboard"] = ExactNativeFactory(firstFrame: true) { _, _, events in
            MainActor.assumeIsolated { ComposerKeyboardInstance(events) }
        }
        views["zoom-photo"] = ExactNativeFactory(for: Matrix.self, firstFrame: true) { module, props, events in
            PhotoViewer(module, props, events)
        }
        // the drifting logo-colored light behind a list pulled past its edges (OverscrollLights.swift)
        views["overscroll-lights"] = ExactNativeFactory(for: Matrix.self, firstFrame: true) { module, props, events in
            OverscrollLightsInstance(module, props, events)
        }
        #endif
        views["media-storage"] = ExactNativeFactory(for: Matrix.self, firstFrame: true) { module, _, events in
            MainActor.assumeIsolated { MediaStorageInstance(module, events) }
        }
        return views
    }

    // the agent's data is a fresh scratch tree, so it keeps its session apart from the app's.
    lazy var keychain = SessionKeychain(service: IOSPushConfiguration.sessionService(agent: context.agent),
                                       sharedContainer: sharedContainer)
    #if os(iOS)
    @MainActor var pendingWebPush: PendingWebPush?
    #endif
    private var signingOutPending = false
    private var sharedContainer: URL? {
        // the mac has no notification extension to share the store with, so no app group.
        #if os(macOS)
        nil
        #else
        context.agent ? nil : FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: IOSPushConfiguration.appGroup)
        #endif
    }
    private var sessionStore: SessionStore {
        SessionStore(dataDirectory: context.data, groupContainer: sharedContainer, agent: context.agent)
    }
    /// The signed-in account, made once and shared by every ask; nil when signed out or not restored yet.
    private var account: Task<MatrixAccount, Error>?
    @MainActor private var indexedSearch: (owner: ObjectIdentifier, visit: Int, query: String, kind: SearchKind?,
                                          task: Task<(messages: [FoundMessage], links: [FoundMessage]), Error>?)?
    /// The newest visit of each search below that is not indexed messages, and what stops it.
    @MainActor private var searches: [String: (visit: Int, cancel: () -> Void)] = [:]
    private var conversationRevision = 0
    @MainActor private var conversationSources: (revision: Int, accounts: [ConversationAccount])?
    /// While Sign Out waits on the server, the account is still here: nothing may warm it.
    private var signingOut = false
    @MainActor private var typing: RoomTyping?
    @MainActor private var sendPermission: OpenRoomSendPermission?
    @MainActor private lazy var phoneContacts = PhoneContacts()
    /// The chat list's receipt watch reads only while the list is on screen and the app in front.
    private var listShown = true, inFront = true
    private var lifecycle: [NSObjectProtocol] = []
    @MainActor private weak var lifecycleAccount: MatrixAccount?
    @MainActor private lazy var homeserverHandoff = HomeserverHandoff()
    @MainActor private var homeserverCheck: Task<Void, Never>?
    @MainActor private var homeserverFailurePending: Bool?
    @MainActor private var lastHomeserverCheck: ContinuousClock.Instant?
    @MainActor private var backgroundSince: ContinuousClock.Instant?
    @MainActor private func applyReceiptWatch() {
        let on = listShown && inFront
        Task { @MainActor in (try? await self.signedIn())?.watchPreviewReceipts(on) }
    }
    @MainActor private func observeLifecycle() {
        guard lifecycle.isEmpty else { return }
        phoneContacts.changed = { [weak self] in
            self?.context.changed("contacts")
            self?.context.changed("rooms")
            self?.context.changed("search")
        }
        #if os(macOS)
        let changed: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            self.inFront = NSApp.occlusionState.contains(.visible)
            self.applyReceiptWatch()
            self.updateAccountForeground(NSApp.isActive)
            self.context.changed("desktop")
        }
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
                     NSApplication.didChangeOcclusionStateNotification, NSWindow.didChangeOcclusionStateNotification] {
            lifecycle.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { changed() }
            })
        }
        let refreshContacts: @MainActor @Sendable () -> Void = { [weak self] in self?.phoneContacts.invalidate() }
        lifecycle.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                                object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { refreshContacts() }
        })
        #else
        // the observer's block is @Sendable and Matrix is not: it holds this main-actor closure instead.
        let activated: @MainActor @Sendable () -> Void = { [weak self] in
            self?.updateAccountForeground(true)
            self?.context.changed("chat-notifications")
        }
        lifecycle.append(NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                                                 object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { activated() }
        })
        let changed: @MainActor @Sendable (Bool) -> Void = { [weak self] front in
            if front { self?.phoneContacts.invalidate() }
            self?.inFront = front
            self?.updateAccountForeground(front)
            self?.applyReceiptWatch()
        }
        for (name, front) in [(UIApplication.didEnterBackgroundNotification, false), (UIApplication.willEnterForegroundNotification, true)] {
            lifecycle.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { changed(front) }
            })
        }
        #endif
    }
    /// Topics that changed and app.ts has not heard of yet: a burst of changes becomes one ask.
    private var changedTopics: Set<String> = []
    // A quiet timeline needs a new read value when a late-echo grace period ends.
    private var expiredSendThrough: Double = 0
    @MainActor lazy var downloads = MediaDownloads(cache: context.cache)
    @MainActor func didClearMedia() {
        shownThumbnails = shownThumbnails.filter { $0.value.hasPrefix("app:/tmp/") }
        failedDownloads.removeAll()
    }
    // downloaded pictures, videos and audio, separate from upload staging.
    var media: URL { context.cache.appendingPathComponent("matrix-media", isDirectory: true) }
    /// Topics waiting for each file. Avatar cooldowns belong to the account.
    private var waiting: [String: Set<String>] = [:]
    private var pictureTasks: [String: Task<Void, Never>] = [:]
    /// When each failed download may be asked for again, so a network blip does not last until relaunch.
    private var failedDownloads: [String: Date] = [:]
    private let clock: () -> Date = { Date() }
    /// Each photo's last thumbnail shown, by room and message: a photo this device sent keeps it
    /// while the server's copy, under a new name, comes from the cache.
    private var shownThumbnails: [String: String] = [:]
    /// Files downloaded to open, as `app:/cache/matrix-files/<folder>/<name>` in the view.
    private var files: URL { context.cache.appendingPathComponent("matrix-files", isDirectory: true) }

    override func call(_ request: [String: Any]) throws -> [String: Any] {
        switch request["op"] as? String {
        case "sendOrigin":
            return MainActor.assumeIsolated { sendOrigin() }
        case "composerSurface":
            #if os(macOS)
            return ["groupedGlass": false, "desktop": true]
            #else
            return ["groupedGlass": true, "desktop": false]
            #endif
        case "dropBatch":
            return ["id": UUID().uuidString]
        case "session":
            defer { signOutPending() }
            // asked before any kept screen, whose pictures would show from the cache.
            removeVectorPictures(in: media)
            let current = try stored()?.session
            return ["userId": current?.session.userId ?? "", "store": current?.store ?? ""]
        case "desktopBegin":
            return desktopNotices.begin(userId: request["userId"] as? String ?? "", enabled: request["enabled"] as? Bool ?? false,
                                        granted: request["granted"] as? Bool ?? false)
        case "desktopTurn":
            return desktopNotices.current
        case "desktopSeen":
            return desktopNotices.see(userId: request["userId"] as? String ?? "", now: (request["now"] as? NSNumber)?.doubleValue ?? 0,
                                      rooms: request["rooms"] as? [[String: Any]] ?? [])
        case "store":
            // asked by every load of a chat or the list, and between its batches of rows.
            return ["store": currentStore]
        case "inboxShow":
            return MainActor.assumeIsolated { ["opening": visits.showInbox()] }
        case "threadShow":
            return MainActor.assumeIsolated {
                let shown = visits.show(request["roomId"] as? String ?? "", on: request["screen"] as? String ?? "")
                return ["visit": shown.visit, "opening": shown.opening]
            }
        case "threadLoad":
            return MainActor.assumeIsolated {
                let began = visits.load(request["roomId"] as? String ?? "", on: request["screen"] as? String ?? "",
                                        visit: request["visit"] as? Int ?? 0)
                return ["load": began.load, "latest": began.latest]
            }
        case "threadTurn":
            return MainActor.assumeIsolated {
                ["shown": visits.isShown(request["visit"] as? Int ?? 0, on: request["screen"] as? String ?? ""),
                 "newest": visits.isNewest(request["load"] as? Int ?? 0, of: request["roomId"] as? String ?? "")]
            }
        case "keptLinkPreviews":
            // a kept copy of a chat shows its links' cards at once: the kept previews, read now.
            return ["items": ((request["known"] as? [String]) ?? []).compactMap { Self.keptLinkPreview(Self.linkPreviewName($0), in: media) }]
        default: throw ExactNativeRefusal("matrix answers composerSurface, session, store, desktopBegin, desktopTurn, desktopSeen, inboxShow, threadShow, threadLoad, threadTurn and keptLinkPreviews")
        }
    }

    private let pushQueue = PushQueue()
    private let desktopNotices = DesktopNotices()
    @MainActor private lazy var warming = ThreadWarming()
    @MainActor private lazy var visits = ScreenVisits()

    override func later(_ request: [String: Any], reply: ExactReply) {
        pushQueue.submit(request["op"] as? String) { [self] in
            await homeserverHandoff.enter()
            defer { homeserverHandoff.leave() }
            do {
                let operation = request["op"] as? String
                for room in [request["roomId"] as? String].compactMap({ $0 }) + (request["to"] as? [String] ?? []) { warming.use(room) }
                if operation == "send" || operation == "sendMedia" || operation == "sendVoice" || operation == "latest" {
                    let roomId = request["roomId"] as? String ?? ""
                    let account = try await signedIn()
                    // a chat's first live load names its visit; every other ask goes to the newest messages.
                    if operation != "latest" || visits.takeLatest(request["visit"] as? Int),
                       account.showLatest(roomId: roomId), operation != "latest" { changed(.room(roomId)) }
                }
                switch operation {
                case "phoneContacts":
                    try await phoneContacts.update(request["enabled"] as? Bool)
                    if let signed = try? await signedIn() { phoneContacts.apply(signed) }
                    if request["enabled"] != nil {
                        context.changed("contacts")
                        context.changed("rooms")
                        context.changed("search")
                    }
                    reply.send(phoneContacts.record)
                case "signIn":
                    conversationRevision += 1
                    typing = nil
                    sendPermission = nil
                    reply.send(await signIn(server: request["server"] as? String ?? "", user: request["user"] as? String ?? "",
                                            password: request["password"] as? String ?? ""))
                case "desktopRooms":
                    let account = try await signedIn()
                    let inbox = try await account.scopedInbox(filter: .all)
                    let rooms = inbox.chats.filter { !$0.isHidden }
                    #if os(macOS)
                    let active = context.agent || NSApp.isActive
                    let visible = context.agent
                        ? NSApp.windows.contains { $0.isVisible && $0.canBecomeMain }
                        : NSApp.occlusionState.contains(.visible)
                    #else
                    let active = true, visible = true
                    #endif
                    reply.send(["rooms": rooms.map { roomRecord($0, listed: inbox.listed.contains($0.id), account, topic: "rooms/pictures") },
                                "unread": inbox.unreadChats, "active": active, "visible": visible,
                                "now": UInt64(Date().timeIntervalSince1970 * 1000)])
                case "rooms":
                    let started = Date(), account = try await signedIn()
                    let visibilityRevision = roomVisibilityRevision
                    if try sendsReadReceipts(account) { account.enableGroupMuteReconciliation() }
                    let filter = RoomFilter(rawValue: request["filter"] as? String ?? "") ?? .all
                    let inbox = try await account.scopedInbox(filter: filter)
                    let rooms = inbox.chats
                    let settings = try? await account.scopeSettings()
                    let pictureDirectory = media
                    async let memberAvatars = account.cachedGroupAvatarNames(for: rooms, settings: settings, directory: pictureDirectory)
                    let communities = await account.communities(among: rooms)
                    // The space graph already includes parent spaces and merged chats.
                    var spaces: [String: [String]] = [:]
                    for space in communities {
                        for id in space.rooms { spaces[id, default: []].append(space.id) }
                    }
                    var connections: [[String: String]] = []
                    for issue in account.connectionIssues() {
                        for network in BridgeConnections.affectedChatNetworks(issue.network) {
                            let entry = ["network": network, "label": issue.label, "status": issue.status.rawValue]
                            if !connections.contains(entry) { connections.append(entry) }
                        }
                    }
                    let order = RoomNetwork.all
                    func rank(_ entry: [String: String]) -> Int {
                        order.firstIndex(of: entry["network"] ?? "") ?? order.count
                    }
                    connections.sort { rank($0) < rank($1) }
                    let bad = Set(connections.compactMap { $0["network"] })
                    let loadedAvatars = await memberAvatars
                    let visibleAvatars = visibilityRevision == roomVisibilityRevision ? loadedAvatars : [:]
                    moduleLog("matrix: rooms answered \(rooms.count) chats in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
                    reply.send(["rooms": rooms.map {
                        roomRecord($0, listed: inbox.listed.contains($0.id), account, topic: "rooms/pictures",
                                   spaces: spaces[$0.id] ?? [], memberAvatars: visibleAvatars[$0.id] ?? [])
                    },
                       "pinned": inbox.pinned.map(\.id), "inboxOverrides": settings?.inboxOverrides(for: rooms) ?? [],
                       "unread": rooms.filter { !$0.isInboxHidden && $0.list == .inbox && $0.isLoudlyUnread }.count,
                       "archiveUnread": inbox.unreadChats(in: .archive), "lowPriorityUnread": inbox.unreadChats(in: .lowPriority),
                       "reminders": rooms.filter { !$0.isHidden && !$0.isNumberHidden && $0.foldedInto == nil && $0.reminderAt != nil }.count,
                       "connections": connections, "loginEnded": account.loginHasEnded, "visibilityRevision": visibilityRevision,
                       "now": UInt64(Date().timeIntervalSince1970 * 1000),
                       "networks": inbox.networks.map { ["network": $0.network, "unread": $0.unread, "disconnected": bad.contains($0.network)] },
                       "communities": inbox.counts(of: communities).map { c in
                           ["id": c.id, "name": c.name, "unread": c.unread, "isMine": c.isMine,
                            "avatar": cached(c.avatarName, topic: "rooms/pictures") { _ = try await account.avatarFile(roomId: c.id, directory: self.media) }] }])
                    changed(topic: "conversationRooms")
                case "communityMembership":
                    let account = try await signedIn()
                    guard try account.userId == request["owner"] as? String else {
                        throw ExactNativeRefusal("the session changed")
                    }
                    let id = request["id"] as? String ?? ""
                    reply.send(["joined": try await account.isJoinedOnServer(id)])
                case "retryGroupMutes":
                    let account = try await signedIn()
                    if try sendsReadReceipts(account) { account.retryGroupMutes() }
                    reply.send(["ok": true])
                case "resetGroupMutes":
                    let account = try await signedIn()
                    guard try sendsReadReceipts(account) else { throw ExactNativeRefusal("a drive changes only a test user's chats") }
                    try await account.clearGroupMutes()
                    reply.send(["ok": true])
                case "scope":
                    let account = try await signedIn()
                    let store = currentStore
                    guard request["store"] == nil || store == request["store"] as? String else {
                        throw ExactNativeRefusal("the session changed")
                    }
                    guard try sendsReadReceipts(account) else { throw ExactNativeRefusal("a drive changes only a test user's chats") }
                    do {
                        try await account.setScope(kind: request["kind"] as? String ?? "", id: request["id"] as? String ?? "",
                                                   field: request["field"] as? String ?? "", value: request["value"] as? String ?? "",
                                                   lineId: request["line"] as? String)
                        if request["kind"] as? String == "number", request["field"] as? String == "inbox" {
                            clearVisibilitySnapshot(store: store)
                        }
                        reply.send(["problem": ""])
                    } catch let limit as GroupMuteBatchLimit {
                        reply.send(["problem": limit.localizedDescription])
                    }
                case "whatsAppLines":
                    let account = try await signedIn()
                    guard currentStore == request["store"] as? String, try account.userId == request["owner"] as? String else {
                        throw ExactNativeRefusal("the session changed")
                    }
                    let result = try await account.whatsAppLines()
                    reply.send(["unresolvedGroups": result.unresolvedGroups, "lines": result.lines.map { line in
                        ["id": line.id, "label": line.label, "hasCustomName": line.hasCustomName, "roomId": line.roomId,
                         "inbox": line.inbox, "mute": line.mute, "includesPinned": line.includesPinned,
                         "chats": line.chats.map { ["id": $0.id, "name": $0.name, "pinned": $0.isPinned, "hidden": $0.isNumberHidden] }]
                    }])
                case "setWhatsAppVisibility":
                    let account = try await signedIn()
                    guard currentStore == request["store"] as? String, try account.userId == request["owner"] as? String,
                          try sendsReadReceipts(account) else { throw ExactNativeRefusal("scope change is unavailable") }
                    try await account.setNumberVisibility(lineIds: request["ids"] as? [String] ?? [],
                                                          hidden: request["hidden"] as? Bool == true,
                                                          includePinned: request["includePinned"] as? Bool == true)
                    clearVisibilitySnapshot(store: request["store"] as? String ?? "")
                    reply.send(["ok": true])
                case "labels", "label":
                    reply.send(try await labelRequest(request))
                case "listShown":
                    // the app: whether the chat list is the screen in front (its receipt watch reads only then).
                    observeLifecycle()
                    listShown = request["shown"] as? Bool ?? true
                    applyReceiptWatch()
                    reply.send(["ok": true])
                case "pin", "unpin":
                    // a merged chat pins or unpins each of its rooms.
                    let chatId = request["roomId"] as? String ?? "", account = try await signedIn()
                    for roomId in try await account.eligibleRoomsOf(chatId) {
                        if request["op"] as? String == "pin" { try await account.pin(roomId: roomId) } else { try await account.unpin(roomId: roomId) }
                    }
                    reply.send(["ok": true])
                case "personLinkReview", "changePersonLink":
                    reply.send(try await personLinkRequest(request))
                case "merge", "unmerge", "editMerge":
                    // Merge Chats (MatrixCore's Merges.swift): kept in the account's data.
                    let account = try await signedIn()
                    guard try sendsReadReceipts(account) else { throw ExactNativeRefusal("a drive changes only a test user's chats") }
                    if request["op"] as? String == "merge" {
                        let id = try await account.merge(rooms: request["rooms"] as? [String] ?? [], name: request["name"] as? String ?? "",
                                                         defaultRoom: request["defaultRoom"] as? String ?? "")
                        reply.send(["ok": true, "id": id])
                    } else if request["op"] as? String == "editMerge" {
                        let id = request["id"] as? String ?? ""
                        try await account.updateMerge(id, defaultRoom: request["defaultRoom"] as? String,
                                                      alwaysReplyOnDefault: request["always"] as? Bool)
                        reply.send(["ok": true, "id": id])
                    } else {
                        guard try account.userId == request["owner"] as? String else { throw CancellationError() }
                        try await account.unmergeKeepingPerson(request["id"] as? String ?? "")
                        reply.send(["ok": true, "id": ""])
                    }
                case "chat", "chats":
                    // a chat's long-press actions, or select chats' on several (matrixcore's chatactions.swift).
                    // a merged chat's action acts on each of its rooms; its reminder is on the room it opens.
                    let account = try await signedIn()
                    guard try sendsReadReceipts(account) else { throw ExactNativeRefusal("a drive changes only a test user's chats") }
                    if let owner = request["owner"] as? String, try account.userId != owner {
                        throw ExactNativeRefusal("the account that asked for this has signed out")
                    }
                    let action = request["action"] as? String ?? "", roomId = request["roomId"] as? String ?? ""
                    switch action {
                    case "clearReminder" where request["op"] as? String == "chat":
                        for id in await account.roomsOf(roomId) { try await account.clearReminder(roomId: id) }
                    case "remind" where request["op"] as? String == "chat":
                        // Remind Me: `when` is "tomorrow", "monday" or a picked time without a zone, as Send Later's.
                        guard let when = ScheduledMessage.date(for: request["when"] as? String ?? ""), when > Date().addingTimeInterval(5) else {
                            reply.send(["ok": false, "at": 0, "problem": "past"])
                            return
                        }
                        let target = try await account.rooms().first { $0.id == roomId }?.opensRoom ?? roomId
                        try await account.setReminder(roomId: target, at: when)
                        reply.send(["ok": true, "at": (when.timeIntervalSince1970 * 1000).rounded(), "problem": ""])
                        return
                    default:
                        guard let change = MatrixAccount.ChatChange(rawValue: action) else {
                            throw ExactNativeRefusal("a chat's actions: \(MatrixAccount.ChatChange.allCases.map(\.rawValue).joined(separator: ", ")), and for one chat remind and clearReminder")
                        }
                        let chosen = request["op"] as? String == "chats" ? request["roomIds"] as? [String] ?? [] : [roomId]
                        try await account.change(chatIds: chosen, change)
                    }
                    reply.send(["ok": true])
                case "spaceChoices":
                    let account = try await signedIn(), roomId = request["roomId"] as? String ?? ""
                    let spaces = try await account.editableCommunities(for: roomId)
                    let children = await account.roomsOf(roomId)
                    reply.send(["spaces": spaces.map { space in
                        ["id": space.id, "name": space.name,
                         "added": !children.isEmpty && children.allSatisfy { space.rooms.contains($0) }]
                    }])
                case "createSpace", "addToSpace", "spaceChats", "removeFromSpace":
                    let account = try await signedIn()
                    guard try sendsReadReceipts(account) else { throw ExactNativeRefusal("a drive changes only a test user's chats") }
                    let spaceId = request["spaceId"] as? String ?? ""
                    switch request["op"] as? String {
                    case "spaceChats":
                        let chats = try await account.spaceChats(spaceId: spaceId)
                        reply.send(["chats": chats.map { ["id": $0.id, "name": $0.name] }])
                    case "removeFromSpace":
                        try await account.removeFromSpace(chatId: request["chatId"] as? String ?? "", spaceId: spaceId)
                        try await account.refreshGroupMutes(kind: "space")
                        reply.send(["ok": true])
                    case "createSpace":
                        let path = request["path"] as? String ?? ""
                        let id = try await account.createSpace(name: request["name"] as? String ?? "",
                            picture: path.isEmpty ? nil : appFile(path), mimetype: request["mimetype"] as? String ?? "image/jpeg")
                        reply.send(["id": id])
                    default:
                        try await account.addToSpace(roomId: request["roomId"] as? String ?? "", spaceId: spaceId)
                        try await account.refreshGroupMutes(kind: "space")
                        reply.send(["ok": true])
                    }
                case "requests":
                    // the chats this account is invited to (MatrixCore's Requests.swift), newest first.
                    let account = try await signedIn()
                    let requests = try await account.requests()
                    reply.send(["requests": requests.map { r in
                        ["id": r.id, "name": r.name, "isDirect": r.isDirect, "inviterId": r.inviterId, "inviterName": r.inviterName,
                         "avatar": cached(r.avatarName, topic: "rooms/pictures") { _ = try await account.avatarFile(roomId: r.id, directory: self.media) }] }])
                case "answerRequest":
                    // Accept joins the chat; Decline refuses the invite. A drive answers only a test user's.
                    let roomId = request["roomId"] as? String ?? "", account = try await signedIn()
                    guard try sendsReadReceipts(account) else { throw ExactNativeRefusal("a drive changes only a test user's chats") }
                    if request["accept"] as? Bool == true { try await account.accept(request: roomId) } else { try await account.decline(request: roomId) }
                    reply.send(["ok": true])
                case "canSendLater", "sendLater", "scheduled", "scheduledAction", "reschedule":
                    // Send Later (MatrixCore's ScheduledMessages.swift): messages that wait on the server.
                    reply.send(try await sendLater(request["op"] as? String ?? "", request))
                case "conversationAccounts", "localConversationContacts", "conversationContacts", "startConversation":
                    reply.send(await conversation(request))
                case "search":
                    // what the search screen shows (MatrixCore's Search.swift): a kind's messages, the
                    // recent chats before any word, or chats by name, messages and links.
                    reply.send(try await search(request))
                case "editTarget":
                    let account = try await signedIn()
                    let room = request["roomId"] as? String ?? ""
                    let target = try await account.editTarget(roomId: room, eventId: request["eventId"] as? String ?? "",
                                                              transaction: request["transaction"] as? String ?? "")
                    reply.send(threadRecord(account, roomId: room, target))
                case "showMessage":
                    // a found message's chat pages back to it; its id there, or "" when it is further back.
                    let id = try await signedIn().showMessage(roomId: request["roomId"] as? String ?? "", eventId: request["eventId"] as? String ?? "")
                    reply.send(["id": id ?? ""])
                case "typing":
                    let room = request["roomId"] as? String ?? ""
                    if typing?.room != room {
                        typing = room.isEmpty ? nil : RoomTyping(room: room, module: self)
                    }
                    reply.send(["room": room, "active": typing?.active ?? false])
                case "sendPermission":
                    let room = request["roomId"] as? String ?? ""
                    let owner = request["owner"] as? String ?? ""
                    if sendPermission?.room != room || sendPermission?.owner != owner {
                        sendPermission = room.isEmpty || owner.isEmpty ? nil : OpenRoomSendPermission(room: room, owner: owner, module: self)
                    }
                    reply.send(["room": room, "owner": owner, "denied": sendPermission?.permission == .denied])
                case "messages":
                    let roomId = request["roomId"] as? String ?? ""
                    warming.asked(roomId)
                    defer { warming.answered(roomId) }
                    let account = try await signedIn()
                    // the chat's messages at once, with its "New" line (the first message after this
                    // account's read receipt) when known; settling: more comes, and the chat hears of it.
                    // early: the app has a kept copy to show in front; else it waits for the full first screen.
                    let opening = try await account.opening(roomId: roomId, limit: request["limit"] as? Int ?? 20,
                                                            early: request["early"] as? Bool ?? true)
                    downloads.observe(opening.messages, room: roomId, account: account, directory: media)
                    var record = threadRecord(account, roomId: roomId, opening)
                    record["expiredSendThrough"] = expiredSendThrough
                    reply.send(record)
                case "warmThreads":
                    try await warmThreads(request)
                    reply.send(["ok": true])
                case "clearChatNotifications":
                    #if os(iOS)
                    let owner = request["owner"] as? String ?? ""
                    let count = await ChatNotifications.clear(userId: owner, roomId: request["roomId"] as? String ?? "",
                                                              reading: request["reading"] as? Bool ?? false) {
                        guard let stored = try? self.keychain.read(), stored.session.userId == owner else { return nil }
                        return stored.store
                    }
                    reply.send(["count": count])
                    #else
                    reply.send(["count": 0])
                    #endif
                case "markRead":
                    // the screen asks once the reader has seen the chat's newest message; a load does not.
                    let account = try await signedIn()
                    if try sendsReadReceipts(account) {
                        try await account.markRead(roomId: request["roomId"] as? String ?? "", mergeId: request["merge"] as? String ?? "")
                    }
                    reply.send(["ok": true])
                case "draft":
                    // the chat's kept draft, as the view's composer holds one; "" for none.
                    let roomId = request["roomId"] as? String ?? ""
                    let draft = try await signedIn().draft(roomId: roomId)
                    reply.send(["room": roomId, "text": draft?.text ?? "", "replyTo": draft?.reply?.messageId ?? "",
                                "replyName": draft?.reply.map { $0.isOwn ? "You" : $0.senderName } ?? "",
                                "replyBody": draft?.reply?.body ?? ""])
                case "saveDraft":
                    let replyTo = request["replyTo"] as? String ?? ""
                    try await signedIn().saveDraft(roomId: request["roomId"] as? String ?? "", text: request["text"] as? String ?? "",
                                                   replyTo: replyTo.isEmpty ? nil : replyTo)
                    reply.send(["ok": true])
                case "latest":
                    reply.send(["ok": true])
                case "older":
                    let roomId = request["roomId"] as? String ?? ""
                    try await signedIn().loadOlder(roomId: roomId)
                    reply.send(["ok": true])
                case "newer":
                    let roomId = request["roomId"] as? String ?? ""
                    try await signedIn().loadNewer(roomId: roomId)
                    reply.send(["ok": true])
                case "photo":
                    let file = try await signedIn().imageFile(roomId: request["roomId"] as? String ?? "",
                                                              messageId: request["messageId"] as? String ?? "", full: true, directory: media)
                    downloads.opened(file, request: request, kind: .images)
                    reply.send(["path": "app:/cache/matrix-media/\(file.lastPathComponent)"])
                case "video":
                    // a video message's video, downloaded once to play.
                    let file = try await signedIn().videoFile(roomId: request["roomId"] as? String ?? "",
                                                              messageId: request["messageId"] as? String ?? "", directory: media)
                    downloads.opened(file, request: request, kind: .videos)
                    reply.send(["path": "app:/cache/matrix-media/\(file.lastPathComponent)"])
                case "audio":
                    // a voice message's sound, downloaded once to play.
                    let file = try await signedIn().audioFile(roomId: request["roomId"] as? String ?? "",
                                                              messageId: request["messageId"] as? String ?? "", directory: media)
                    downloads.opened(file, request: request, kind: .audio)
                    reply.send(["path": "app:/cache/matrix-media/\(file.lastPathComponent)"])
                case "prepareVoice", "sendVoice":
                    // a recording made ready (Ogg Opus, its length and waveform), then sent as a voice message.
                    reply.send(try await voice(request))
                case "send":
                    // the message shows in the chat at once; its state says how the sending goes.
                    let roomId = request["roomId"] as? String ?? ""
                    let replyTo = request["replyTo"] as? String ?? ""
                    let presentationId = request["presentationId"] as? String ?? ""
                    let signed = try await signedIn()
                    let id = try await signed.send(roomId: roomId, text: request["text"] as? String ?? "",
                                                   replyTo: replyTo.isEmpty ? nil : replyTo, presentationId: presentationId,
                                                   keepDraft: request["keepDraft"] as? Bool == true,
                                                   beforeDispatch: destinationCheck(request, roomId: roomId, account: signed))
                    var echoUntil: Double = 0
                    if id == nil, !presentationId.isEmpty {
                        // The send was queued. Give the timeline time to deliver its local row,
                        // and reread once when that grace period ends even if the chat is quiet.
                        let grace: TimeInterval = 12
                        let deadline = clock().addingTimeInterval(grace).timeIntervalSince1970 * 1000
                        echoUntil = deadline
                        DispatchQueue.main.asyncAfter(deadline: .now() + grace) { [weak self, weak signed] in
                            guard let self, let signed, lifecycleAccount === signed else { return }
                            expiredSendThrough = max(expiredSendThrough, deadline)
                            changed(.room(roomId))
                        }
                    }
                    reply.send(["ok": true, "id": id ?? "", "echoUntil": echoUntil])
                case "sendMedia":
                    // the photo or file shows in the chat at once; its state and progress say how the upload goes.
                    reply.send(["ok": try await sendMedia(request)])
                case "file":
                    let file = try await signedIn().fileContent(roomId: request["roomId"] as? String ?? "",
                                                                 messageId: request["messageId"] as? String ?? "", directory: files)
                    downloads.opened(file, request: request)
                    let folder = file.deletingLastPathComponent().lastPathComponent
                    reply.send(["path": "app:/cache/matrix-files/\(folder)/\(file.lastPathComponent)", "name": file.lastPathComponent])
                case "recovery":
                    // Settings: on, off, or key (this device needs the account's recovery key).
                    let account = try await signedIn()
                    let status = await account.recoveryStatus()
                    reply.send(["status": status == .enabled ? "on" : status == .disabled ? "off" : status == .incomplete ? "key" : ""])
                case "recover":
                    // the recovery key opens the account's backup; a drive does it only as a test user.
                    let account = try await signedIn()
                    guard try sendsReadReceipts(account) else { throw ExactNativeRefusal("a drive unlocks recovery only as a test user") }
                    do {
                        try await account.recover(recoveryKey: request["key"] as? String ?? "")
                        reply.send(["ok": true, "problem": ""])
                    } catch RecoveryKeyError.wrongKey {
                        reply.send(["ok": false, "problem": "wrongKey"])
                    } catch {
                        moduleLog("matrix: recovery failed: \(error)")
                        reply.send(["ok": false, "problem": "failed"])
                    }
                case "maxUploadSize":
                    reply.send(["bytes": try await signedIn().maxUploadSize()])
                case "react":
                    let account = try await signedIn()
                    guard try sendsReadReceipts(account) else { throw ExactNativeRefusal("a drive changes only a test user's messages") }
                    try await account.toggleReaction(roomId: request["roomId"] as? String ?? "",
                                                     messageId: request["messageId"] as? String ?? "", key: request["key"] as? String ?? "")
                    reply.send(["ok": true])
                case "forward":
                    let account = try await signedIn()
                    guard try sendsReadReceipts(account) else { throw ExactNativeRefusal("a drive forwards only as a test user") }
                    let to = request["to"] as? [String] ?? []
                    let routes = request["routes"] as? [String] ?? []
                    let checked = request["routes"] != nil
                    var failed: [String] = []
                    for (i, target) in to.enumerated() {
                        do {
                            let check: (@Sendable () async throws -> Void)?
                            if checked, i < routes.count {
                                let merge = routes[i]
                                check = {
                                    guard try await account.permitsAutomaticDestination(target, mergeId: merge, useDefault: true) else {
                                        throw MatrixCoreError.automaticDestinationUnavailable
                                    }
                                }
                            } else if checked {
                                throw MatrixCoreError.automaticDestinationUnavailable
                            } else { check = nil }
                            try await account.forward(roomId: request["roomId"] as? String ?? "",
                                                      messageId: request["messageId"] as? String ?? "", to: target, beforeDispatch: check)
                        } catch { failed.append(target) }
                    }
                    reply.send(["ok": failed.isEmpty, "failed": failed])
                case "edit", "withdrawEdit", "deleteMessage", "resetEmojis":
                    // a held message's actions (MatrixCore's MessageActions.swift); a drive makes them
                    // only as a test user, as it reacts.
                    try await messageAction(request)
                    reply.send(["ok": true])
                case "media":
                    // a photo's or file's original, under its sender's name, for the share sheet.
                    let file = try await signedIn().mediaFile(roomId: request["roomId"] as? String ?? "",
                                                              messageId: request["messageId"] as? String ?? "", directory: files)
                    downloads.opened(file, request: request)
                    let folder = file.deletingLastPathComponent().lastPathComponent
                    reply.send(["path": "app:/cache/matrix-files/\(folder)/\(file.lastPathComponent)", "name": file.lastPathComponent])
                case "emojis":
                    reply.send(["emojis": try await signedIn().frequentEmojis()])
                case "discard":
                    try await signedIn().discard(roomId: request["roomId"] as? String ?? "", messageId: request["messageId"] as? String ?? "")
                    reply.send(["ok": true])
                case "retry":
                    try await signedIn().retry(roomId: request["roomId"] as? String ?? "", messageId: request["messageId"] as? String ?? "")
                    reply.send(["ok": true])
                case "profile":
                    // the account's name and picture for Settings, and the app's version.
                    let account = try await signedIn(), profile = try await account.ownProfile()
                    reply.send(["userId": profile.userId, "name": profile.displayName,
                                "avatar": cached(profile.avatarName, then: .profile) {
                                    _ = try await account.pictureFile(url: profile.avatarUrl, directory: self.media)
                                },
                                "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""])
                case "bookmarks", "bookmark", "removeBookmark":
                    // saved messages (Bookmarks.swift).
                    reply.send(try await bookmarks(request))
                case "openInApp":
                    // a link an installed app claims opens there (AppLinks.swift).
                    reply.send(await openInApp(request))
                case "linkPreviews":
                    // previews of the open chat's links, fetched on the phone (LinkPreviews.swift).
                    reply.send(linkPreviews(request))
                case "articleImages":
                    reply.send(articleImages(request, account: try await signedIn()))
                case "chatInfo", "chatMembers", "portrait", "memberIdentifiers", "chatMedia", "rename", "customName", "nameNumber", "invite", "setPicture", "expiry", "setExpiry":
                    // a chat's info page (Info.swift).
                    reply.send(try await info(request))
                case "registerPush":
                    // with the notification permission: the push token to the server (PushRegistration.swift).
                    reply.send(["registered": try await registerPush()])
                case "unregisterPush":
                    // permission no longer granted: stop the server pushing to this device.
                    try await unregisterPush()
                    reply.send(["ok": true])
                #if os(iOS)
                case "webPushStatus", "prepareWebPush", "changeWebPush":
                    do {
                        let userID = request["userID"] as? String ?? ""
                        switch request["op"] as? String {
                        case "webPushStatus":
                            reply.send(try webPushStatus(userID: userID))
                        case "prepareWebPush":
                            reply.send(try await prepareWebPush(userID: userID))
                        default:
                            try await changeWebPush(userID: userID, action: request["action"] as? String ?? "",
                                                    ticket: request["ticket"] as? String ?? "")
                            reply.send(["ok": true])
                        }
                    } catch {
                        // A server error can include request data. Keep failures generic.
                        reply.fail("Web notifications couldn’t be updated.")
                    }
                #endif
                case "readSnapshot", "saveSnapshot":
                    guard let current = try stored(), current.session.store == request["store"] as? String else {
                        throw ExactNativeRefusal("the session changed")
                    }
                    let directory = current.directory
                    let room = request["roomId"] as? String ?? ""
                    let text = request["text"] as? String
                    if room.isEmpty, text != nil,
                       (request["visibilityRevision"] as? NSNumber)?.intValue != roomVisibilityRevision {
                        reply.send(["text": ""])
                        return
                    }
                    snapshots.async {
                        do {
                            let result = try Self.snapshot(in: directory, room: room, saving: text)
                            reply.send(["text": result])
                        } catch {
                            reply.fail("snapshot unavailable")
                        }
                    }
                case "signOut":
                    let webPushCleanupPending = try await signOut()
                    reply.send(["ok": true, "webPushCleanupPending": webPushCleanupPending])
                default:
                    reply.fail("matrix answers registerPush, unregisterPush, signIn, rooms, search, showMessage, editTarget, pin, unpin, chat, messages, warmThreads, markRead, draft, saveDraft, older, newer, latest, photo, recovery, recover, video, audio, prepareVoice, sendVoice, send, sendMedia, file, maxUploadSize, react, edit, deleteMessage, forward, media, emojis, resetEmojis, retry, discard, profile, openInApp, linkPreviews, bookmarks, bookmark, removeBookmark, chatInfo, chatMembers, memberIdentifiers, chatMedia, rename, customName, nameNumber, invite, setPicture and signOut")
                }
            } catch {
                reply.fail(String(describing: error))
            }
        }
    }

    // bind every reply to its signed-in owner and request; a session change invalidates it.
    @MainActor private func conversation(_ request: [String: Any]) async -> [String: Any] {
        let op = request["op"] as? String ?? ""
        let owner = request["owner"] as? String ?? ""
        let source = request["account"] as? String ?? ""
        let query = request["query"] as? String ?? ""
        let lookup = request["lookup"] as? Int ?? 0
        let revision = conversationRevision
        var result: [String: Any] = ["owner": owner, "problem": ""]
        if op == "conversationAccounts" {
            result["accounts"] = [[String: String]]()
        } else if op == "conversationContacts" || op == "localConversationContacts" {
            result["account"] = source
            result["query"] = query
            result["lookup"] = lookup
            result["contacts"] = [[String: String]]()
            if op == "localConversationContacts" {
                result["rooms"] = [String]()
                result["endpoints"] = [String]()
                result["access"] = ""
            }
        } else {
            result["visit"] = request["visit"] as? String ?? ""
            result["account"] = source
            result["identifier"] = request["identifier"] as? String ?? ""
            result["room"] = ""
        }
        do {
            let account = try await signedIn()
            guard !signingOut, revision == conversationRevision, !owner.isEmpty, try account.userId == owner else {
                throw ExactNativeRefusal("the signed-in account changed; reopen new conversation")
            }
            switch op {
            case "conversationAccounts":
                let listing = try await account.conversationAccounts()
                if revision == conversationRevision,
                   conversationSources?.revision != revision || conversationSources?.accounts != listing.items {
                    conversationSources = (revision, listing.items)
                    changed(topic: "conversationRooms")
                }
                result["problem"] = listing.problem
                result["accounts"] = listing.items.map {
                    ["id": $0.id, "name": $0.name, "network": $0.network]
                }
            case "localConversationContacts":
                let rooms = try await account.roomsForSearch(localOnly: true)
                guard revision == conversationRevision else { throw CancellationError() }
                // Recheck after obtaining the room snapshot, before reading the in-memory book.
                phoneContacts.apply(account)
                let generation = phoneContacts.searchGeneration
                let sources = conversationSources.flatMap { $0.revision == revision ? $0.accounts : nil } ?? []
                let phoneTarget = request["phoneTarget"] as? Bool == true
                let found = try await newestSearch("conversationLocal", visit: lookup) {
                    let matches = account.localConversationContacts(query, in: rooms, accountId: source, accounts: sources,
                                                                   exactPhone: phoneTarget)
                    try Task.checkCancellation()
                    return matches
                }
                guard revision == conversationRevision else { throw CancellationError() }
                phoneContacts.apply(account)
                guard generation == phoneContacts.searchGeneration else {
                    result["owner"] = ""
                    return result
                }
                let chats = found.chats.map { chat in
                    let room = chat.opensRoom
                    let picture = cached(chat.avatarName, topic: "conversationRooms") {
                        _ = try await account.avatarFile(roomId: room, directory: self.media)
                    }
                    return ["id": chat.id, "accountId": "", "name": chat.name, "identifier": "",
                            "network": chat.network, "avatar": picture, "directRoom": room, "phone": "",
                            "detail": chat.numberLabel, "endpoint": ""]
                }
                let people = found.people.map { person in
                    ["id": person.id, "accountId": person.accountId, "name": person.name, "identifier": person.identifier,
                     "network": person.network, "avatar": "", "directRoom": "",
                     "phone": person.accountId.isEmpty ? person.dialablePhone : "",
                     "detail": person.detail, "endpoint": ConversationContact.endpointKey(person.accountId, person.identifier)]
                }
                result["contacts"] = chats + people
                result["rooms"] = found.rooms
                result["endpoints"] = found.endpoints
                let access = phoneContacts.record
                result["access"] = access["denied"] as? Bool == true ? "denied"
                    : access["on"] as? Bool == true ? (access["limited"] as? Bool == true ? "limited" : "on") : "off"
            case "conversationContacts":
                // A typed email is resolved only against authorized local cards with an existing chat.
                guard !MatrixAccount.isContactEmail(query) else { break }
                let listing = try await newestSearch("conversationDirectory", visit: lookup) {
                    let matches = try await account.conversationContacts(accountId: source, query: query)
                    try Task.checkCancellation()
                    return matches
                }
                guard revision == conversationRevision else { throw CancellationError() }
                result["problem"] = listing.problem
                var seenRooms = Set<String>()
                result["contacts"] = listing.items.filter { $0.directRoom.isEmpty || seenRooms.insert($0.directRoom).inserted }.map { contact in
                    let picture = contact.avatar.isEmpty ? "" : cached(avatarFileName(contact.avatar), topic: "conversationContacts") {
                        _ = try await account.pictureFile(url: contact.avatar, directory: self.media)
                    }
                    return ["id": contact.id, "accountId": contact.accountId, "name": contact.name,
                            "identifier": contact.identifier, "network": contact.network, "avatar": picture,
                            "directRoom": contact.directRoom, "phone": "", "detail": contact.identifier,
                            "endpoint": ConversationContact.endpointKey(contact.accountId, contact.identifier)]
                }
            default:
                let identifier = request["identifier"] as? String ?? ""
                if source == "person" {
                    // a member's page: their direct chat on their own network. A drive as anyone
                    // but a test user only opens one that exists, and makes none.
                    result["room"] = try await account.directChat(with: identifier, create: try sendsReadReceipts(account))
                } else {
                    guard try sendsReadReceipts(account) else { throw ExactNativeRefusal("a drive starts conversations only as a test user") }
                    result["room"] = try await account.startConversation(accountId: source, identifier: identifier)
                }
                context.changed("rooms")
            }
        } catch is CancellationError {
            result["owner"] = ""
        } catch {
            result["problem"] = (error as? ExactNativeRefusal)?.description
                ?? (error as? LocalizedError)?.errorDescription
                ?? (op == "startConversation" ? "Could not open this conversation. Check the address and try again." : "Could not load contacts. Choose another account or try again.")
        }
        if revision != conversationRevision {
            result["owner"] = ""
            if op == "startConversation" { result["room"] = "" }
        }
        return result
    }

    @MainActor private func personLinkRequest(_ request: [String: Any]) async throws -> [String: Any] {
        let owner = request["owner"] as? String ?? ""
        let store = request["store"] as? String ?? ""
        let revision = conversationRevision
        let signed = try await signedIn()
        guard !signingOut, revision == conversationRevision, !owner.isEmpty, !store.isEmpty,
              currentStore == store, try signed.userId == owner else {
            throw CancellationError()
        }
        phoneContacts.apply(signed)
        let result: [String: Any]
        if request["op"] as? String == "personLinkReview" {
            let contactRevision = phoneContacts.searchGeneration
            let review = try await signed.personLinkReview(anchor: request["anchor"] as? String ?? "",
                                                           query: request["query"] as? String ?? "")
            guard !signingOut, revision == conversationRevision else { throw CancellationError() }
            phoneContacts.apply(signed)
            guard contactRevision == phoneContacts.searchGeneration else { throw CancellationError() }
            func record(_ entry: MergeSuggestion) -> [String: Any] {
                ["name": entry.name, "defaultRoom": entry.defaultRoom, "rooms": entry.rooms]
            }
            result = ["suggestions": review.suggestions.map(record), "dismissed": review.dismissed.map(record),
                      "eligible": review.eligible, "emailRooms": review.emailRooms, "linked": review.linked.map {
                ["id": $0.id, "name": $0.name, "rooms": $0.rooms, "merge": $0.merge] as [String: Any]
            }]
        } else {
            guard try sendsReadReceipts(signed) else { throw ExactNativeRefusal("a drive changes only a test user's chats") }
            do {
                let change = try await signed.changePersonLink(request["action"] as? String ?? "",
                    rooms: request["rooms"] as? [String] ?? [], defaultRoom: request["defaultRoom"] as? String ?? "",
                    linkId: request["linkId"] as? String ?? "", suggested: request["suggested"] as? Bool ?? false)
                result = ["id": change.id, "problem": change.problem]
            } catch let error as PersonLinkError {
                result = ["id": "", "problem": error.errorDescription ?? ""]
            }
        }
        guard !signingOut, revision == conversationRevision, currentStore == store else { throw CancellationError() }
        return result
    }

    /// A chat's screen as app.ts reads it, live or from its kept copy.
    @MainActor private func threadRecord(_ account: MatrixAccount, roomId: String, _ opening: ChatOpening) -> [String: Any] {
        var record: [String: Any] = ["atStart": opening.atStart, "atEnd": opening.atEnd, "firstUnread": opening.firstUnread ?? "", "settling": opening.settling,
                    "messages": opening.messages.map { m -> [String: Any] in
            var row: [String: Any] = ["id": m.id, "presentationId": m.presentationId, "event": m.eventId, "sender": m.sender, "senderName": m.senderName, "body": m.body,
             "time": Double(m.timestamp), "isOwn": m.isOwn, "state": m.sendState.rawValue,
             "waitingForKey": m.waitingForKey, "isEdited": m.isEdited,
             "isText": m.isText,
             "isDeleted": m.isDeleted, "isEditable": m.isEditable, "transaction": m.transactionId, "editText": m.editText, "editLosesFormatting": m.editLosesFormatting, "isDelivered": m.isDelivered,
             "isImage": m.image != nil, "image": thumbnail(account, roomId: roomId, message: m),
             "imageWidth": m.image?.width ?? 0, "imageHeight": m.image?.height ?? 0,
             "senderPicture": senderPicture(account, roomId: roomId, message: m),
             "reply": m.reply.map { ["senderName": $0.senderName, "body": $0.body, "isOwn": $0.isOwn, "event": $0.eventId] } ?? [:],
             "reactions": m.reactions.map { ["key": $0.key, "count": $0.count, "isMine": $0.isMine] },
             "file": m.file.map { ["name": $0.name, "size": $0.size, "mimetype": $0.mimetype] } ?? [:],
             "progress": m.uploadProgress ?? -1, "isSticker": m.isSticker,
             "video": m.video.map { ["width": $0.width, "height": $0.height, "duration": $0.duration] } ?? [:],
             "poster": poster(account, roomId: roomId, message: m),
             "audio": m.audio.map { ["isVoice": $0.isVoice, "duration": $0.duration, "waveform": $0.waveform, "key": $0.fileName] } ?? [:],
             "readers": m.readBy.map { ["name": $0.name, "time": Double($0.timestamp ?? 0)] }]
            if let spans = m.textSpans {
                row["textSpans"] = spans.map { ["kind": $0.kind.rawValue, "text": $0.text, "href": $0.href] }
            }
            if !m.articlePreviews.isEmpty {
                row["articlePreviews"] = m.articlePreviews.map {
                    ["url": $0.matchedURL, "title": $0.title, "summary": $0.summary, "imageKey": $0.imageKey,
                     "width": $0.width, "height": $0.height] as [String: Any]
                }
            }
            return row
        }]
        if let edit = opening.refusedEdit { record["refusedEdit"] = ["message": edit.messageId, "text": edit.text] }
        // optional edit/delete time limits from com.beeper.room_features, in seconds.
        if let limits = opening.limits, limits.edit != nil || limits.delete != nil {
            var roomLimits: [String: Int] = [:]
            if let edit = limits.edit { roomLimits["edit"] = edit }
            if let delete = limits.delete { roomLimits["delete"] = delete }
            record["limits"] = roomLimits
        }
        return record
    }

    /// The first screens of the chats at the top of the list, kept before they are opened
    /// (ThreadWarming.swift). It marks nothing read.
    @MainActor private func warmThreads(_ request: [String: Any]) async throws {
        let limit = request["limit"] as? Int ?? 20
        try await warming.warm(request["roomIds"] as? [String] ?? []) {
            let revision = conversationRevision
            let account = try await signedIn()
            guard !signingOut, revision == conversationRevision, let directory = try stored()?.directory else { throw ExactNativeRefusal("the session changed") }
            return ThreadWarming.Source(
                isKept: { [snapshots] room in
                    await withCheckedContinuation { kept in
                        snapshots.async { kept.resume(returning: Self.keepsMessages(in: directory, room: room)) }
                    }
                },
                isOpen: { account.openRoomIds().contains($0) },
                load: { [self] room in
                    let opening = try await account.opening(roomId: room, limit: limit, early: false)
                    guard revision == conversationRevision else { throw CancellationError() }
                    // made for every chat, as it also starts its pictures' downloads.
                    let record = threadRecord(account, roomId: room, opening)
                    return try Self.threadCopy(record)
                },
                keep: { [snapshots] room, text in
                    snapshots.async { _ = try? Self.snapshot(in: directory, room: room, saving: text) }
                },
                close: { account.closeMessages(roomId: $0) })
        }
    }

    /// The text to keep of a warmed chat, nil for none. A chat with unread messages keeps no copy: only a
    /// live first answer opens it at its "New" line.
    private static func threadCopy(_ record: [String: Any]) throws -> String? {
        guard record["settling"] as? Bool == false, record["atEnd"] as? Bool == true, record["firstUnread"] as? String == "",
              (record["messages"] as? [Any])?.isEmpty == false, JSONSerialization.isValidJSONObject(record) else { return nil }
        return String(decoding: try JSONSerialization.data(withJSONObject: record), as: UTF8.self)
    }

    private static func keepsMessages(in directory: URL, room: String) -> Bool {
        guard let text = try? snapshot(in: directory, room: room, saving: nil),
              let kept = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return false }
        return (kept["messages"] as? [Any])?.isEmpty == false
    }

    // serialize reads and atomic replacements off main. never recreate a signed-out store.
    private let snapshots = DispatchQueue(label: "mux.snapshots", qos: .userInitiated)
    @MainActor private var roomVisibilityRevision = 0

    @MainActor private func clearVisibilitySnapshot(store: String) {
        guard let current = try? stored(), current.session.store == store else { return }
        roomVisibilityRevision += 1
        let directory = current.directory
        snapshots.async { _ = try? Self.snapshot(in: directory, room: "", saving: "") }
    }

    private static func snapshot(in directory: URL, room: String, saving text: String?) throws -> String {
        let digest = SHA256.hash(data: Data(room.utf8)).map { String(format: "%02x", $0) }.joined()
        let name = room.isEmpty ? "inbox-v2.json" : "thread-v1-\(digest).json"
        var file = directory.appendingPathComponent(name)
        let files = FileManager.default
        guard let text else {
            guard let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  Date().timeIntervalSince(modified) < 24 * 3600 else { return "" }
            return try String(contentsOf: file, encoding: .utf8)
        }
        let bytes = Data(text.utf8)
        let existed = files.fileExists(atPath: file.path)
        if existed, (try? Data(contentsOf: file)) == bytes {
            // revalidated unchanged data stays eligible without rewriting a large inbox.
            if let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               Date().timeIntervalSince(modified) > 3600 {
                try files.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
            }
            return ""
        }
        try bytes.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try file.setResourceValues(values)
        if !room.isEmpty && !existed {
            let copies = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
                .filter { $0.lastPathComponent.hasPrefix("thread-v1-") && $0.pathExtension == "json" }
            if copies.count > 40 {
                func modified(_ url: URL) -> Date {
                    (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                }
                for old in copies.sorted(by: { modified($0) > modified($1) }).dropFirst(40) {
                    try? files.removeItem(at: old)
                }
            }
        }
        return ""
    }

    /// unavailable shared stores stay in the keychain. only a confirmed missing store
    /// queues server sign-out; moving or repairing metadata happens before opening the sdk.
    private func stored() throws -> (session: StoredSession, directory: URL)? {
        knownStore = ""
        guard let stored = try keychain.read() else { return nil }
        var migrated: StoredSession?
        switch try sessionStore.prepare(stored, persist: { shared in
            guard try keychain.update({ current in
                guard current.usesSameRoute(as: stored) else { return false }
                current.storeLocation = shared.storeLocation
                migrated = current
                return true
            }) else { throw ExactNativeRefusal("the session changed") }
        }) {
        case .available(let session, let directory):
            knownStore = session.store
            return (migrated ?? session, directory)
        case .unavailable: return nil
        case .missing:
            try queueSignOut(stored)
            try keychain.delete()
            return nil
        }
    }

    /// The store `stored` last found, "" for none or one not looked for yet: the Keychain is not read for
    /// each batch of a chat's rows.
    private var knownStore = ""
    var currentStore: String {
        if knownStore.isEmpty { _ = try? stored() }
        return knownStore
    }

    /// Keeps a session the server must still forget: until it does, its device stays on the account. Each
    /// has an item of its own, so none writes over another. ("sign-out" alone is from before that.)
    private func queueSignOut(_ stored: StoredSession) throws {
        let slot = "sign-out.\(stored.session.userId).\(stored.session.deviceId)"
        try SessionKeychain(service: keychain.service, slot: slot).write(stored)
    }

    /// Signs the pending sessions out on the server in the background. One the server cannot
    /// be reached for stays pending for the next launch.
    private func signOutPending() {
        guard !signingOutPending else { return }
        signingOutPending = true
        Task { @MainActor in
            var tried: Set<String> = []
            // listed again after each: another sign-out can join while one is under way.
            while let next = (try? keychain.items(prefix: "sign-out"))?.first(where: { !tried.contains($0.slot) }) {
                tried.insert(next.slot)
                guard let stale = try? next.read() else { continue }
                let scratch = context.temporary.appendingPathComponent("matrix-sign-out-\(UUID().uuidString)", isDirectory: true)
                if await MatrixAccount.signOutOnServer(stale.session, scratchDirectory: scratch) {
                    try? next.delete()
                    moduleLog("matrix: signed out a session whose store was gone")
                }
            }
            signingOutPending = false
        }
    }

    /// A refusal is a reply: `problem` names it for app.ts, which says it to the person.
    @MainActor private func signIn(server: String, user: String, password: String) async -> [String: Any] {
        let store = UUID().uuidString, searchKey = SearchIndex.newKey()
        let stores = sessionStore
        let location = stores.newStoreLocation
        let directory = stores.directory(store: store, location: location)!
        do {
            // an unavailable session still owns its keys. replacing it would orphan them.
            guard try keychain.read() == nil else { throw ExactNativeRefusal("an existing session must be available and signed out before signing in") }
            account = nil
            visits.end()
            resetPictures()
            let signedIn = try await MatrixAccount.signIn(homeserver: server, user: user, password: password,
                                                          deviceName: context.agent ? "Mux test" : "Mux",
                                                          storeDirectory: directory, searchIndexKey: searchKey,
                                                          sessionStorage: keychain.storage(store: store, revision: nil))
            do {
                try keychain.write(StoredSession(session: try signedIn.savedSession(), store: store, searchKey: searchKey, storeLocation: location))
            } catch {
                // a session this device cannot keep must not stay on the server.
                try? await signedIn.signOut()
                throw error
            }
            account = Task { signedIn }
            tellChanges(signedIn)
            logSearchIndex(signedIn)
            return ["ok": true, "problem": "", "detail": ""]
        } catch {
            try? FileManager.default.removeItem(at: directory)
            let problem: String
            switch error as? SignInError {
            case .wrongPassword?: problem = "wrong-password"
            case .serverNotFound?: problem = "server-not-found"
            case .serverNotSupported?: problem = "server-not-supported"
            case .rateLimited?: problem = "rate-limited"
            case .other?, nil: problem = "other"
            }
            return ["ok": false, "problem": problem, "detail": String(describing: error)]
        }
    }

    @MainActor func signedIn() async throws -> MatrixAccount {
        await homeserverHandoff.waitForClient()
        if let account {
            let signed = try await account.value
            try? await phoneContacts.update(nil)
            phoneContacts.apply(signed)
            return signed
        }
        guard let resolved = try stored() else { throw ExactNativeRefusal("signed out") }
        var stored = resolved.session
        // a session kept before the search index gets its key now; its index starts empty.
        if stored.searchKey == nil {
            stored.searchKey = SearchIndex.newKey()
            let keyed = stored
            guard try keychain.update({ current in
                guard current.usesSameRoute(as: keyed) else { return false }
                current.searchKey = keyed.searchKey
                stored = current
                return true
            }) else { throw ExactNativeRefusal("the session changed") }
        }
        let restoring = Task { [stored] in
            try await MatrixAccount.restore(stored.session, storeDirectory: resolved.directory, searchIndexKey: stored.searchKey,
                                            sessionStorage: keychain.storage(store: stored.store, revision: stored.homeserverRevision))
        }
        account = restoring
        do {
            let restored = try await restoring.value
            try? await phoneContacts.update(nil)
            phoneContacts.apply(restored)
            tellChanges(restored)
            logSearchIndex(restored)
            return restored
        } catch {
            account = nil
            throw error
        }
    }

    /// Read receipts go out, except in a drive on an account that is not a test user: a drive
    /// on Rami's real account must never mark a chat read (AGENTS.md, the safety rule), and
    /// with the WhatsApp bridge a receipt also marks the chat read in WhatsApp. A chat's
    /// actions (mute, archive, ...) follow the same rule.
    func sendsReadReceipts(_ account: MatrixAccount) throws -> Bool {
        if !context.agent { return true }
        return try account.userId.hasPrefix("@test")
    }

    /// Edits or deletes your own message, or forgets the frequent emojis. A drive does these, and reacts, only as a test user (`sendsReadReceipts`).
    @MainActor private func messageAction(_ request: [String: Any]) async throws {
        let account = try await signedIn()
        guard try sendsReadReceipts(account) else { throw ExactNativeRefusal("a drive changes only a test user's messages") }
        let roomId = request["roomId"] as? String ?? "", messageId = request["messageId"] as? String ?? ""
        switch request["op"] as? String {
        case "edit": try await account.edit(roomId: roomId, messageId: messageId, text: request["text"] as? String ?? "")
        case "withdrawEdit": try await account.withdrawEdit(roomId: roomId, messageId: messageId)
        case "deleteMessage": try await account.delete(roomId: roomId, messageId: messageId)
        default: try await account.resetFrequentEmojis()
        }
    }

    /// A chat as app.ts takes it; `listed`: the list shows it. Its picture, once downloaded,
    /// tells `topic`.
    @MainActor private func roomRecord(
        _ room: RoomSummary, listed: Bool, _ account: MatrixAccount, topic: String, spaces: [String] = [],
        memberAvatars: [String] = []
    ) -> [String: Any] {
        downloads.rooms[room.id] = room.name
        return ["inboxHidden": room.isInboxHidden, "numberHidden": room.isNumberHidden, "spaces": spaces, "id": room.id, "name": room.name, "roomName": room.roomName, "numberLabel": room.numberLabel,
         "hasCustomNumberName": room.hasCustomNumberName, "isDirect": room.isDirect, "lastMessage": room.lastMessage,
         "lastSender": room.lastSenderName, "lastIsOwn": room.lastIsOwn, "lastStatus": room.lastStatus, "lastTime": Double(room.lastTimestamp),
         "lastKind": room.lastKind,
         // a group's other sender only: a direct chat or an own message shows no picture, so none is downloaded.
         "lastSenderAvatar": (!room.isOneToOne && !room.lastIsOwn && !room.lastSenderName.isEmpty && !room.lastSenderPicture.isEmpty)
            ? cached(avatarFileName(room.lastSenderPicture), topic: topic) { _ = try await account.pictureFile(url: room.lastSenderPicture, directory: self.media) } : "",
         "unread": room.unreadCount, "network": room.network, "markedUnread": room.isMarkedUnread,
         "oneToOne": room.isOneToOne, "chatKind": room.isKindKnown ? (room.isOneToOne ? "person" : "group") : "", "listed": listed, "nameBeforeContacts": room.nameBeforeContacts ?? "",
         "muted": room.isMuted, "mentions": room.unreadMentions, "lowPriority": room.isLowPriority,
         "archived": room.isArchived, "reminder": Double(room.reminderAt ?? 0),
         // Merge Chats: every network, the room a merged chat opens, its merge (a folded room's too) and its rooms.
         "networks": room.networks, "open": room.opensRoom, "merge": room.mergeId ?? room.foldedInto ?? "",
         "mergeDefault": room.mergeDefault, "mergeDefaultHidden": room.mergeDefaultHidden, "mergeAlways": room.mergeAlways,
         "mergeRooms": room.mergeRooms.map { ["id": $0.id, "network": $0.network, "numberLabel": $0.numberLabel] },
         "memberAvatars": memberAvatars.map { "app:/cache/matrix-media/\($0)" },
         "avatar": cached(room.avatarName, topic: topic) { _ = try await account.avatarFile(roomId: room.id, directory: self.media) }]
    }

    @MainActor private func destinationCheck(_ request: [String: Any], roomId: String, account: MatrixAccount)
        -> (@Sendable () async throws -> Void)? {
        guard let merge = request["merge"] as? String, !merge.isEmpty else { return nil }
        let useDefault = request["useDefault"] as? Bool == true
        return {
            guard try await account.permitsAutomaticDestination(roomId, mergeId: merge, useDefault: useDefault) else {
                throw MatrixCoreError.automaticDestinationUnavailable
            }
        }
    }

    /// Send Later. `when` is "tomorrow", "monday" or a picked time without a zone
    /// ("2026-11-04T09:30"), read in the iPhone's calendar and zone. A refusal answers `problem`:
    /// "encrypted", "past" (a time not ahead), "far" (past the server's maximum), "gone" (it went
    /// or was cancelled), or "failed".
    @MainActor private func sendLater(_ op: String, _ request: [String: Any]) async throws -> [String: Any] {
        let account = try await signedIn()
        let roomId = request["roomId"] as? String ?? "", id = request["id"] as? String ?? ""
        func at(_ when: Date) -> Double { (when.timeIntervalSince1970 * 1000).rounded() }
        do {
            switch op {
            case "canSendLater":
                return ["room": roomId, "can": (try? await account.canSendLater(roomId: roomId)) ?? false]
            case "sendLater", "reschedule":
                guard let when = ScheduledMessage.date(for: request["when"] as? String ?? "") else { return ["id": "", "at": 0, "problem": "past"] }
                guard when > Date().addingTimeInterval(5) else { return ["id": "", "at": 0, "problem": "past"] }
                let made = op == "sendLater"
                    ? try await account.sendLater(roomId: roomId, text: request["text"] as? String ?? "",
                                                  replyTo: (request["replyTo"] as? String).flatMap { $0.isEmpty ? nil : $0 }, at: when,
                                                  beforeDispatch: destinationCheck(request, roomId: roomId, account: account))
                    : try await account.reschedule(id: id, at: when)
                changed(.scheduled)
                return ["id": made, "at": at(when), "problem": ""]
            case "scheduledAction":
                if request["action"] as? String == "send" { try await account.sendScheduledNow(id: id) } else { try await account.cancelScheduled(id: id) }
                changed(.scheduled)
                return ["ok": true]
            default:
                let waiting = try await account.scheduledMessages()
                guard !waiting.isEmpty else { return ["messages": [[String: Any]]()] }
                let byId = Dictionary(try await account.rooms().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                return ["messages": waiting.map { m -> [String: Any] in
                    let chat = byId[m.roomId]
                    return ["id": m.id, "room": m.roomId, "chatName": chat?.name ?? m.roomId, "network": chat?.network ?? "matrix",
                            "avatar": chat.map { c in cached(c.avatarName, topic: "scheduled") { _ = try await account.avatarFile(roomId: c.id, directory: self.media) } } ?? "",
                            "body": m.body, "at": Double(m.sendAt), "isReply": m.replyTo != nil]
                }]
            }
        } catch let error as MatrixCoreError {
            let problem: String
            switch error {
            case .scheduleEncrypted: problem = "encrypted"
            case .scheduleGone: problem = "gone"
            case .automaticDestinationUnavailable: problem = "destination"
            case .scheduleRefused(let why): problem = why.contains("DELAY_TOO_LARGE") || why.contains("too large") ? "far" : (why.contains("past") ? "past" : "failed")
            default: throw error
            }
            moduleLog("matrix: send later refused (\(problem)): \(error)")
            return op == "scheduledAction" ? ["ok": false, "problem": problem] : ["id": "", "at": 0, "problem": problem]
        }
    }

    /// What the search screen shows for a query (`query`), a kind (`kind`: images, videos, links,
    /// files, audio or "") and the chats opened last (`recent`, newest first). With `room`, the
    /// search in that chat: its messages, and its kinds by their type.
    @MainActor private func search(_ request: [String: Any]) async throws -> [String: Any] {
        let started = Date()
        let query = request["query"] as? String ?? "", room = request["room"] as? String ?? ""
        let kind = SearchKind(rawValue: request["kind"] as? String ?? "")
        let part = request["part"] as? String ?? ""
        let account: MatrixAccount
        if part == "chats", !query.isEmpty, let current = self.account { account = try await current.value }
        else { account = try await signedIn() }
        let topic = !room.isEmpty ? "search" : (part == "chats" ? "searchChats" : "searchMedia")
        var people: [FoundPerson] = []
        var chats: [RoomSummary] = [], messages: [FoundMessage] = [], links: [FoundMessage] = []
        if !room.isEmpty {
            (messages, links) = try await newestSearch("room", visit: request["visit"] as? Int ?? 0) {
                if let kind { return (try await account.chatKind(kind, query, roomId: room), []) }
                guard !query.isEmpty else { return ([], []) }
                let found = try await account.search(query, in: room)
                return (found.messages, found.links)
            }
        } else if part == "chats" {
            if query.isEmpty {
                chats = try await account.chats(request["recent"] as? [String] ?? [])
            } else {
                let rooms = try await account.roomsForSearch()
                chats = Array(MatrixAccount.chatsNamed(query, in: rooms).prefix(8))
            }
        } else if part == "people" {
            let revision = conversationRevision
            guard !signingOut, try account.userId == request["owner"] as? String else { throw CancellationError() }
            phoneContacts.apply(account)
            let contactRevision = phoneContacts.searchGeneration
            let rooms = try await account.roomsForSearch()
            (people, chats) = try await newestSearch(part, visit: request["visit"] as? Int ?? 0) {
                let found = account.people(query, in: rooms)
                try Task.checkCancellation()
                return found
            }
            guard !signingOut, conversationRevision == revision else { throw CancellationError() }
            phoneContacts.apply(account)
            guard phoneContacts.searchGeneration == contactRevision else { throw CancellationError() }
            chats = Array(chats.prefix(8))
        } else {
            (messages, links) = try await indexedMessages(account, visit: request["visit"] as? Int ?? 0, query: query, kind: kind)
        }
        moduleLog("matrix: search \(part.isEmpty ? "messages" : part) answered \(chats.count) chats, \(messages.count) messages and \(links.count) links in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
        func hit(_ m: FoundMessage) -> [String: Any] {
            ["room": m.chat.id, "chatName": m.chat.name, "isDirect": m.chat.isDirect, "network": m.chat.network,
             "avatar": cached(m.chat.avatarName, topic: topic) { _ = try await account.avatarFile(roomId: m.chat.id, directory: self.media) },
             "event": m.eventId, "senderName": m.senderName, "isOwn": m.isOwn, "body": m.body, "time": Double(m.timestamp),
             "kind": m.kind.rawValue, "links": m.links,
             "picture": cached(m.image?.thumbnailName ?? m.video?.posterName ?? "", topic: topic, origin: MediaOrigin(room: m.chat.id, own: m.isOwn, kind: .images)) {
                 _ = try await account.searchPicture(eventId: m.eventId, directory: self.media) },
             "width": m.image?.width ?? m.video?.width ?? 0, "height": m.image?.height ?? m.video?.height ?? 0,
             "seconds": Int((Double(m.video?.duration ?? m.audio?.duration ?? 0) / 1000).rounded(m.audio == nil ? .down : .toNearestOrAwayFromZero)),
             "isVoice": m.audio?.isVoice ?? false, "fileName": m.file?.name ?? "", "fileSize": m.file?.size ?? 0,
             "senderPicture": cached(m.senderPictureName, topic: topic) {
                 _ = try await account.pictureFile(url: m.senderPicture, directory: self.media) }]
        }
        return ["people": people.map { ["id": $0.id, "name": $0.name, "detail": $0.detail, "network": $0.network, "phone": $0.dialablePhone, "account": $0.accountId, "identifier": $0.identifier] },
                "chats": chats.map { roomRecord($0, listed: true, account, topic: topic) },
                "messages": messages.map(hit), "links": links.map(hit)]
    }

    /// Runs a search off the main actor and stops the one of an earlier visit (each edit of the words
    /// is a visit). One asked again in the same visit runs beside the first, which may still answer.
    @MainActor private func newestSearch<Found: Sendable>(_ name: String, visit: Int,
                                                          _ search: @escaping @Sendable () async throws -> Found) async throws -> Found {
        if let previous = searches[name] {
            if visit < previous.visit { throw CancellationError() }
            if visit > previous.visit { previous.cancel() }
        }
        let task = Task(operation: search)
        searches[name] = (visit, { task.cancel() })
        return try await task.value
    }

    @MainActor private func indexedMessages(_ account: MatrixAccount, visit: Int, query: String, kind: SearchKind?) async throws
        -> (messages: [FoundMessage], links: [FoundMessage]) {
        let owner = ObjectIdentifier(account)
        if let previous = indexedSearch, previous.owner == owner, visit < previous.visit { throw CancellationError() }
        let task: Task<(messages: [FoundMessage], links: [FoundMessage]), Error>
        // A downloaded thumbnail redraws the rows from the same index answer.
        if let previous = indexedSearch, previous.owner == owner, previous.visit == visit,
           previous.query == query, previous.kind == kind, let cached = previous.task {
            task = cached
        } else {
            indexedSearch?.task?.cancel()
            task = Task {
                let rooms = try await account.roomsForSearch()
                if let kind {
                    let matches = try await account.searchMessages(kind: kind, query, using: rooms)
                    return (matches, [])
                }
                let found = try await account.searchMessages(query, using: rooms)
                return (found.messages, found.links)
            }
            indexedSearch = (owner, visit, query, kind, task)
        }
        do {
            return try await task.value
        } catch {
            // Retain the latest visit and clear only this attempt, even if another has started.
            if indexedSearch?.task == task { indexedSearch?.task = nil }
            throw error
        }
    }

    /// Logs the search index's size and its backfill's time, for a large account's numbers: each
    /// minute while the backfill runs, then once when it is done.
    private func logSearchIndex(_ account: MatrixAccount) {
        func mb(_ bytes: UInt64?) -> String { bytes.map { String(format: "%.1f MB", Double($0) / 1_000_000) } ?? "unknown" }
        Task { [weak account] in
            for _ in 0..<120 {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                guard let account else { return }
                let status = await account.searchIndexStatus()
                moduleLog("matrix: search index \(mb(status.indexBytes)), event cache \(mb(status.eventCacheBytes)), backfill \(status.backfillDone ? "done" : "running") after \(Int(status.backfillSeconds)) s")
                if status.backfillDone { return }
            }
        }
    }

    /// A photo message's thumbnail as an `app:/` path once it is here (see `cached`); until then
    /// the one it showed before, if any.
    @MainActor private func thumbnail(_ account: MatrixAccount, roomId: String, message: Message) -> String {
        let key = "\(roomId)/\(message.presentationId.isEmpty ? message.id : message.presentationId)"
        let path = cached(message.image?.thumbnailName ?? "", then: .room(roomId), origin: MediaOrigin(room: roomId, own: message.isOwn, kind: .images)) {
            _ = try await account.imageFile(roomId: roomId, messageId: message.id, full: false, directory: self.media)
        }
        if path.isEmpty { return message.image == nil ? "" : shownThumbnails[key] ?? "" }
        shownThumbnails[key] = path
        return path
    }

    /// A video message's poster as an `app:/` path once it is here (see `cached`); "" for none.
    @MainActor private func poster(_ account: MatrixAccount, roomId: String, message: Message) -> String {
        guard let video = message.video else { return "" }
        return cached(video.posterName, then: .room(roomId), origin: MediaOrigin(room: roomId, own: message.isOwn, kind: .images)) {
            _ = try await account.videoPoster(roomId: roomId, messageId: message.id, directory: self.media)
        }
    }

    /// Puts a picked photo or file, which app.ts prepared under `app:/tmp`, in the room's send queue.
    @MainActor private func sendMedia(_ request: [String: Any]) async throws -> Bool {
        func int(_ value: Any?) -> Int { (value as? NSNumber)?.intValue ?? 0 }
        guard let file = appFile(request["path"] as? String ?? "") else { throw ExactNativeRefusal("sendMedia takes an app:/tmp path") }
        let small = request["thumbnail"] as? [String: Any]
        let thumbnail = small.flatMap { t in appFile(t["path"] as? String ?? "").map {
            Attachment.Thumbnail(file: $0, mimetype: t["mimetype"] as? String ?? "image/jpeg", size: int(t["size"]),
                                 width: int(t["width"]), height: int(t["height"]))
        } }
        let attachment = Attachment(file: file, name: request["name"] as? String, mimetype: request["mimetype"] as? String ?? "application/octet-stream",
                                    size: int(request["size"]),
                                    kind: request["photo"] as? Bool == true ? .photo(width: int(request["width"]), height: int(request["height"])) : .file,
                                    thumbnail: thumbnail)
        let caption = request["caption"] as? String ?? "", replyTo = request["replyTo"] as? String ?? ""
        let roomId = request["roomId"] as? String ?? ""
        let account = try await signedIn()
        let id = try await account.sendAttachment(roomId: roomId, attachment: attachment,
                                                     caption: caption.isEmpty ? nil : caption, replyTo: replyTo.isEmpty ? nil : replyTo,
                                                     keepDraft: request["keepDraft"] as? Bool == true,
                                                     beforeDispatch: destinationCheck(request, roomId: roomId, account: account))
        // the photo shows in the chat from its own thumbnail at once, before the send queue's copy is read.
        if let id, attachment.kind != .file, let shown = (small?["path"] as? String) ?? (request["path"] as? String) {
            shownThumbnails["\(roomId)/\(id)"] = shown
            changed(.room(roomId))
        }
        return true
    }

    /// A recording (`app:/tmp/voice/…`) as the voice message that goes (`prepareVoice`): the Ogg Opus
    /// file's `app:/tmp` path, its length in milliseconds, its size and waveform; or that message put
    /// in the room's send queue (`sendVoice`). A drive sends one only as a test user, as it reacts.
    @MainActor private func voice(_ request: [String: Any]) async throws -> [String: Any] {
        guard let file = appFile(request["path"] as? String ?? "") else { throw ExactNativeRefusal("\(request["op"] ?? "") takes an app:/tmp path") }
        if request["op"] as? String == "prepareVoice" {
            let notes = context.temporary.appendingPathComponent("voice-notes", isDirectory: true)
            let note = try await VoiceNote.prepare(recording: file, directory: notes)
            let folder = note.file.deletingLastPathComponent().lastPathComponent
            return ["path": "app:/tmp/voice-notes/\(folder)/\(note.file.lastPathComponent)", "duration": note.duration,
                    "size": note.size, "waveform": note.waveform]
        }
        let account = try await signedIn()
        guard try sendsReadReceipts(account) else { throw ExactNativeRefusal("a drive sends a voice message only as a test user") }
        let note = VoiceNote(file: file, duration: (request["duration"] as? NSNumber)?.intValue ?? 0,
                             size: (request["size"] as? NSNumber)?.intValue ?? 0,
                             waveform: (request["waveform"] as? [NSNumber])?.map(\.doubleValue) ?? [])
        let replyTo = request["replyTo"] as? String ?? ""
        let roomId = request["roomId"] as? String ?? ""
        try await account.sendVoice(roomId: roomId, note: note,
                                    replyTo: replyTo.isEmpty ? nil : replyTo, presentationId: request["presentationId"] as? String ?? "",
                                    beforeDispatch: destinationCheck(request, roomId: roomId, account: account))
        // the queue has its own copy after join. discard only this successful
        // take and its encoder output, never a draft or another queued source.
        let temp = context.temporary
        if file.deletingLastPathComponent().deletingLastPathComponent().path == temp.appendingPathComponent("voice-notes").path,
           file.lastPathComponent == "Voice message.ogg" {
            unlink(file.path)
            rmdir(file.deletingLastPathComponent().path)
            if let raw = appFile(request["recording"] as? String ?? ""),
               raw.deletingLastPathComponent().path == temp.appendingPathComponent("voice").path,
               raw.lastPathComponent.hasPrefix("take-") {
                unlink(raw.path)
            }
        }
        return ["ok": true]
    }

    /// The file an `app:/tmp/…`, `app:/cache/…` or `app:/data/…` path names in this module's folders.
    func appFile(_ path: String) -> URL? {
        let roots = [("app:/tmp/", context.temporary), ("app:/cache/", context.cache), ("app:/data/", context.data)]
        guard let (prefix, root) = roots.first(where: { path.hasPrefix($0.0) }) else { return nil }
        let rest = path.dropFirst(prefix.count).split(separator: "/").map(String.init)
        guard !rest.isEmpty, !rest.contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        return rest.reduce(root) { $0.appendingPathComponent($1) }
    }

    /// A sender's picture as an `app:/` path once it is here (see `cached`).
    @MainActor private func senderPicture(_ account: MatrixAccount, roomId: String, message: Message) -> String {
        let url = message.senderPicture
        return cached(message.senderPictureName, then: .room(roomId)) {
            _ = try await account.pictureFile(url: url, directory: self.media)
        }
    }

    /// A downloaded picture's `app:/` path once its file is here. Until then "": `fetch`
    /// starts (once), and when it ends app.ts is told `change`, so it asks again.
    @MainActor func cached(_ name: String, then change: MatrixChange, origin: MediaOrigin? = nil, fetch: @escaping () async throws -> Void) -> String {
        cached(name, topic: topic(change), origin: origin, fetch: fetch)
    }

    /// One fetch per file wakes every source waiting for it.
    @MainActor func downloadIsCoolingDown(_ name: String) -> Bool {
        failedDownloads[name].map { clock() < $0 } ?? false
    }

    @MainActor func cached(_ name: String, topic: String, origin: MediaOrigin? = nil, notifyOnFailure: Bool = false,
                           fetch: @escaping () async throws -> Void) -> String {
        guard !name.isEmpty else { return "" }
        if FileManager.default.fileExists(atPath: media.appendingPathComponent(name).path) { return "app:/cache/matrix-media/\(name)" }
        if downloadIsCoolingDown(name) { return "" }
        failedDownloads[name] = nil
        let first = waiting[name] == nil
        waiting[name, default: []].insert(topic)
        guard first else { return "" }
        pictureTasks[name] = Task { @MainActor in
            defer { if !Task.isCancelled { pictureTasks[name] = nil } }
            do {
                try Task.checkCancellation()
                try await fetch()
                guard !Task.isCancelled else { return }
                downloads.downloaded(media.appendingPathComponent(name), origin: origin)
                for topic in waiting.removeValue(forKey: name) ?? [] {
                    changed(topic: topic)
                }
            } catch {
                guard !Task.isCancelled else { return }
                let topics = waiting.removeValue(forKey: name) ?? []
                if (error as? URLError)?.code != .resourceUnavailable && !(error is CancellationError) {
                    failedDownloads[name] = clock().addingTimeInterval(60)
                    if notifyOnFailure {
                        for topic in topics { changed(topic: topic) }
                    }
                }
            }
        }
        return ""
    }

    /// Passes the account's changes to app.ts, as the topics its sources watch:
    /// `rooms`, and `thread:<room id>` for an open chat.
    @MainActor private func tellChanges(_ account: MatrixAccount, inspectHomeserver: Bool = true) {
        observeLifecycle()
        lifecycleAccount = account
        #if os(macOS)
        account.setForeground(NSApp.isActive)
        #else
        let app = UIApplication.shared
        account.setForeground(app.applicationState != .background)
        account.useBackgroundTime { expired in
            let task = app.beginBackgroundTask(withName: "Send", expirationHandler: expired)
            guard task != .invalid else { return nil }
            return { app.endBackgroundTask(task) }
        }
        #endif
        account.onChange { [weak self] change in
            Task { @MainActor in self?.changed(change) }
        }
        account.onConnectionFailure { [weak self, weak account] persistent in
            Task { @MainActor in
                guard let self, let account, self.lifecycleAccount === account, self.backgroundSince == nil else { return }
                self.checkHomeserver(account, discover: false, syncKeepsFailing: persistent)
            }
        }
        if inspectHomeserver { checkHomeserver(account, discover: true) }
    }

    @MainActor private func updateAccountForeground(_ foreground: Bool) {
        lifecycleAccount?.setForeground(foreground)
        if foreground {
            let since = backgroundSince
            backgroundSince = nil
            if let since, since.duration(to: .now) >= .seconds(300), let account = lifecycleAccount {
                checkHomeserver(account, discover: true)
            }
        } else if backgroundSince == nil {
            backgroundSince = .now
        }
    }

    /// The old account remains usable while discovery and whoami run. A failed sync also
    /// checks an already-moved route for rollback, at most once every 30 seconds.
    @MainActor private func checkHomeserver(_ client: MatrixAccount, discover: Bool, syncKeepsFailing: Bool = false) {
        guard !context.agent, !signingOut,
              let stored = try? keychain.read(), discover || stored.fallbackHomeserver != nil else { return }
        if homeserverCheck != nil {
            if !discover { homeserverFailurePending = homeserverFailurePending == true || syncKeepsFailing }
            return
        }
        let now = ContinuousClock.now
        if !discover, !client.loginHasEnded,
           let lastHomeserverCheck, lastHomeserverCheck.duration(to: now) < .seconds(30) { return }
        lastHomeserverCheck = now
        homeserverCheck = Task { [weak self, weak client] in
            defer { self?.finishedHomeserverCheck() }
            guard let change = await HomeserverDiscovery().change(from: stored.session, fallback: stored.fallbackHomeserver,
                                                                  discover: discover, syncKeepsFailing: syncKeepsFailing),
                  let self, let client else { return }
            await homeserverHandoff.whenIdle {
                guard !signingOut, lifecycleAccount === client,
                      let current = try? keychain.read(), current.usesSameRoute(as: stored), current.session == stored.session,
                      let directory = sessionStore.directory(store: current.store, location: current.storeLocation ?? .data) else { return }
                await moveHomeserver(client, from: current, to: change, directory: directory)
            }
        }
    }

    @MainActor private func finishedHomeserverCheck() {
        homeserverCheck = nil
        guard let persistent = homeserverFailurePending else { return }
        homeserverFailurePending = nil
        if let client = lifecycleAccount, backgroundSince == nil { checkHomeserver(client, discover: false, syncKeepsFailing: persistent) }
    }

    @MainActor private func moveHomeserver(_ old: MatrixAccount, from current: StoredSession,
                                          to change: HomeserverDiscovery.Change, directory: URL) async {
        let rooms = old.openRoomIds()
        let typingRoom = typing?.room
        typing = nil
        warming.end()
        indexedSearch = nil
        searches = [:]
        resetPictures()
        account = nil
        lifecycleAccount = nil

        let next = current.moving(to: change)
        var unpublished: MatrixAccount?
        do {
            try await old.pauseForHomeserverMove()
            let opened = try await MatrixAccount.restore(next.session, storeDirectory: directory, searchIndexKey: next.searchKey,
                sessionStorage: keychain.storage(store: next.store, revision: next.homeserverRevision, preparing: (next.session, current)),
                holdingSends: true)
            unpublished = opened
            guard !opened.loginHasEnded, try keychain.publishHomeserver(next, replacing: current) else {
                throw ExactNativeRefusal("the session changed")
            }
            lastHomeserverCheck = nil
            homeserverFailurePending = nil
            installAfterHomeserverMove(opened, rooms: rooms, typingRoom: typingRoom)
        } catch {
            // The old Keychain record is still authoritative. Reopen its client on the same
            // directory and leave a future ordinary restore retryable if even that fails.
            moduleLog("matrix: homeserver change deferred")
            if let unpublished { try? await unpublished.pauseForHomeserverMove() }
            if let saved = try? keychain.read(), saved.usesSameRoute(as: current),
               let restored = try? await MatrixAccount.restore(saved.session, storeDirectory: directory, searchIndexKey: saved.searchKey,
                   sessionStorage: keychain.storage(store: saved.store, revision: saved.homeserverRevision), holdingSends: true) {
                installAfterHomeserverMove(restored, rooms: rooms, typingRoom: typingRoom)
            } else {
                changed(.rooms)
            }
        }
    }

    @MainActor private func installAfterHomeserverMove(_ replacement: MatrixAccount, rooms: [String], typingRoom: String?) {
        account = Task { replacement }
        phoneContacts.apply(replacement)
        tellChanges(replacement, inspectHomeserver: false)
        if let typingRoom { typing = RoomTyping(room: typingRoom, module: self) }
        applyReceiptWatch()
        changed(.rooms)
        for room in rooms { changed(.room(room)); changed(.info(room)) }
        changed(.profile)
        changed(.scheduled)
        changed(.bookmarks)
        changed(.search)
        changed(topic: "typing")
    }

    private func changed(_ change: MatrixChange) {
        changed(topic: topic(change))
    }

    private func changed(topic: String) {
        if changedTopics.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self else { return }
                let topics = changedTopics
                changedTopics = []
                // Picture readers also watch their base. Exact asks once per emitted topic.
                for topic in topics {
                    if let slash = topic.lastIndex(of: "/"), topics.contains(String(topic[..<slash])) { continue }
                    context.changed(topic)
                }
            }
        }
        changedTopics.insert(topic)
    }

    private func topic(_ change: MatrixChange) -> String {
        switch change {
        case .rooms: return "rooms"
        case .room(let roomId): return "thread:\(roomId)"
        case .profile: return "profile"
        case .info(let roomId): return "info:\(roomId)"
        case .scheduled: return "scheduled"
        case .bookmarks: return "bookmarks"
        case .search: return "search"
        }
    }

    @MainActor private func resetPictures() {
        for task in pictureTasks.values { task.cancel() }
        pictureTasks.removeAll()
        waiting.removeAll()
        failedDownloads.removeAll()
        shownThumbnails.removeAll()
    }

    /// Asks the server to forget this device, then forgets the session here. If the server
    /// could not be reached, the session waits to be signed out there later.
    @MainActor private func signOut() async throws -> Bool {
        conversationRevision += 1
        signingOut = true
        homeserverCheck?.cancel()
        defer { signingOut = false }
        warming.end()
        typing = nil
        sendPermission = nil
        indexedSearch?.task?.cancel()
        indexedSearch = nil
        searches.values.forEach { $0.cancel() }
        searches = [:]
        #if os(iOS)
        pendingWebPush = nil
        #endif
        // resolving first refuses sign-out when the actual store cannot be reached.
        // read the metadata after migration, so deletion always names its actual directory.
        let resolved = try stored()
        guard let resolved else {
            if try keychain.read() != nil { throw ExactNativeRefusal("the session's store is unavailable") }
            signOutPending()
            return false
        }
        let stored = resolved.session
        var forgotten = false
        let webPusher = stored.webPusher
        var webPushRemoved = webPusher == nil
        if let signedIn = try? await signedIn() {
            await signedIn.avatars.stop()
            await deletePusher(signedIn, stored)
            if let webPusher {
                webPushRemoved = (try? await signedIn.deletePusher(appId: WebPushPairing.appID, pushkey: webPusher.pushkey)) != nil
            }
            forgotten = (try? await signedIn.signOut()) != nil
        }
        account = nil
        if !forgotten { try queueSignOut(stored) }
        try keychain.delete()
        knownStore = ""
        visits.end()
        try? FileManager.default.removeItem(at: resolved.directory)
        downloads.reset()
        try? FileManager.default.removeItem(at: media)
        try? FileManager.default.removeItem(at: files)
        resetPictures()
        #if os(iOS)
        ChatNotifications.clearAll()
        #endif
        if !forgotten { signOutPending() }
        return !forgotten && !webPushRemoved
    }
}
let exactModule: ExactModule.Type = Matrix.self
