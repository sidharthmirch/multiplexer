import CryptoKit
import Foundation
#if canImport(MatrixRustSDK)
import MatrixRustSDK
#endif

/// One signed-in Matrix account and its local store.
public final class MatrixAccount: @unchecked Sendable {
    let client: Client
    let avatars = AvatarDownloads()
    /// The pins this device knows (Pinned.swift).
    let pins = Pins()
    /// The chat actions this device asked for and the server has not confirmed (ChatActions.swift).
    let chats = ChatStates()
    /// The emojis this device counted and the server has not confirmed (MessageActions.swift).
    let emojiUses = EmojiUseStates()
    /// The message search index's backfill and the found pictures (Search.swift).
    let search = SearchState()
    /// The chats' media timelines and own names (ChatInfo.swift).
    let infoStates = ChatInfoStates()
    let numberStates = ChatInfoStates()
    let numberSelections = NumberSelections()
    /// The bookmarks this device wrote and the server has not confirmed (Bookmarks.swift).
    let bookmarkStates = BookmarkStates()
    let reminderStates = ReminderStates()
    let labelStates = LabelStates()
    /// The account data events read from the server while the store had none (AccountData.swift).
    let serverAccountData = ServerAccountData()
    let mergeStates = MergeStates()
    let scopeStates = ScopeStates()
    let groupMuteSync: GroupMuteSync
    let contactBook = ContactBook()

    /// The newest message each chat's preview showed, and the watch on other devices' archives,
    /// deletes and names (ListFreshness.swift).
    let latest: LatestMessages
    /// The newest message of a chat the sdk has no latest event for, from the server (NewestMessages.swift).
    let newestMessages: NewestMessages
    let previewNames = PreviewNames()
    let outgoing = OutgoingSends()
    /// What each bridged chat the member count leaves open is, from its bridge (RoomKinds.swift).
    let roomKinds: RoomKinds
    let whoamiPoller: WhoamiPoller
    private var isForeground = false
    private var bridgeHealthNetworks: Set<String> = []
    private var bridgeHealthPoller: Task<Void, Never>?
    /// Whether the health poll is running, for the tests.
    var hasBridgeHealthPoller: Bool { lock.withLock { bridgeHealthPoller != nil } }
    /// This account's messages that a bridge reported as delivered (Deliveries.swift).
    let deliveries: Deliveries
    let accountDataWatch = AccountDataWatch()
    /// The list preview's receipts and the watch that reads them again (PreviewReceipts.swift).
    let receipts = PreviewReceipts()
    let receiptWatch = PreviewReceiptWatch()
    private var signingOut = false
    /// From before the sync's first start until it fails or the account signs out. A slow first sync stays here
    /// for the next try. `connection` listens for the server's return.
    private var sync: (service: SyncService, keeper: SyncKeeper, state: RoomListState, connection: TaskHandle)?
    /// False until the sync's first answer of this launch, and again after a sync error.
    var syncHasAnswered: Bool { lock.withLock { sync?.state.hasAnswered == true } }
    /// Listens for the server ending this login.
    private var loginWatch: TaskHandle?
    private var sendQueueWatch: TaskHandle?
    /// The watch being installed, shared by everything that waits for it.
    private var sendQueueWatchStart: Task<Void, Error>?
    /// The sdk's queues send from the first look at them, before a watch can hear: they are held until it does.
    private enum SendQueues { case untouched, held, starting(Task<Void, Never>), started }
    private var sendQueues = SendQueues.untouched
    /// The startup watch replays unsent echoes from the SDK's store. Transient errors
    /// themselves are not stored, so these echoes would otherwise look like fresh sends.
    private var restoredSends: [String: Set<String>] = [:]
    private var removingSends: Set<String> = []
    private let sendRemovalFile: URL
    private var pendingSendRemovals: [String: Set<String>]
    private var sendRemovalRetries: [String: Task<Void, Never>] = [:]
    private var startedUnblockedSendQueues = false
    private struct SendRetry {
        let transaction: String
        let delay: Duration
        let due: ContinuousClock.Instant
        let task: Task<Void, Never>
    }
    private var sendRetries: [String: SendRetry] = [:]
    /// The events the server made of this launch's sends, by transaction. A timeline can show one later, or without its transaction.
    private var sentEvents = SentEvents()
    func sentEvent(_ transaction: String) -> String? { lock.withLock { sentEvents[transaction] } }
    /// An edit waits for this transaction's message: its event is kept until `stopSeekingSentEvent`.
    func seekSentEvent(_ transaction: String) { lock.withLock { sentEvents.seek(transaction) } }
    func stopSeekingSentEvent(_ transaction: String) { lock.withLock { sentEvents.stopSeeking(transaction) } }
    private var loginEnded = false
    /// The sync's start, shared: callers at launch (the list, Send Later, Bookmarks) ask at once,
    /// and a second sync service with its own room list crashed the sdk.
    private var syncStart: Task<Void, Error>?
    /// Whether a start is pending or done, for the tests.
    var hasSyncStart: Bool { lock.withLock { syncStart != nil } }
    private var waitsForMoreChats = false
    private let lock = NSLock()
    private var changeHandler: (@Sendable (MatrixChange) -> Void)?
    /// The room list's listener, kept so that it keeps listening, and the rooms in its order.
    private(set) var roomEntries: RoomListEntriesWithDynamicAdaptersResult?
    private(set) var roomOrder: RoomEntries?
    /// How many rooms the server's list had when this sync started.
    var listedRooms = 0
    /// How long the list must not change to count as settled, and how long it is waited for once it runs.
    var listQuiet: TimeInterval = 2, listPatience: TimeInterval = 60
    /// The server's list was whole here and quiet since the launch.
    private var listIsSettled = false
    /// Starts the search backfill once the list has settled.
    private var backfillStart: Task<Void, Never>?
    var waitsForBackfill: Bool { lock.withLock { backfillStart != nil } }
    /// One live timeline for each chat that was opened, so a chat opened again does not page back.
    private var openChats: [String: OpenChat] = [:]
    private final class OpenChat: @unchecked Sendable {
        var opening: Task<LiveTimeline, Error>!
        /// The timeline once it is ready, which `rooms()` reads without waiting.
        var ready: LiveTimeline?
    }
    private let roomsRead = SharedRead<[RoomSummary]?>()
    private var lastRooms: [RoomSummary]?
    private var openingSearchRooms: Task<[RoomSummary], Error>?

    init(client: Client, storeDirectory: URL) throws {
        self.client = client
        let removalFile = storeDirectory.appendingPathComponent("pending-send-removals.json")
        sendRemovalFile = removalFile
        do {
            pendingSendRemovals = try JSONDecoder().decode([String: Set<String>].self, from: Data(contentsOf: removalFile))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            pendingSendRemovals = [:]
        }
        latest = LatestMessages(file: storeDirectory.appendingPathComponent("latest-messages.json"))
        newestMessages = NewestMessages(file: storeDirectory.appendingPathComponent("newest-messages.json"))
        roomKinds = RoomKinds.stored(in: storeDirectory)
        groupMuteSync = GroupMuteSync(storeDirectory: storeDirectory)
        whoamiPoller = WhoamiPoller(names: WhoamiNames.stored(in: storeDirectory))
        deliveries = Deliveries(file: storeDirectory.appendingPathComponent("delivered-messages.json"))
        // a photo or file on its way tells how much of it is uploaded (`Message.uploadProgress`).
        client.enableSendQueueUploadProgress(enable: true)
        loginWatch = try? client.setDelegate(delegate: LoginEnded { [weak self] in
            Task { await self?.stopSync() }
        })
        newestMessages.settled = { [weak self] in self?.isListSettled ?? true }
    }

    deinit {
        backfillStart?.cancel()
        bridgeHealthPoller?.cancel()
        whoamiPoller.cancelRefresh()
        stopSendQueueWatch()
    }

    /// Signs in with a user name and password. `homeserver` is a server name
    /// (`matrix.org`) or a URL; the store lives in `storeDirectory`, with the message search
    /// index, encrypted with `searchIndexKey` (`SearchIndex.newKey`; nil: not encrypted).
    /// `sessionStorage` is where the session is kept for other processes (the notification
    /// extension): the sdk reads it there again, and saves a refreshed token there. Throws a
    /// `SignInError`.
    public static func signIn(homeserver: String, user: String, password: String, deviceName: String, storeDirectory: URL,
                              searchIndexKey: String? = nil, sessionStorage: SessionStorage = .memory()) async throws -> MatrixAccount {
        do {
            let client = try await builder(storeDirectory, role: .app(searchIndexKey: searchIndexKey), sessionStorage: sessionStorage)
                .serverNameOrHomeserverUrl(serverNameOrUrl: homeserver).build()
            try await client.login(username: user, password: password, initialDeviceName: deviceName, deviceId: nil)
            let account = try MatrixAccount(client: client, storeDirectory: storeDirectory)
            // the sdk reads the session back from the storage (the cross-process lock): it must
            // hold the new one. the app's Keychain storage saves only into an item it already has;
            // the app writes its item right after.
            if let saved = try? account.savedSession(), sessionStorage.load()?.accessToken != saved.accessToken {
                sessionStorage.save(saved)
            }
            return account
        } catch {
            throw SignInError(error)
        }
    }

    /// Signs in again with a session that `savedSession()` returned, and the search index's key
    /// it signed in with (another key starts the index again, empty). `sessionStorage`: as for
    /// `signIn`; by default the session is kept in memory only.
    public static func restore(_ saved: SavedSession, storeDirectory: URL, searchIndexKey: String? = nil,
                               sessionStorage: SessionStorage? = nil) async throws -> MatrixAccount {
        let client = try await builder(storeDirectory, role: .app(searchIndexKey: searchIndexKey), sessionStorage: sessionStorage ?? .memory(saved))
            // the session names its sync; asking the server again would fail a launch without the network.
            .slidingSyncVersionBuilder(versionBuilder: .none)
            .homeserverUrl(url: saved.homeserverUrl).build()
        let account = try MatrixAccount(client: client, storeDirectory: storeDirectory)
        if !account.pendingSendRemovals.isEmpty {
            await client.enableAllSendQueues(enable: false)
            account.sendQueues = .held
        }
        try await client.restoreSession(session: saved.sdkSession)
        return account
    }

    /// Signs a session out on the server without its store (a reinstall lost it), through
    /// a scratch store that is deleted after. True when the server no longer knows the
    /// session, now or before; false when it could not be reached, so try again later.
    public static func signOutOnServer(_ saved: SavedSession, scratchDirectory: URL) async -> Bool {
        defer { try? FileManager.default.removeItem(at: scratchDirectory) }
        do {
            try await restore(saved, storeDirectory: scratchDirectory).client.logout()
            return true
        } catch ClientError.MatrixApi(.unknownToken, _, _, _) {
            return true
        } catch {
            return false
        }
    }

    /// Who opens a store: the app, or the notification extension, in its own process (Push.swift).
    enum Role {
        case app(searchIndexKey: String?)
        case notifications
    }

    static func builder(_ storeDirectory: URL, role: Role, sessionStorage: SessionStorage) throws -> ClientBuilder {
        let data = storeDirectory.appendingPathComponent("data"), cache = storeDirectory.appendingPathComponent("cache")
        for folder in [data, cache] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let builder = ClientBuilder()
            .sessionPaths(dataPath: data.path, cachePath: cache.path)
            .slidingSyncVersionBuilder(versionBuilder: .discoverNative)
            // the cross-process lock needs it: a process reads the session again when another
            // may have refreshed its token.
            .setSessionDelegate(sessionDelegate: SessionBridge(sessionStorage))
        switch role {
        case .app(let searchIndexKey):
            let search = SearchIndex.directory(in: storeDirectory)
            try FileManager.default.createDirectory(at: search, withIntermediateDirectories: true)
            // the notification extension may open the same store from its own process.
            return builder.crossProcessLockConfig(crossProcessLockConfig: .multiProcess(holderName: MatrixPush.appLock))
                // the sdk indexes each message the device syncs or pages back; its backfill pages back
                // every chat (`startSearchBackfill`), which needs automatic back-pagination.
                .withSearchIndexStore(path: search.path, key: searchIndexKey)
                .enableAutomaticBackPagination(enableAutomaticBackPagination: true)
                // once the account's backup is open (`recover`), a message this device has no key
                // for fetches its key from the backup, as Element X does.
                .backupDownloadStrategy(backupDownloadStrategy: .afterDecryptionFailure)
        case .notifications:
            // an extension has little memory (about 24 MB): no event cache, no latest events, no
            // search index.
            return builder.crossProcessLockConfig(crossProcessLockConfig: .multiProcess(holderName: MatrixPush.extensionLock))
                .systemIsMemoryConstrained()
        }
    }

    public var userId: String {
        get throws { try client.session().userId }
    }

    public func savedSession() throws -> SavedSession {
        let s = try client.session()
        return SavedSession(userId: s.userId, deviceId: s.deviceId, homeserverUrl: s.homeserverUrl,
                            accessToken: s.accessToken, refreshToken: s.refreshToken, oauthData: s.oauthData,
                            nativeSlidingSync: s.slidingSyncVersion == .native)
    }

    /// Calls `handler`, from any thread, when the room list or an open chat changes.
    /// The room list is watched from the first `rooms()`, a chat from its first `messages()`.
    public func onChange(_ handler: @escaping @Sendable (MatrixChange) -> Void) {
        lock.withLock { changeHandler = handler }
    }

    func notify(_ change: MatrixChange) {
        lock.withLock { changeHandler }?(change)
    }

    /// The chats this account has joined (no spaces), after the first sync, newest message first.
    /// Lists that ask at the same time share one read of them (SharedRead.swift).
    public func rooms(timeout: TimeInterval = 30) async throws -> [RoomSummary] {
        try await startSync(timeout: timeout)
        return try await storedRooms()
    }

    /// The chats as this device keeps them, without the sync.
    func storedRooms() async throws -> [RoomSummary] {
        // a read that waited for its turn must not begin on an account that signs out meanwhile.
        let rooms = await roomsRead.value { () -> [RoomSummary]? in
            guard !self.lock.withLock({ self.signingOut }) else { return nil }
            return await self.readRooms()
        }
        guard let rooms, !lock.withLock({ signingOut }) else { throw CancellationError() }
        return rooms
    }

    private func readRooms() async -> [RoomSummary] {
        var rooms: [RoomSummary] = []
        // Start in server order to break ties and place chats whose message time is unknown.
        let ordered = lock.withLock { roomOrder }?.ids() ?? []
        let rank = Dictionary(ordered.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        // a room the service has not ranked yet keeps the client's order, after the ranked ones.
        // a space groups rooms; it is not a chat.
        let known = client.rooms()
        let loading = isLoading(known)
        let joined = known.filter { $0.membership() == .joined && !$0.isSpace() }.enumerated()
            .sorted { (rank[$0.element.id()] ?? Int.max, $0.offset) < (rank[$1.element.id()] ?? Int.max, $1.offset) }
            .map(\.element)
        let me = (try? client.userId()) ?? ""
        var unknown: [NewestMessages.Request] = []
        var unnamed: [PreviewNames.Member] = []
        // the chats whose kind waits on their bridge's word.
        var unkinded: [String] = []
        var receivers = Set<String>()
        var limitsToAsk = Set<String>()
        var iMessageToAsk = Set<String>()
        for room in joined {
            let info = try? await room.roomInfo()
            var summary = RoomSummary(id: room.id(), name: "", isDirect: await room.isDirect(),
                                      lastMessage: "", lastSenderName: "", lastIsOwn: false, lastTimestamp: 0,
                                      avatarName: room.avatarUrl().map(avatarFileName) ?? "",
                                      unreadCount: Int(info?.numUnreadMessages ?? 0),
                                      network: info.map { RoomNetwork.of($0, ownUserId: me) } ?? RoomNetwork.matrix)
            let iMessage: IMessageDirect?
            if let info {
                iMessage = await iMessageDirect(room, info: info, ownUserId: me)
                let needsKind = summary.fillKind(info, pins: pins, kinds: roomKinds, iMessage: iMessage)
                if needsIMessageState(info, isDirect: summary.isDirect, ownUserId: me) {
                    iMessageToAsk.insert(summary.id)
                }
                if summary.network == "whatsapp", summary.isOneToOne, roomKinds.needsReceiverRefresh(summary.id) {
                    receivers.insert(summary.id)
                }
                if (needsKind || receivers.contains(summary.id) || iMessageToAsk.contains(summary.id)
                    || roomKinds.kind(summary.id) != nil),
                   roomKinds.limits(summary.id) == nil {
                    limitsToAsk.insert(summary.id)
                }
                if needsKind || receivers.contains(summary.id) || limitsToAsk.contains(summary.id)
                    || iMessageToAsk.contains(summary.id) { unkinded.append(summary.id) }
                summary.fillActions(info, chats: chats)
                if summary.isOneToOne {
                    summary.counterpart = iMessage?.counterpart
                        ?? info.heroes.map(\.userId).first { $0 != me && !info.serviceMembers.contains($0) } ?? ""
                    let number = iMessage?.handle?.phone ?? PhoneNumber.inBridgeIdentifier(summary.counterpart)
                    summary.phones = number.map { [$0] } ?? []
                }

                summary.avatarName = await roomAvatar(room, info: info, oneToOne: summary.isOneToOne,
                                                      iMessage: iMessage).map(avatarFileName) ?? ""
            } else { iMessage = nil }
            summary.name = RoomName.display(room.displayName(), roomId: summary.id, oneToOne: summary.isOneToOne,
                                            counterpart: summary.counterpart, canonicalAlias: info?.canonicalAlias,
                                            iMessage: iMessage, rawName: info?.rawName)
            let newest = await room.latestEvent()
            if case .none = newest {} else { newestMessages.hasLatest(summary.id) }
            switch newest {
            case .remote(let timestamp, let sender, let isOwn, let profile, let content):
                summary.fillLast(timestamp: timestamp, sender: sender, isOwn: isOwn, profile: profile, content: content)
                // the latest event may have no profile even though the room member has a name.
                if !isOwn, summary.channelSenders.contains(sender) {
                    summary.hideChannelSender()
                } else {
                    await fillPreviewName(&summary, sender: sender, room: room, unnamed: &unnamed)
                }
                // Detect deletions against the raw event before resolving the message time.
                latest.fill(&summary)
                if summary.lastMessage != "Message deleted" {
                    switch content {
                    case .callInvite, .rtcNotification:
                        break
                    case .msgLike, .roomMembership, .profileChange, .state,
                         .failedToParseMessageLike, .failedToParseState:
                        if let found = newestMessages.newest(summary.id), found.seen == timestamp {
                            if case .msgLike = content {
                                // The fetched event may still contain the text before an edit.
                                summary.lastTimestamp = found.timestamp
                            } else {
                                found.fill(&summary)
                                await fillPreviewName(&summary, sender: found.sender, room: room, unnamed: &unnamed)
                            }
                        } else {
                            let request = NewestMessages.Request(id: summary.id, raw: timestamp)
                            // An edit changes the raw time. Keep the resolved time for both order and receipts.
                            let held = newestMessages.pendingTime(request)
                            summary.lastTimestamp = held ?? timestamp
                            summary.isTimeUnresolved = held == nil
                            unknown.append(request)
                        }
                    }
                }
                if summary.lastIsOwn, !summary.lastMessage.isEmpty, summary.lastMessage != "Message deleted" {
                    summary.lastStatus = await previewStatus(room, info: info, timestamp: summary.lastTimestamp, text: summary.lastMessage)
                }
            case .local(let timestamp, let sender, let profile, let content, _):
                // A queued message keeps its text or media preview without a delivery receipt.
                summary.fillLast(timestamp: timestamp, sender: sender, isOwn: true, profile: profile, content: content)
            case .none:
                // A previously visible event may have been deleted.
                if let found = newestMessages.newest(summary.id), (found.seen ?? 0) == 0 {
                    found.fill(&summary)
                    await fillPreviewName(&summary, sender: found.sender, room: room, unnamed: &unnamed)
                } else if newestMessages.isBlank(summary.id, showed: latest.hasShown(summary.id), due: { [weak self] in self?.notify(.rooms) }) {
                    unknown.append(.init(id: summary.id, raw: 0))
                }
            case .remoteInvite:
                break
            }
            if let live = readyTimeline(summary.id), let newest = live.items.newestForPreview() {
                summary.fillDeleted(newest)
                // a delivery is known only for a chat that is open, whose newest message is at hand.
                if summary.lastStatus == "sent", newest.isDelivered,
                   newest.timestamp == summary.lastTimestamp { summary.lastStatus = "delivered" }
            }
            if summary.lastMessage == "Message deleted" { summary.lastStatus = "" }
            if chats.hasReads(summary.id) { summary.fillReads(chats, receipt: await ownReceipt(room)) }
            rooms.append(summary)
        }
        rooms = inMessageOrder(rooms) { $0.lastTimestamp }
        latest.save()
        newestMessages.ask(unknown, fetch: { [weak self] id in await self?.newestMessage(roomId: id) },
                           done: { [weak self] in self?.notify(.rooms) })
        previewNames.ask(unnamed, settled: isListSettled, fetch: { [weak self] member in
            guard let self, !self.loginHasEnded, let room = try? self.client.getRoom(roomId: member.room) else { return nil }
            do { return try await room.memberDisplayName(userId: member.user) ?? "" } catch { return nil }
        }, done: { [weak self] in self?.notify(.rooms) })
        roomKinds.ask(unkinded, receivers: receivers, limits: limitsToAsk, iMessage: iMessageToAsk,
                      fetchAll: { [weak self] ids in
                          guard let self, let session = try? self.savedSession() else { return nil }
                          return await BridgeInfoServer(session: session).chats(ids)
                      },
                      fetch: { [weak self] id in await self?.bridgedChat(roomId: id) },
                      // An opening can share the inbox's in-flight lookup. Refresh its bylines too.
                      resolved: { [weak self] id, kind in
                          guard kind == .group, let self, let live = self.readyTimeline(id),
                                !live.items.channelSenders().isEmpty else { return }
                          self.notify(.room(id))
                      },
                      done: { [weak self] in self?.notify(.rooms) })
        receipts.remember(rooms)
        await fillPinOrders(&rooms)
        let multipleNumbers = await fillNumbers(&rooms)
        await fillCustomNames(&rooms)
        lock.withLock {
            watchBridgeHealth(Set(rooms.map(\.network)))
            if multipleNumbers { _ = refreshWhoami(.names) }
        }
        let reconcile = await fillChatStates(&rooms)
        await fillInboxHidden(&rooms)
        await fillMerges(&rooms, loading: loading)
        await fillReminders(&rooms)
        lock.withLock { lastRooms = rooms }
        if reconcile { scheduleGroupMutes() }
        return rooms
    }

    /// Whether a row may read a chat's members from the server: that read is slow, and one per chat held the
    /// first lists up. A caller that asks once and exits gets no later list.
    var readsMembers: Bool { lock.withLock { listIsSettled || waitsForMoreChats } }

    /// A name for a group's preview that shows its sender's id.
    private func fillPreviewName(_ summary: inout RoomSummary, sender: String, room: Room, unnamed: inout [PreviewNames.Member]) async {
        let shown = summary.lastSenderName
        guard !summary.lastIsOwn, !summary.isDirect, !summary.lastMessage.isEmpty, !summary.channelSenders.contains(sender),
              shown == sender || shown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let member = PreviewNames.Member(room: summary.id, user: sender)
        var name = previewNames.name(member)
        if name == nil {
            if !Task.isCancelled, lock.withLock({ waitsForMoreChats && !loginEnded && !signingOut }) { name = try? await room.memberDisplayName(userId: sender) } else { unnamed.append(member) }
        }
        summary.fillPreviewSender(sender: sender, memberName: name)
    }

    public func setForeground(_ foreground: Bool) {
        lock.withLock {
            // A short outage can stop a send queue without changing the room list state.
            if foreground, !isForeground, !loginEnded, !signingOut {
                Task { [weak self] in await self?.startSendQueues() }
            }
            isForeground = foreground
            updateBridgeHealthPoller()
        }
    }

    /// Polls the bridges behind these chats' networks. Called with the account lock held.
    func watchBridgeHealth(_ networks: Set<String>) {
        bridgeHealthNetworks = networks.subtracting([RoomNetwork.matrix])
        updateBridgeHealthPoller()
    }

    /// Called with the account lock held.
    private func updateBridgeHealthPoller() {
        guard !signingOut, !loginEnded, isForeground, !bridgeHealthNetworks.isEmpty else {
            bridgeHealthPoller?.cancel()
            bridgeHealthPoller = nil
            whoamiPoller.cancelRefresh()
            return
        }
        guard bridgeHealthPoller == nil else { return }
        bridgeHealthPoller = Task { [weak self] in
            while !Task.isCancelled {
                if let refresh = self?.refreshBridgeHealthIfNeeded() {
                    await refresh.value
                    // A foreground return can join a cancelled request that is still finishing.
                    if refresh.isCancelled { continue }
                }
                do { try await Task.sleep(for: .seconds(WhoamiPoller.retryDelay)) }
                catch { return }
            }
        }
    }

    private func refreshBridgeHealthIfNeeded() -> Task<Void, Never>? {
        lock.withLock {
            guard !Task.isCancelled, !signingOut, isForeground, !bridgeHealthNetworks.isEmpty else { return nil }
            return refreshWhoami(.health)
        }
    }

    /// Called with the account lock held.
    private func refreshWhoami(_ demand: WhoamiPoller.Demand) -> Task<Void, Never>? {
        // an ended login's token is dead.
        guard !loginEnded else { return nil }
        return whoamiPoller.refresh(demand, chatNetworks: bridgeHealthNetworks, fetch: { [weak self] in
            guard let session = try? self?.savedSession() else { return nil }
            return await ConversationHTTP(saved: session).connections()
        }, done: { [weak self] in self?.notify(.rooms) })
    }

    public func connectionIssues() -> [BridgeConnection] {
        whoamiPoller.health.snapshot()
    }

    /// Searches reuse the unfiltered inbox summaries. If search opens before the inbox
    /// has loaded, its sections share one initial load. Compose can read the store before sync.
    public func roomsForSearch(localOnly: Bool = false) async throws -> [RoomSummary] {
        if let rooms = lock.withLock({ lastRooms }) { return rooms }
        if localOnly { return try await storedRooms() }
        let opening = lock.withLock {
            if let openingSearchRooms { return openingSearchRooms }
            let task = Task {
                defer { self.lock.withLock { self.openingSearchRooms = nil } }
                return try await self.rooms()
            }
            openingSearchRooms = task
            return task
        }
        return try await opening.value
    }

    /// releases a timeline after a serialized snapshot consumer has finished reading it.
    /// do not call while another operation is opening or using this room.
    public func closeMessages(roomId: String) { lock.withLock { openChats[roomId] = nil } }

    /// A room's messages, oldest first. The first call opens the chat's live timeline with
    /// its last `limit` messages; later calls return those and every message since, so a
    /// new message never pushes one the reader has loaded out of the chat.
    /// The opening's fill is in: a chat opened here shows its full first screen.
    public func messages(roomId: String, limit: Int, timeout: TimeInterval = 30) async throws -> [Message] {
        let live = try await liveTimeline(roomId, limit: limit, timeout: timeout)
        await live.waitForFill()
        return await pageNow(live, roomId: roomId, limit: limit).messages
    }

    /// `windowed`: the app's chat screen, whose answer is bounded (MessageWindow.swift); the
    /// public `messages` (the command line's) is not.
    func pageNow(_ live: LiveTimeline, roomId: String, limit: Int, windowed: Bool = false) async -> (messages: [Message], atStart: Bool, atEnd: Bool) {
        // a chat deleted here or on another device shows only what came after.
        live.items.since = await chatMarks().cleared[roomId] ?? 0
        let shown = live.page(limit: limit, windowed: windowed)
        // a quote's sender or a reader whose name no message carries: from the room's members.
        lookUpNames(roomId, live.items.names)
        return shown
    }

    /// Set by the tests' shared device, which one test run reuses: `signOut()` then closes only what
    /// a test opened. Never set by the app.
    private var heldByTests = false
    func holdForTests(_ held: Bool) { lock.withLock { heldByTests = held } }

    /// What one test opened on a shared device: the change handler, the chats' timelines and the info
    /// pages' media timelines. The sync, the store and the watches stay, as they do between an app's
    /// screens.
    func closeOpenedForTests() {
        lock.withLock {
            changeHandler = nil
            openChats = [:]
        }
        infoStates.forgetAll()
    }

    /// The chats whose timeline is open (or opening).
    func openRoomIds() -> [String] { lock.withLock { Array(openChats.keys) } }

    /// The chat's live timeline, opened the first time with its last `limit` messages.
    func liveTimeline(_ roomId: String, limit: Int, timeout: TimeInterval) async throws -> LiveTimeline {
        let chat = lock.withLock {
            if let open = openChats[roomId] { return open }
            let chat = OpenChat()
            chat.opening = Task { try await self.openTimeline(roomId, chat, limit: limit, timeout: timeout) }
            openChats[roomId] = chat
            return chat
        }
        do {
            return try await chat.opening.value
        } catch {
            lock.withLock { if openChats[roomId] === chat { openChats[roomId] = nil } }
            throw error
        }
    }

    /// The chat's live timeline to send in. A send that failed for now (no network, a busy server) stops
    /// the room's send queue, and nothing more goes until it starts again.
    func sendingTimeline(_ roomId: String, timeout: TimeInterval) async throws -> LiveTimeline {
        let live = try await liveTimeline(roomId, limit: 20, timeout: timeout)
        let target = try await room(roomId, timeout: timeout)
        lock.withLock {
            if !backsOffSending(in: roomId) { enableSendQueue(target, in: roomId) }
        }
        return live
    }

    private func openTimeline(_ roomId: String, _ chat: OpenChat, limit: Int, timeout: TimeInterval) async throws -> LiveTimeline {
        let target = try await room(roomId, timeout: timeout)
        // a timeline starts its chat's queue, and one opened while the queues are held would leave it stopped.
        await prepareTimelineQueues()
        let timeline = try await target.timeline()
        let items = TimelineItems(me: (try? client.userId()) ?? "")
        items.waitingToSend = { [weak self] in self?.waitingToSend(in: roomId) ?? [] }
        items.deliveries = deliveries
        let services = (try? await target.roomInfo())?.serviceMembers ?? []
        items.serviceMembers = Set(services)
        if !services.isEmpty {
            let direct = await target.isDirect()
            // The bridge state can arrive after the timeline opens.
            items.channelSenders = { [roomKinds] in
                RoomNetwork.channelSenders(serviceMembers: services, isDirect: direct, groupPortal: roomKinds.kind(roomId) == .group)
            }
        }
        items.since = await chatMarks().cleared[roomId] ?? 0
        items.onRefused = { [weak timeline] item, change in
            Task { _ = try? await timeline?.abortSend(itemId: item, target: change) }
        }
        let handle = await timeline.addListener(listener: items)
        let live = LiveTimeline(timeline: timeline, items: items, handle: handle)
        // a bridge's delivery reports come as room events of their own, while the chat is open.
        live.statusHandle = watchDeliveries(target, roomId: roomId)
        // the chat opens on what this device has kept of it, else on the first page with a message
        // (R04: waiting for a full screen of history held a chat on its spinner for a second or more).
        // The timeline hands over what it keeps in its first diff, a moment after the listener; a
        // message there is enough to open on, with no wait for the diffs to go quiet.
        let opened = Date()
        while items.newestForPreview() == nil, Date().timeIntervalSince(opened) < 0.2 { try? await Task.sleep(nanoseconds: 10_000_000) }
        if items.newestForPreview() == nil { try await live.pageBack(until: 1, quiet: 0.15) }
        live.show(last: limit)
        // from here on, a change is news: a message came, or one was sent, edited or removed.
        items.onChange = { [weak self] in self?.notify(.room(roomId)) }
        // a sender's name comes with the room's members; until they load, a message shows the
        // sender's id. Their profiles arrive as timeline changes; a quote's and a reader's names
        // are looked up again.
        Task {
            await timeline.fetchMembers()
            items.names.membersLoaded()
            self.notify(.room(roomId))
        }
        lock.withLock { chat.ready = live }
        // the list learns a kept delivery of the chat's newest message only from its open chat.
        if items.newestForPreview()?.isDelivered == true { notify(.rooms) }
        // the rest of the chat's first screen comes behind it; the chat hears when it is in.
        live.startFill(to: limit) { [weak self] in self?.notify(.room(roomId)) }
        return live
    }

    /// The chat's live timeline if it is open, else nil.
    func readyTimeline(_ roomId: String) -> LiveTimeline? { lock.withLock { openChats[roomId]?.ready } }

    public func showLatest(roomId: String) -> Bool {
        readyTimeline(roomId)?.showLatest() ?? false
    }

    /// Shows `count` older messages in an open chat: those the timeline has, then pages
    /// back from the server.
    public func loadOlder(roomId: String, count: Int = 20, timeout: TimeInterval = 30) async throws {
        let live = try await liveTimeline(roomId, limit: count, timeout: timeout)
        try await live.showOlder(count)
    }

    /// Shows `count` newer messages the timeline already holds. The step exceeds `loadOlder`'s so the new
    /// last row lands past the list's `reachend` margin.
    public func loadNewer(roomId: String, count: Int = 50) {
        readyTimeline(roomId)?.showNewer(count)
    }

    /// True once an open chat shows the room's first message: there is nothing older to load.
    public func isAtStart(roomId: String, timeout: TimeInterval = 30) async throws -> Bool {
        let live = try await liveTimeline(roomId, limit: 20, timeout: timeout)
        await live.waitForFill()
        return live.atStart
    }

    /// Puts a text message in the room's send queue and returns at once. The chat shows
    /// it at once as `sending`, then `sent`, or `failed`. With `replyTo`, a message's id (or the
    /// event id a draft keeps), it answers that message; one the server does not have yet cannot
    /// be answered. Clear the chat's stored draft unless the send came from a different composer.
    /// returns its local echo id, or nil if the timeline has not reported it within a second.
    @discardableResult
    public func send(roomId: String, text: String, replyTo: String? = nil, presentationId: String = "",
                     timeout: TimeInterval = 30, keepDraft: Bool = false,
                     beforeDispatch: (@Sendable () async throws -> Void)? = nil) async throws -> String? {
        try await sending(roomId) {
            let live = try await sendingTimeline(roomId, timeout: timeout)
            let id = try await live.items.enqueue(.text, body: text, presentationId: presentationId) {
                try await beforeDispatch?()
                let content = try typedContent(text)
                if let eventId = live.items.replyEventId(replyTo) {
                    _ = try await live.timeline.sendReply(msg: content, eventId: eventId)
                } else {
                    _ = try await live.timeline.send(msg: content)
                }
            }
            if !keepDraft {
                try? await room(roomId, timeout: timeout).clearComposerDraft(threadRoot: nil)
            }
            return id
        }
    }

    /// Adds this account's reaction `key` (an emoji) to a message, or takes it back when it
    /// is there. An added one counts among the frequent emojis (`frequentEmojis`).
    public func toggleReaction(roomId: String, messageId: String, key: String, timeout: TimeInterval = 30) async throws {
        let live = try await sendingTimeline(roomId, timeout: timeout)
        guard let event = live.items.event(of: messageId) else { throw MatrixCoreError.noMessage(messageId) }
        // the sdk adds or takes back from its own state at the call, and says which (true: added).
        if try await live.timeline.toggleReaction(itemId: event.eventOrTransactionId, key: key) {
            await countReaction(key)
        }
    }

    /// Sends a text message and returns once the server has accepted it.
    public func sendAndWait(roomId: String, text: String, timeout: TimeInterval = 30) async throws {
        try await send(roomId: roomId, text: text, timeout: timeout)
        let live = try await liveTimeline(roomId, limit: 20, timeout: timeout)
        try await poll(timeout: timeout, what: "sending the message") {
            switch live.items.messages().last(where: { $0.isOwn && $0.body == text })?.sendState {
            case .sent?: return true
            case .failed?: throw MatrixCoreError.sendFailed(text)
            default: return false
            }
        }
    }

    /// Sends a failed message again. A failure the sdk can recover from (no network) stops
    /// the room's send queue, so it starts the queue again; a message the server refused
    /// waits until it is retried.
    public func retry(roomId: String, messageId: String, timeout: TimeInterval = 30) async throws {
        let live = try await liveTimeline(roomId, limit: 20, timeout: timeout)
        guard let itemId = live.items.eventOrTransactionId(of: messageId) else { throw MatrixCoreError.noMessage(messageId) }
        // the person asks for it now: the automatic retry's wait (`sendRetries`) does not hold it.
        let target = try await room(roomId, timeout: timeout)
        try lock.withLock {
            guard !removingSends.contains(roomId), pendingSendRemovals[roomId] == nil else { throw CancellationError() }
            enableSendQueue(target, in: roomId)
        }
        _ = try await live.timeline.retrySend(itemId: itemId, target: .event)
    }

    /// A photo message's picture as a file in `directory`: its thumbnail (at most
    /// `thumbnailSide` pixels a side), or with `full` the original. Downloaded once; later
    /// calls return the same file.
    public func imageFile(roomId: String, messageId: String, full: Bool, directory: URL,
                          thumbnailSide: UInt64 = 800, timeout: TimeInterval = 30) async throws -> URL {
        let live = try await liveTimeline(roomId, limit: 20, timeout: timeout)
        // a photo of the info page's grid is in the chat's media timeline.
        guard let (source, thumbnailSource, image) = await (mediaItems(roomId, for: messageId) ?? live.items).image(of: messageId) else {
            throw MatrixCoreError.noImage(messageId)
        }
        let file = directory.appendingPathComponent(full ? image.fullName : image.thumbnailName)
        if FileManager.default.fileExists(atPath: file.path) { return file }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data: Data
        if full || image.isSticker || image.isAnimated {
            // a sticker is small, and a server's thumbnail of it would lose its transparency; a
            // server's thumbnail of an animated GIF is one still frame.
            data = try await client.getMediaContent(mediaSource: source)
        } else if let thumbnail = thumbnailSource, let small = try? await client.getMediaContent(mediaSource: thumbnail) {
            // the sender's own thumbnail: a photo this device sends has it in the send queue's cache.
            data = small
        } else {
            // a server may have no thumbnail for a small picture: then the picture itself.
            do {
                data = try await client.getMediaThumbnail(mediaSource: source, width: thumbnailSide, height: thumbnailSide)
            } catch {
                data = try await client.getMediaContent(mediaSource: source)
            }
        }
        guard isDrawable(data) else { throw MatrixCoreError.noImage(messageId) }
        try data.write(to: file, options: .atomic)
        return file
    }

    /// A room's picture as a file in `directory`, at most `side` pixels a side; nil when the
    /// room has none. Downloaded once; later calls return the same file.
    public func avatarFile(roomId: String, directory: URL, side: UInt64 = 160) async throws -> URL? {
        guard let room = try client.getRoom(roomId: roomId), let url = await roomAvatar(room) else { return nil }
        return try await pictureFile(url: url, directory: directory, side: side)
    }

    /// A picture's media url (a sender's, `Message.senderPicture`) as a file in `directory`,
    /// at most `side` pixels a side. Downloaded once; later calls return the same file.
    public func pictureFile(url: String, directory: URL, side: UInt64 = 160, name: String? = nil) async throws -> URL {
        let file = directory.appendingPathComponent(name ?? avatarFileName(url))
        do {
            return try await avatars.load(file: file, avatar: url, side: side, session: savedSession())
        } catch let error as URLError where error.code == .appTransportSecurityRequiresSecureConnection {
            // iOS lets URLSession reach only local servers over http. The sdk reaches the others.
            let data = try await sdkPicture(url: url, side: side)
            guard isDrawable(data) else { throw URLError(.badServerResponse) }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            return file
        }
    }

    /// Sends a read receipt for the room's newest message. Others see it as read; a bridge
    /// with double puppeting passes it on (on WhatsApp, the chat turns read too). A chat marked
    /// unread by hand loses its mark: the sdk's receipt leaves it. The list shows the chat read at
    /// once, and unread again if the server refuses the receipt (`ChatStates.reads`).
    public func markRead(roomId: String, timeout: TimeInterval = 30, mergeId: String = "") async throws {
        let target = try await room(roomId, timeout: timeout)
        if !mergeId.isEmpty, try await !permitsAutomaticDestination(roomId, mergeId: mergeId) { return }
        let read = await showRead(target)
        do {
            try await target.markAsRead(receiptType: .read)
        } catch {
            chats.refusedRead(read, of: roomId)
            notify(.rooms)
            throw error
        }
        // marked unread again meanwhile: the mark stays.
        guard chats.tookRead(read, of: roomId) else { return }
        recheckRead(roomId)
        try await writeMark(target, false, afterRead: read)
    }

    /// Removes a message that the server does not have (it failed, or still waits in the
    /// queue). A sent message is left alone.
    public func discard(roomId: String, messageId: String, timeout: TimeInterval = 30) async throws {
        try await removeMessage(roomId: roomId, messageId: messageId, onlyUnsent: true, timeout: timeout)
    }

    func removeMessage(roomId: String, messageId: String, onlyUnsent: Bool, timeout: TimeInterval) async throws {
        if messageId.hasPrefix("$") {
            let target = try await room(roomId, timeout: timeout)
            let live = try await liveTimeline(roomId, limit: 20, timeout: timeout)
            guard let itemId = live.items.eventOrTransactionId(of: messageId) else { throw MatrixCoreError.noMessage(messageId) }
            guard !onlyUnsent else { return }
            defer { lock.withLock { if !backsOffSending(in: roomId) { enableSendQueue(target, in: roomId) } } }
            try await live.timeline.redactEvent(eventOrTransactionId: itemId, reason: nil)
            return
        }

        // Fence timers and new sends before opening a timeline, including during cold startup.
        let starting: Task<Void, Never>? = try lock.withLock {
            guard !loginEnded, !signingOut, removingSends.insert(roomId).inserted else { throw CancellationError() }
            if case .starting(let task) = sendQueues { return task }
            return nil
        }
        var target: Room?
        var resumes = false
        defer { finishSendRemoval(in: roomId, target: target, resume: resumes) }
        await starting?.value
        let sdkRoom = try await room(roomId, timeout: timeout)
        target = sdkRoom
        resumes = sdkRoom.isSendQueueEnabled() || lock.withLock { sendRetries[roomId] != nil }
        sdkRoom.enableSendQueue(enable: false)

        var transaction = messageId
        if case .transactionId(let known)? = readyTimeline(roomId)?.items.eventOrTransactionId(of: messageId) {
            transaction = known
        }
        do {
            // Save the intent before touching the SDK store so a relaunch can finish it safely.
            try rememberSendRemoval(transaction, in: roomId)
            let live = try await liveTimeline(roomId, limit: 20, timeout: timeout)
            let itemId = live.items.eventOrTransactionId(of: messageId)
                ?? sentEvent(transaction).map { .eventId(eventId: $0) }
            guard let itemId else { throw MatrixCoreError.noMessage(messageId) }
            if case .transactionId(let known) = itemId, known != transaction {
                let provisional = transaction
                transaction = known
                try rememberSendRemoval(known, in: roomId, replacing: provisional)
            }
            if !onlyUnsent || itemId == .transactionId(transactionId: transaction) {
                try await live.timeline.redactEvent(eventOrTransactionId: itemId, reason: nil)
            }
        } catch {
            // Use a fresh SDK timeline. The chat timeline may have failed to open or lost the echo.
            if let removed = try? await recoverSendRemoval(transaction, from: sdkRoom) {
                forgetSendRemoval(transaction, in: roomId)
                if removed {
                    resumes = true
                    return
                }
                if (error as? MatrixCoreError) != .noMessage(messageId) { resumes = true }
            }
            throw error
        }
        forgetSendRemoval(transaction, in: roomId)
        resumes = true
    }

    private func rememberSendRemoval(_ transaction: String, in room: String, replacing provisional: String? = nil) throws {
        try lock.withLock {
            if let provisional { pendingSendRemovals[room]?.remove(provisional) }
            pendingSendRemovals[room, default: []].insert(transaction)
            try JSONEncoder().encode(pendingSendRemovals).write(to: sendRemovalFile, options: .atomic)
        }
    }

    private func forgetSendRemoval(_ transaction: String, in room: String) {
        lock.withLock {
            pendingSendRemovals[room]?.remove(transaction)
            if pendingSendRemovals[room]?.isEmpty == true { pendingSendRemovals[room] = nil }
            // A stale intent is safe to replay. Absence will be verified again on the next launch.
            try? JSONEncoder().encode(pendingSendRemovals).write(to: sendRemovalFile, options: .atomic)
            restoredSends[room]?.remove(transaction)
            if restoredSends[room]?.isEmpty == true { restoredSends[room] = nil }
            if sendRetries[room]?.transaction == transaction { sendRetries.removeValue(forKey: room)?.task.cancel() }
        }
    }

    private func finishSendRemoval(in room: String, target: Room?, resume: Bool) {
        lock.withLock {
            removingSends.remove(room)
            if pendingSendRemovals[room] != nil { scheduleSendRemoval(in: room) }
            if let target, resume || sendRetries[room] != nil, !backsOffSending(in: room) { enableSendQueue(target, in: room) }
        }
        Task { [weak self] in await self?.enableInitialSendQueues() }
    }

    /// True if cancelled, false if already absent. An error leaves the room fenced off.
    private func recoverSendRemoval(_ transaction: String, from target: Room) async throws -> Bool {
        let itemId = EventOrTransactionId.transactionId(transactionId: transaction)
        if let timeline = try? await target.timeline(), (try? await timeline.abortSend(itemId: itemId, target: .event)) == true {
            return true
        }
        let snapshot = PendingSendSnapshot(transaction)
        let watch = try await target.subscribeToSendQueueUpdates(listener: snapshot)
        watch.cancel()
        guard !snapshot.containsTransaction else { throw MatrixCoreError.sendFailed(transaction) }
        return false
    }

    /// Called with the account lock held. Retry an unresolved cancellation while its room stays paused.
    private func scheduleSendRemoval(in room: String) {
        guard !loginEnded, !signingOut, sendRemovalRetries[room] == nil else { return }
        sendRemovalRetries[room] = Task { [weak self] in
            var delay = Duration.seconds(5)
            while !Task.isCancelled {
                do { try await Task.sleep(for: delay) }
                catch { return }
                guard await self?.retrySendRemoval(in: room) == true else { return }
                delay = min(delay * 2, .seconds(30))
            }
        }
    }

    /// Whether the retry task should keep trying.
    private func retrySendRemoval(in room: String) async -> Bool {
        let transaction: String? = lock.withLock {
            guard !loginEnded, !signingOut, let transaction = pendingSendRemovals[room]?.first, removingSends.insert(room).inserted else {
                sendRemovalRetries[room] = nil
                return nil
            }
            return transaction
        }
        guard let transaction else { return false }
        var resumedTarget: Room?
        defer { finishSendRemoval(in: room, target: resumedTarget, resume: true) }
        do {
            let target = try await self.room(room, timeout: 5)
            _ = try await recoverSendRemoval(transaction, from: target)
            forgetSendRemoval(transaction, in: room)
            lock.withLock { sendRemovalRetries[room] = nil }
            resumedTarget = target
            return false
        } catch {
            return true
        }
    }

    /// Creates a private room and returns its id.
    public func createRoom(name: String, encrypted: Bool = false) async throws -> String {
        try await client.createRoom(request: CreateRoomParameters(name: name, isEncrypted: encrypted, visibility: .private, preset: .privateChat))
    }

    /// The account's recovery, once this device has finished setting up its encryption.
    public func recoveryStatus() async -> RecoveryStatus {
        let encryption = client.encryption()
        await encryption.waitForE2eeInitializationTasks()
        switch encryption.recoveryState() {
        case .enabled: return .enabled
        case .disabled: return .disabled
        // the sdk says incomplete while the account's cross-signing secrets are missing here,
        // even after the recovery key opened the backup: with the backup open, this device reads
        // its older messages, which is what recovery is for.
        case .incomplete: return encryption.backupState() == .enabled ? .enabled : .incomplete
        case .unknown: return .unknown
        }
    }

    /// Signs out, which removes this device from the account.
    public func signOut() async throws {
        // a test run's shared device (the tests' SharedTestDevices) stays signed in for the whole run:
        // a test's sign-out closes only what that test opened, and the run signs it out at its end.
        if lock.withLock({ heldByTests }) { closeOpenedForTests(); return }
        await avatars.stop()
        let start = lock.withLock {
            signingOut = true
            sendQueueWatchStart?.cancel()
            updateBridgeHealthPoller()
            changeHandler = nil
            return syncStart
        }
        outgoing.stop()
        // Drain startup before tearing down any observers it may be installing.
        start?.cancel()
        _ = await start?.result
        stopSendQueueWatch()
        let sync = lock.withLock {
            roomEntries = nil
            roomOrder = nil
            openChats = [:]
            syncStart = nil
            defer { self.sync = nil }
            return self.sync
        }
        sync?.connection.cancel()
        let backfillStart = lock.withLock { self.backfillStart }
        backfillStart?.cancel()
        await backfillStart?.value
        search.stop()
        accountDataWatch.stop()
        receiptWatch.stop()
        // no request of the newest-message asks may still run when the client signs out.
        await newestMessages.stop()
        await previewNames.stop()
        await roomKinds.stop()
        await whoamiPoller.stop()
        await sync?.keeper.stop()
        await sync?.service.stop()
        try await client.logout()
    }

    /// The first list waits for the chats after the newest ones too. For a caller that asks once and exits
    /// (the command line), which would never see them. Call before the first ask.
    public func waitForMoreChats() { lock.withLock { waitsForMoreChats = true } }

    /// Starts the sync once, for every caller; a start that failed is tried again at the next call.
    func startSync(timeout: TimeInterval) async throws {
        let start: Task<Void, Error> = try lock.withLock {
            guard !signingOut else { throw CancellationError() }
            if let started = syncStart { return started }
            guard !loginEnded else { throw MatrixCoreError.loginEnded }
            let task = Task { try await self.openSync(timeout: timeout) }
            syncStart = task
            return task
        }
        do {
            try await start.value
            if lock.withLock({ signingOut }) { throw CancellationError() }
        } catch {
            lock.withLock { if syncStart == start { syncStart = nil } }
            throw error
        }
    }

    private func openSync(timeout: TimeInterval) async throws {
        try Task.checkCancellation()
        let service: SyncService, keeper: SyncKeeper, state: RoomListState, connection: TaskHandle
        let kept = try lock.withLock {
            guard !loginEnded else { throw MatrixCoreError.loginEnded }
            return sync
        }
        if let kept {
            (service, keeper, state, connection) = kept
        } else {
            // The SDK counts unread messages from the events in each sync. Its one-event
            // default drops earlier messages when a short burst lands in the same batch.
            service = try await client.syncService().withRoomListTimelineLimit(limit: 3).finish()
            keeper = SyncKeeper()
            // Resume queued sends when the first answer arrives or connectivity returns.
            state = RoomListState { [weak self] in
                Task { await self?.startSendQueues() }
            }
            connection = service.roomListService().state(listener: state)
            lock.withLock { sync = (service, keeper, state, connection) }
            keeper.start(service)
        }
        do {
            if lock.withLock({ loginEnded }) { throw MatrixCoreError.loginEnded }
            if kept == nil {
                try Task.checkCancellation()
                try await watchSendQueue()
                try Task.checkCancellation()
                await service.start()
            }
            try await installSync(service, state: state, timeout: timeout)
        } catch {
            // Keep listening between waits. An answer during the retry delay must not be lost.
            if case MatrixCoreError.timedOut("the first sync") = error,
               lock.withLock({ !loginEnded && !signingOut }) { throw error }
            connection.cancel()
            await keeper.stop()
            await service.stop()
            lock.withLock { sync = nil }
            throw error
        }
    }

    /// The server ended this login: the chats stay as they were until a new sign-in.
    public var loginHasEnded: Bool { lock.withLock { loginEnded } }

    func checkLogin() throws {
        try lock.withLock {
            guard !signingOut else { throw CancellationError() }
            guard !loginEnded else { throw MatrixCoreError.loginEnded }
        }
    }

    /// The server ended this login: neither the keeper nor a later start may ask it again.
    func stopSync() async {
        let sync = lock.withLock {
            loginEnded = true
            sendQueueWatchStart?.cancel()
            backfillStart?.cancel()
            backfillStart = nil
            updateBridgeHealthPoller()
            return self.sync
        }
        outgoing.stop()
        search.stop()
        sync?.connection.cancel()
        stopSendQueueWatch()
        await previewNames.stop()
        await sync?.keeper.stop()
        await sync?.service.stop()
        // the list says so.
        notify(.rooms)
    }

    private func installSync(_ service: SyncService, state: RoomListState, timeout: TimeInterval) async throws {
        // the first answer brings the newest chats and all the account's own data. `running` waits for 80
        // more chats, and the sdk's search index holds the sync up for each one.
        try await poll(timeout: timeout, what: "the first sync") {
            // a login that ended before this launch never answers.
            if lock.withLock({ loginEnded }) { throw MatrixCoreError.loginEnded }
            return state.hasAnswered
        }
        var waits = lock.withLock { waitsForMoreChats }
        if !waits { waits = (try? await scopeSettings())?.needsUnsyncedData == true }
        if waits {
            try await poll(timeout: timeout, what: "the first sync") { state.current == .running }
        }
        try Task.checkCancellation()
        let order = RoomEntries { [weak self] in self?.notify(.rooms) }
        let list = try await service.roomListService().allRooms()
        let entries = list.entriesWithDynamicAdapters(pageSize: 1000, listener: order)
        // invites and spaces must notify too; rooms() keeps spaces out of the chat list.
        _ = entries.controller().setFilter(kind: .any(filters: [.joined, .invite]))
        // many of the first chats have no message time yet: without the order they would show shuffled.
        try await poll(timeout: timeout, what: "the first sync") { order.isKnown }
        // another device's archive, delete, name, reminder or bookmark changes no room: the list
        // and the bookmarks hear of it here.
        // seed before startSync returns: a label read cannot finish before the watch samples
        // its baseline and then miss a marker that the sdk delivered during that read.
        let initial = await AccountDataWatch.values(client)
        let listed = try list.loadingState(listener: IgnoredLoadingState()).state
        try lock.withLock {
            guard !signingOut else { throw CancellationError() }
            guard !loginEnded else { throw MatrixCoreError.loginEnded }
            roomEntries = entries
            roomOrder = order
            if case .loaded(let count) = listed { listedRooms = Int(count ?? 0) }
        }
        // the backfill pages back the chats it finds at its start: with the newest ones only, search would
        // miss the others until the next launch. It also slows the sync that brings them.
        lock.withLock {
            guard !loginEnded, !signingOut else { return }
            backfillStart = Task { [weak self] in
                let step = 0.2
                // counted in steps, so the time the app sleeps in the background is no time for the list.
                var waited = 0.0
                // the account is not held while this waits: the list may never run.
                while let settled = self?.hasListSettled(state, order, after: &waited, step: step), !settled {
                    do { try await Task.sleep(for: .seconds(step)) } catch { return }
                }
                self?.startBackfillOnceSettled()
            }
        }
        accountDataWatch.start(client, initial: initial) { [weak self] types in self?.accountDataChanged(types) }
        // another member's read receipt changes no room in the room list: the watch tells the list.
        receiptWatch.start(self) { [weak self] in self?.notify(.rooms) }
    }

    /// Whether the server's list is whole here and quiet, or a while has passed since its first pages: a list that
    /// never rests, or lacks a chat the server counts, must not hold search back for ever.
    private func hasListSettled(_ state: RoomListState, _ order: RoomEntries, after waited: inout Double, step: Double) -> Bool {
        // `running` comes with the second page; the later ones follow at once.
        waited = state.current == .running ? waited + step : 0
        return waited > listPatience || (waited > 0 && order.quietFor > .seconds(listQuiet) && !isLoading(client.rooms()))
    }

    private func startBackfillOnceSettled() {
        let starts = lock.withLock {
            // in one step with the look: none begins once the login has ended.
            guard !loginEnded, !signingOut, !Task.isCancelled else { return false }
            startSearchBackfill()
            return true
        }
        if starts { listHasSettled() }
    }

    var isListSettled: Bool { lock.withLock { listIsSettled } }
    func listHasSettled() {
        lock.withLock { listIsSettled = true }
        if previewNames.waits { notify(.rooms) }
    }

    func accountDataChanged(_ types: Set<String>) {
        if !types.isDisjoint(with: [LabelStore.type, LabelStore.markerType]) { labelStates.invalidate() }
        if types.contains(Bookmarks.type) { notify(.bookmarks) }
        if !types.subtracting([Bookmarks.type]).isEmpty { notify(.rooms) }
    }

    /// Whether rooms the server listed are still on their way to this device.
    func isLoading(_ known: [Room]) -> Bool { known.count < lock.withLock { listedRooms } }

    /// The room list service's order of the rooms (the most recent activity first), once synced.
    func rankedRoomIds() -> [String] { lock.withLock { roomOrder }?.ids() ?? [] }

    /// A room the client knows; a room created a moment ago appears once its sync has run.
    func room(_ roomId: String, timeout: TimeInterval) async throws -> Room {
        var found: Room?
        try await poll(timeout: timeout, what: "room \(roomId)") {
            found = try client.getRoom(roomId: roomId)
            return found != nil
        }
        guard let found else { throw MatrixCoreError.noRoom(roomId) }
        return found
    }

    func prepareTimelineQueues() async {
        try? await watchSendQueue()
        await enableInitialSendQueues()
    }

    /// Wake recoverable sends in place when the app comes forward or the connection returns.
    private func startSendQueues() async {
        await prepareTimelineQueues()
        lock.withLock {
            for room in Set(sendRetries.keys).union(restoredSends.keys) {
                if let target = try? client.getRoom(roomId: room) { enableSendQueue(target, in: room) }
            }
        }
    }

    private func enableInitialSendQueues() async {
        let start: Task<Void, Never>? = lock.withLock {
            guard !loginEnded, !signingOut, removingSends.isEmpty else { return nil }
            switch sendQueues {
            case .started, .untouched: return nil
            case .starting(let task): return task
            case .held:
                if !pendingSendRemovals.isEmpty {
                    // The SDK's global switch cannot exclude a room with a saved cancellation.
                    for room in pendingSendRemovals.keys { scheduleSendRemoval(in: room) }
                    if !startedUnblockedSendQueues {
                        startedUnblockedSendQueues = true
                        for room in client.rooms() where !backsOffSending(in: room.id()) { enableSendQueue(room, in: room.id()) }
                    }
                    return nil
                }
                if startedUnblockedSendQueues, sendRetries.values.contains(where: { $0.due > .now }) { return nil }
                let task = Task { [weak self, client] in
                    guard !Task.isCancelled else { return }
                    await client.enableAllSendQueues(enable: true)
                    if let self { self.lock.withLock { self.sendQueues = .started } }
                }
                sendQueues = .starting(task)
                return task
            }
        }
        await start?.value
    }

    /// Called with the account lock held.
    private func enableSendQueue(_ target: Room, in room: String) {
        guard !loginEnded, !signingOut, !removingSends.contains(room), pendingSendRemovals[room] == nil else { return }
        target.enableSendQueue(enable: true)
    }

    /// Called with the account lock held. A timer that expired during deletion is ready to run.
    private func backsOffSending(in room: String) -> Bool { sendRetries[room].map { $0.due > .now } == true }

    private func waitingToSend(in room: String) -> Set<String> {
        lock.withLock {
            var transactions = restoredSends[room] ?? []
            if let retry = sendRetries[room] { transactions.insert(retry.transaction) }
            return transactions
        }
    }

    /// Wait at most five seconds for the first subscription. The SDK can still
    /// deliver a useful watch after the queues have had to start without it.
    func watchSendQueue() async throws {
        let start: Task<Void, Error>? = lock.withLock {
            guard sendQueueWatch == nil, !loginEnded, !signingOut else { return nil }
            if let sendQueueWatchStart { return sendQueueWatchStart }
            let hold: Bool
            if case .untouched = sendQueues { hold = true } else { hold = false }
            if hold { sendQueues = .held }
            let (ready, signal) = AsyncThrowingStream<Void, Error>.makeStream()
            let task = Task { [weak self, client] in
                // Subscribing starts each room's queue before it listens.
                if hold { await client.enableAllSendQueues(enable: false) }
                try Task.checkCancellation()
                let observer = SendQueueObserver { [weak self] room, update in
                    self?.sendQueueUpdated(room, update: update)
                }
                Task { [weak self] in
                    do {
                        let watch = try await client.subscribeToSendQueueUpdates(listener: observer)
                        if self?.installSendQueueWatch(watch) != true { watch.cancel() }
                        signal.finish()
                    } catch {
                        await self?.releaseHeldQueues(failed: true)
                        signal.finish(throwing: error)
                    }
                }
                let timer = Task {
                    try await Task.sleep(for: .seconds(5))
                    signal.finish()
                }
                defer { timer.cancel() }
                for try await _ in ready {}
                try Task.checkCancellation()
                await self?.releaseHeldQueues(failed: false)
            }
            sendQueueWatchStart = task
            return task
        }
        try await start?.value
    }

    private func installSendQueueWatch(_ watch: TaskHandle) -> Bool {
        lock.withLock {
            sendQueueWatchStart = nil
            guard !loginEnded, !signingOut else { return false }
            sendQueueWatch = watch
            let startedGlobally: Bool
            if case .started = sendQueues { startedGlobally = true } else { startedGlobally = false }
            guard startedGlobally || startedUnblockedSendQueues else { return true }
            for room in restoredSends.keys where startedGlobally || !backsOffSending(in: room) {
                if let target = try? client.getRoom(roomId: room) { enableSendQueue(target, in: room) }
            }
            return true
        }
    }

    private func releaseHeldQueues(failed: Bool) async {
        let release = lock.withLock {
            if failed { sendQueueWatchStart = nil }
            guard sendQueueWatch == nil, case .held = sendQueues else { return false }
            return true
        }
        if release { await enableInitialSendQueues() }
    }

    private func stopSendQueueWatch() {
        let watch = lock.withLock {
            if case .starting(let task) = sendQueues { task.cancel() }
            for retry in sendRetries.values { retry.task.cancel() }
            sendRetries.removeAll()
            for retry in sendRemovalRetries.values { retry.cancel() }
            sendRemovalRetries.removeAll()
            defer { sendQueueWatch = nil }
            return sendQueueWatch
        }
        watch?.cancel()
    }

    private func sendQueueUpdated(_ room: String, update: RoomSendQueueUpdate) {
        outgoing.updated(room, update)
        lock.withLock {
            guard !loginEnded, !signingOut else { return }
            if case .sentEvent(let transaction, let eventId) = update { sentEvents.sent(transaction, eventId) }
            switch update {
            case .newLocalEvent(let transaction):
                if sendQueueWatch == nil { restoredSends[room, default: []].insert(transaction) }
            case .sendError(let transaction, _, true):
                let previous = sendRetries[room]
                previous?.task.cancel()
                // The SDK uses Retry-After during HTTP retries. Its queue update exposes
                // recoverability, but carries no structured retry time for the next round.
                let delay = if let previous, previous.transaction == transaction {
                    min(previous.delay * 2, .seconds(30))
                } else {
                    Duration.seconds(5)
                }
                let due = ContinuousClock.now + delay
                let task = Task { [weak self] in
                    do { try await Task.sleep(until: due, clock: ContinuousClock()) }
                    catch { return }
                    self?.resumeSendQueue(room, transaction: transaction)
                }
                sendRetries[room] = SendRetry(transaction: transaction, delay: delay, due: due, task: task)
            case .cancelledLocalEvent(let transaction), .sentEvent(let transaction, _), .sendError(let transaction, _, false):
                restoredSends[room]?.remove(transaction)
                if restoredSends[room]?.isEmpty == true { restoredSends[room] = nil }
                if sendRetries[room]?.transaction == transaction { sendRetries.removeValue(forKey: room)?.task.cancel() }
            default: break
            }
        }
    }

    // Re-enable the SDK queue in place. It keeps the request's position and transaction ID.
    private func resumeSendQueue(_ room: String, transaction: String) {
        lock.withLock {
            guard !Task.isCancelled, sendRetries[room]?.transaction == transaction else { return }
            if let target = try? client.getRoom(roomId: room), !target.isSendQueueEnabled() {
                enableSendQueue(target, in: room)
            }
        }
    }
}

/// The events of the last sends, by transaction. One that an edit looks for is not counted, and stays.
struct SentEvents {
    static let limit = 1000
    private var events: [String: String] = [:]
    /// How many looks for each transaction are under way.
    private var sought: [String: Int] = [:]
    /// The transactions that may go, oldest first.
    private var order: [String] = []

    subscript(_ transaction: String) -> String? { events[transaction] }

    mutating func sent(_ transaction: String, _ eventId: String) {
        let isNew = events.updateValue(eventId, forKey: transaction) == nil
        if isNew, sought[transaction] == nil { expire(after: transaction) }
    }

    mutating func seek(_ transaction: String) {
        sought[transaction, default: 0] += 1
        if sought[transaction] == 1 { order.removeAll { $0 == transaction } }
    }

    /// A look ended, whatever it found. The edit can ask again, so after its last look this one goes last.
    mutating func stopSeeking(_ transaction: String) {
        guard let looks = sought[transaction] else { return }
        sought[transaction] = looks > 1 ? looks - 1 : nil
        if looks == 1, events[transaction] != nil { expire(after: transaction) }
    }

    private mutating func expire(after transaction: String) {
        order.append(transaction)
        if order.count > Self.limit { events[order.removeFirst()] = nil }
    }
}

private final class SendQueueObserver: SendQueueRoomUpdateListener {
    private let update: @Sendable (String, RoomSendQueueUpdate) -> Void

    init(_ update: @escaping @Sendable (String, RoomSendQueueUpdate) -> Void) { self.update = update }

    func onUpdate(roomId: String, update: RoomSendQueueUpdate) { self.update(roomId, update) }
}

/// The SDK replays every queued transaction to the listener before returning its subscription.
private final class PendingSendSnapshot: SendQueueListener, @unchecked Sendable {
    private let transaction: String
    private let lock = NSLock()
    private var found = false

    init(_ transaction: String) { self.transaction = transaction }
    var containsTransaction: Bool { lock.withLock { found } }

    func onUpdate(update: RoomSendQueueUpdate) {
        if case .newLocalEvent(let id) = update, id == transaction { lock.withLock { found = true } }
    }
}

private func poll(timeout: TimeInterval, what: String, _ done: () async throws -> Bool) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while try await !done() {
        if Date() > deadline { throw MatrixCoreError.timedOut(what) }
        try await Task.sleep(nanoseconds: 100_000_000)
    }
}

/// The count of the server's rooms is read once, at the start of the sync.
private final class IgnoredLoadingState: RoomListLoadingStateListener {
    func onUpdate(state: RoomListLoadingState) {}
}

/// The room list's state, and when the server answers: at the start, and again after an error. The sync
/// service's own state says it runs at each start, also one the server never answers.
private final class RoomListState: RoomListServiceStateListener, @unchecked Sendable {
    private let answered: @Sendable () -> Void
    private let lock = NSLock()
    private var state: RoomListServiceState = .initial

    init(_ answered: @escaping @Sendable () -> Void) { self.answered = answered }

    var current: RoomListServiceState { lock.withLock { state } }
    var hasAnswered: Bool { Self.isAnswer(current) }

    func onUpdate(state: RoomListServiceState) {
        let returned = lock.withLock {
            defer { self.state = state }
            return Self.isAnswer(state) && !Self.isAnswer(self.state)
        }
        if returned { answered() }
    }

    private static func isAnswer(_ state: RoomListServiceState) -> Bool {
        switch state {
        case .settingUp, .recovering, .running: return true
        case .initial, .error, .terminated: return false
        }
    }
}

/// Tells when the server no longer knows this login (another device or the server signed it out).
private final class LoginEnded: ClientDelegate, Sendable {
    private let ended: @Sendable () -> Void

    init(_ ended: @escaping @Sendable () -> Void) { self.ended = ended }

    func didReceiveAuthError(isSoftLogout: Bool) { ended() }
    func onBackgroundTaskErrorReport(taskName: String, error: BackgroundTaskFailureReason) {}
}

/// The room list in the room list service's order, kept current by applying its diffs.
/// Any change (its order, a room's name or last message) is a change for the app.
final class RoomEntries: RoomListEntriesListener, @unchecked Sendable {
    private let changed: @Sendable () -> Void
    private let lock = NSLock()
    private var rooms: [String] = []
    private var known = false
    private var lastChange = ContinuousClock.now

    init(_ changed: @escaping @Sendable () -> Void) { self.changed = changed }

    func ids() -> [String] { lock.withLock { rooms } }
    /// The list service told the order, of no rooms too.
    var isKnown: Bool { lock.withLock { known } }
    /// How long ago the list last changed.
    var quietFor: Duration { lock.withLock { ContinuousClock.now - lastChange } }

    func onUpdate(roomEntriesUpdate: [RoomListEntriesUpdate]) {
        lock.withLock {
            known = true
            lastChange = .now
            for update in roomEntriesUpdate {
                switch update {
                case .append(let values): rooms += values.map { $0.id() }
                case .clear: rooms = []
                case .pushFront(let value): rooms.insert(value.id(), at: 0)
                case .pushBack(let value): rooms.append(value.id())
                case .popFront: if !rooms.isEmpty { rooms.removeFirst() }
                case .popBack: if !rooms.isEmpty { rooms.removeLast() }
                case .insert(let index, let value): rooms.insert(value.id(), at: min(Int(index), rooms.count))
                case .set(let index, let value): if Int(index) < rooms.count { rooms[Int(index)] = value.id() }
                case .remove(let index): if Int(index) < rooms.count { rooms.remove(at: Int(index)) }
                case .truncate(let length): rooms = Array(rooms.prefix(Int(length)))
                case .reset(let values): rooms = values.map { $0.id() }
                }
            }
        }
        changed()
    }
}

/// An open chat's timeline and its listener; closing it stops the listener.
final class LiveTimeline: @unchecked Sendable {
    let timeline: Timeline
    let items: TimelineItems
    private let handle: TaskHandle
    /// The watch on the room's delivery reports (Deliveries.swift), which lives as long as the timeline.
    var statusHandle: TaskHandle?
    private let lock = NSLock()
    /// The oldest message the chat shows; older ones are loaded but not shown yet.
    private var firstShown: String?
    private var window = MessageWindow.Cursor()
    private var latestGeneration = 0

    func showLatest() -> Bool {
        lock.withLock {
            latestGeneration += 1
            guard !window.atEnd else { return false }
            window = MessageWindow.Cursor()
            return true
        }
    }

    /// The items' reset count when a page back reached the room's first event: a reset since (a
    /// sync with a gap leaves only the newest events) makes the start unknown again.
    private var startAtReset: Int?
    private var reachedStart: Bool { lock.withLock { startAtReset } == items.resetCount }
    /// The read receipt's event the chat paged back to for its "New" line (`pageBackOnce`).
    private var pagedToReceipt: String?
    /// That page back, for the callers that ask while it runs.
    private var receiptPage: Task<Bool, Error>?
    /// The opening's page back to a full first screen, while it runs (`startFill`).
    private var fill: Task<Void, Never>?
    /// The items' reset count when a fill last ended without error: a reset since fills again.
    private var filledAtReset: Int?
    /// A screen already full without paging. A larger request or a reset needs another count.
    private var fullAt: (resets: Int, count: Int)?
    /// The items' reset count when a fill last failed: skips its own settling-clear refresh, then retries.
    private var fillFailedAtReset: Int?

    init(timeline: Timeline, items: TimelineItems, handle: TaskHandle) {
        self.timeline = timeline
        self.items = items
        self.handle = handle
    }

    /// The messages from the first one shown to the newest; the last `limit` if that one
    /// is gone (the timeline was reset).
    func shown(limit: Int) -> [Message] {
        fetchQuoted()
        let rows = lock.withLock { shown(items.rows().all, limit: limit) }
        return rows.compactMap(\.message)
    }

    /// Whether `shown(limit:)` has the message, without making the messages.
    func shows(_ eventId: String, limit: Int) -> Bool {
        fetchQuoted()
        return lock.withLock { shown(items.rows().all, limit: limit) }.contains { $0.eventId == eventId }
    }

    func page(limit: Int, windowed: Bool = false) -> (messages: [Message], atStart: Bool, atEnd: Bool) {
        fetchQuoted()
        // the window is chosen first: a row outside it makes no message.
        let page = lock.withLock { () -> (messages: [ChatRow], atStart: Bool, atEnd: Bool) in
            let rows = items.rows(), all = rows.all
            let shown = shown(all, limit: limit), atStart = atStart(rows, all)
            guard windowed else { return (shown, atStart, true) }
            return window.page(shown, atStart: atStart)
        }
        return (page.messages.compactMap(\.message), page.atStart, page.atEnd)
    }

    // Called with the live timeline locked.
    private func shown(_ all: [ChatRow], limit: Int) -> [ChatRow] {
        let first = firstShown
        guard let first, let start = all.firstIndex(where: { $0.windowId == first }) else { return Array(all.suffix(limit)) }
        return Array(all[start...])
    }

    /// The timeline loads the message a reply answers only when asked; its details then
    /// arrive as a change. Each is asked for once.
    private var askedForDetails: Set<String> = []

    private func fetchQuoted() {
        let missing = items.missingQuotes()
        let asks = lock.withLock { () -> [String] in
            let new = missing.filter { !askedForDetails.contains($0) }
            askedForDetails.formUnion(new)
            return new
        }
        for eventId in asks { Task { try? await timeline.fetchDetailsForEvent(eventId: eventId) } }
    }

    /// True once the chat shows its first message, or the first after its delete.
    var atStart: Bool {
        lock.withLock {
            let rows = items.rows()
            return atStart(rows, rows.all)
        }
    }

    private func atStart(_ rows: ChatRows, _ all: [ChatRow]) -> Bool {
        guard startAtReset == rows.resets || rows.reachesCut else { return false }
        // The first one shown can be from before the delete, which hides it.
        let hidden = rows.reachesCut && !all.contains { $0.windowId == firstShown }
        return all.isEmpty || all.first?.windowId == firstShown || hidden
    }

    func show(last count: Int) {
        let first = items.rows().all.suffix(count).first?.windowId
        lock.withLock { firstShown = first }
    }

    /// True while the opening still pages back to a full first screen.
    var isFilling: Bool { lock.withLock { fill != nil } }

    /// Pages back, behind the opened chat, until it shows its last `count` messages (or the room's
    /// first); `done` runs even offline, so `settling` clears. Other page-backs wait for it.
    func startFill(to count: Int, done: @escaping @Sendable () -> Void) {
        lock.withLock {
            let resets = items.resetCount
            guard startAtReset != resets, fill == nil, filledAtReset != resets else { return }
            if let fullAt, fullAt.resets == resets, fullAt.count >= count { return }
            let rows = shown(items.rows().all, limit: count), missing = count - rows.count
            guard missing > 0 else {
                // a reset can take the first one shown away: older ones load from the one shown now.
                firstShown = rows.first?.windowId
                fullAt = (resets, count)
                return
            }
            guard !items.reachesCut else { return }
            if fillFailedAtReset == items.resetCount { fillFailedAtReset = nil; return }
            fill = Task { [weak self] in
                guard let self else { return }
                let resets = self.items.resetCount
                let failed: Bool
                do {
                    try await self.pageBack(until: missing, quiet: 0.15)
                    failed = false
                } catch {
                    failed = true
                }
                self.widen(toLast: count)
                self.lock.withLock {
                    self.fill = nil
                    if failed { self.fillFailedAtReset = resets }
                    else { self.filledAtReset = resets; self.fillFailedAtReset = nil }
                }
                // Always notify when a fill ends (including offline, failure, or reaching the start
                // with no new message) so `settling` clears without looping.
                done()
            }
        }
    }

    /// Waits for the opening's fill, if it runs.
    func waitForFill() async {
        if let running = lock.withLock({ fill }) { await running.value }
    }

    /// Shows the last `count` messages, unless the chat already shows more (older ones it loaded).
    private func widen(toLast count: Int) {
        lock.withLock {
            // read under the lock, as in `showLoaded`: an older view of them can lack the first one shown.
            let all = items.rows().all
            guard let target = all.suffix(count).first?.windowId else { return }
            guard let first = firstShown, let shownAt = all.firstIndex(where: { $0.windowId == first }),
                  let targetAt = all.firstIndex(where: { $0.windowId == target }) else { firstShown = target; return }
            if targetAt < shownAt { firstShown = target }
        }
    }

    /// Pages back until the timeline holds at least `count` messages before the first one
    /// shown (all of them when none is shown yet), or the room's start; at most 5 pages,
    /// since a page holds state events too (joins, names).
    /// `quiet`: how long the timeline's diffs must stop before it counts again (the opening's
    /// fill and first page use a short one).
    func pageBack(until count: Int, quiet: TimeInterval = 0.5) async throws {
        // a page is 50 events, at most 20 pages (1,000 events): a room whose newest events are
        // mostly ones the chat does not show (a bridge's members joining or renamed) needs many
        // pages for a few messages; before, 100 events of them opened the chat empty, and an
        // empty chat has no list to ask for more.
        for _ in 0..<20 {
            // the timeline delivers its diffs on the sdk's own task; wait until they stop arriving.
            await items.settle(quiet: quiet)
            if reachedStart || items.reachesCut || olderThanShown() >= count { return }
            let resets = items.resetCount
            let start = try await timeline.paginateBackwards(numEvents: 50)
            lock.withLock { startAtReset = start ? resets : nil }
        }
        await items.settle(quiet: quiet)
    }

    /// Pages back until the timeline holds the event `eventId`, at most `limit` events or to the
    /// room's start, then shows from `context` messages before it (never fewer than it shows).
    /// The message's id, or nil when it is not that far back.
    func show(event eventId: String, context: Int, limit: Int) async throws -> String? {
        guard !eventId.isEmpty else { return nil }
        let generation = lock.withLock { latestGeneration }
        await waitForFill()
        var paged = 0
        while !items.containsEvent(eventId) {
            if reachedStart || items.reachesCut || paged >= limit {
                // the last page's diffs may still be on their way.
                await items.settle()
                break
            }
            try Task.checkCancellation()
            let resets = items.resetCount
            let count = min(50, limit - paged)
            let start = try await timeline.paginateBackwards(numEvents: UInt16(count))
            paged += count
            lock.withLock { startAtReset = start ? resets : nil }
            await items.settle(quiet: 0.15, limit: 2)
        }
        try Task.checkCancellation()
        return lock.withLock {
            guard generation == latestGeneration else { return nil }
            let all = items.rows().all
            let before = firstShown
            let rows = all.map { ($0.windowId, $0.eventId) }
            guard let id = revealEvent(eventId, in: rows, context: context, firstShown: &firstShown) else { return nil }
            guard let target = all.firstIndex(where: { $0.windowId == id }) else { firstShown = before; return nil }
            window.jump(all, target: target, context: context)
            if let first = window.first, let start = all.firstIndex(where: { $0.windowId == first }),
               start < (all.firstIndex { $0.windowId == firstShown } ?? all.count) {
                firstShown = first
            }
            return eventId
        }
    }

    /// `show(event:)` for the read receipt's message, once per receipt: a chat whose receipt is
    /// further back than `limit` events does not page again at each ask. An ask while it runs
    /// waits for it. False when another ask did it, or the message is not that far back.
    func pageBackOnce(toEvent eventId: String, context: Int, limit: Int) async throws -> Bool {
        let (page, first) = lock.withLock { () -> (Task<Bool, Error>?, Bool) in
            guard window.atEnd else { return (nil, false) }
            if pagedToReceipt == eventId { return (receiptPage, false) }
            pagedToReceipt = eventId
            receiptPage = Task { try await self.show(event: eventId, context: context, limit: limit) != nil }
            return (receiptPage, true)
        }
        let found = try await page?.value ?? false
        return first && found
    }

    /// Shows `count` older messages: at once when the timeline holds that many, else after a page back.
    func showOlder(_ count: Int) async throws {
        let generation = lock.withLock { latestGeneration }
        if showLoaded(count, generation: generation) { return }
        await waitForFill()
        try await pageBack(until: count)
        showLoaded(count, generation: generation, orFewer: true)
    }

    /// Shows `count` older messages the timeline holds; false, showing none, if fewer and not `orFewer`.
    /// Reads under the lock, so no call moves the first shown message from an older view.
    @discardableResult
    private func showLoaded(_ count: Int, generation: Int, orFewer: Bool = false) -> Bool {
        lock.withLock {
            guard generation == latestGeneration else { return true }
            let all = items.rows().all
            let shown = firstShown == nil ? all.count : all.firstIndex { $0.windowId == firstShown } ?? 0
            let top = window.first.flatMap { id in all.firstIndex { $0.windowId == id } } ?? shown
            guard orFewer || top >= count else { return false }
            window.older(all, before: top, count: count)
            if let start = all.firstIndex(where: { $0.windowId == window.first }), start < shown {
                firstShown = all[start].windowId
            }
            return true
        }
    }

    /// Slides the window `count` messages toward the newest; at the newest it is live again.
    func showNewer(_ count: Int) {
        lock.withLock {
            // the rows `page` slides over, so the window never starts before them.
            let all = items.rows().all
            window.newer(shown(all, limit: all.count), count: count)
        }
    }

    /// How many loaded messages come before the first one shown.
    private func olderThanShown() -> Int {
        let all = items.rows().all, first = lock.withLock { firstShown }
        guard let first else { return all.count }
        return all.firstIndex(where: { $0.windowId == first }) ?? 0
    }

    deinit {
        handle.cancel()
        statusHandle?.cancel()
    }
}

/// A timeline's items, kept current by applying the sdk's diffs in order.
final class TimelineItems: TimelineListener, @unchecked Sendable {
    var waitingToSend: @Sendable () -> Set<String> = { [] }
    /// This account's user id: its reactions are marked as its own.
    private let me: String
    /// Names that a quote or a read receipt needs and its event does not carry (ChatDetails.swift).
    let names = MemberNames()
    /// The account's delivered messages, for a chat's own timeline; nil for a page's.
    var deliveries: Deliveries?
    /// The room's bridge service members, which never count as readers; set once, as the chat opens.
    var serviceMembers: Set<String> = []
    var channelSenders: () -> Set<String> = { [] }
    /// Withdraws a change to a message that the server refused for good (`refusedChanges`); set once, as the chat opens.
    var onRefused: (@Sendable (EventOrTransactionId, SendTarget) -> Void)?
    private let lock = NSLock()
    private var refused: [(EventOrTransactionId, SendTarget)] = []
    private var items: [LoadedItem] = []
    /// The time of the chat's newest message when it was deleted (`ChatMarks.cleared`): messages
    /// up to it do not show. 0 for none.
    private var cut: UInt64 = 0
    private var lastUpdate = ContinuousClock.now
    private var changed: (@Sendable () -> Void)?
    /// How many times the sdk cleared or reset the items: a sync with a gap can reset a timeline
    /// to its newest events, after which a page back is needed again.
    private var resets = 0
    private var echoes = SendEchoes()
    private let textSends = SendGate()
    private let voiceSends = SendGate()

    // serialize local enqueue and echo identification within each kind, never server delivery.
    func enqueue(_ kind: SendEchoes.Kind, body: String, presentationId: String, send: () async throws -> Void) async throws -> String? {
        let gate = kind == .text ? textSends : voiceSends
        await gate.acquire()
        let reservation = lock.withLock { echoes.reserve(kind, body: body, presentationId: presentationId) }
        do {
            try await send()
        } catch {
            lock.withLock { echoes.cancel(reservation) }
            await gate.release()
            throw error
        }
        // even a late echo owns its slot; a timeout must not give it to the next send.
        let deadline = ContinuousClock.now + .seconds(1)
        while lock.withLock({ reservation.itemId == nil }) && !Task.isCancelled && ContinuousClock.now < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        await gate.release()
        return lock.withLock { reservation.itemId.map { echoes.presentationId(item: $0, event: "") } }
    }

    init(me: String) { self.me = me }

    /// The transaction of a message this device sent, by its id in the chat; "" for none.
    func transaction(of messageId: String) -> String { lock.withLock { echoes.transactionId(presentationId: messageId) } }

    var resetCount: Int { lock.withLock { resets } }

    /// Called after each batch of diffs, from the sdk's task.
    var onChange: (@Sendable () -> Void)? {
        get { lock.withLock { changed } }
        set { lock.withLock { changed = newValue } }
    }

    func onUpdate(diff: [TimelineDiff]) {
        let (changed, refused) = lock.withLock {
            for d in diff { apply(d) }
            lastUpdate = ContinuousClock.now
            defer { self.refused = [] }
            return (self.changed, self.refused)
        }
        changed?()
        for (item, change) in refused { onRefused?(item, change) }
    }

    private func apply(_ d: TimelineDiff) {
        var values = d.values.map(load)
        switch d {
        case .append: items += values
        case .clear:
            items = []
            resets += 1
        case .pushFront: items.insert(values.removeFirst(), at: 0)
        case .pushBack: items += values
        case .popFront: if !items.isEmpty { items.removeFirst() }
        case .popBack: if !items.isEmpty { items.removeLast() }
        case .insert(let index, _): items.insert(values.removeFirst(), at: Int(index))
        case .set(let index, _): items[Int(index)] = values.removeFirst()
        case .remove(let index):
            // the sdk clears a timeline that holds an unsent message row by row, to keep that message.
            if items.remove(at: Int(index)).event?.isRemote == true, !items.contains(where: { $0.event?.isRemote == true }) {
                resets += 1
            }
        case .truncate(let length): items = Array(items.prefix(Int(length)))
        case .reset:
            items = values
            resets += 1
        }
    }

    /// Waits until no diff has arrived for `quiet` seconds, counted from the call at the
    /// earliest (the diffs of a call that just returned may still be on their way), at most
    /// `limit` seconds.
    func settle(quiet: TimeInterval = 0.5, limit: TimeInterval = 5) async {
        let clock = ContinuousClock()
        let start = clock.now
        let deadline = start + .seconds(limit)
        let quietPeriod = Duration.seconds(quiet)
        while !Task.isCancelled {
            let now = clock.now
            let wake = lock.withLock { min(max(lastUpdate, start) + quietPeriod, deadline) }
            if now >= wake { return }
            try? await clock.sleep(until: wake, tolerance: .zero)
        }
    }

    var since: UInt64 {
        get { lock.withLock { cut } }
        set { lock.withLock { cut = newValue } }
    }

    // the inbox needs only the last visible message, without receipt or presentation metadata.
    func newestForPreview() -> Message? {
        lock.withLock {
            for item in items.reversed() {
                guard let loaded = item.event, loaded.isMessage, loaded.timestamp > cut, let event = item.item.asEvent(),
                      var message = Message(event, id: echoes.messageId(item), me: me, name: names.name) else { continue }
                message.isDelivered = deliveries?.delivered(message) == true
                return message
            }
            return nil
        }
    }

    func messages() -> [Message] { rows().all.compactMap(\.message) }

    /// The time of the newest message the chat shows, 0 for none.
    func newestTime() -> UInt64 {
        lock.withLock { items.compactMap(\.event).filter { $0.isMessage && $0.timestamp > cut }.map(\.timestamp).max() ?? 0 }
    }

    /// The ids of the messages the chat shows that are sending or failed to send, oldest first.
    func unsent() -> [String] {
        lock.withLock { items.filter { $0.event.map { $0.isUnsent && $0.timestamp > cut } ?? false }.map(echoes.messageId) }
    }

    /// The chat's messages as they are now, each made when it is asked for (TimelineRows.swift).
    /// Making one holds no lock, so the sdk's diffs do not wait for it.
    func rows() -> ChatRows {
        let waiting = waitingToSend()
        return lock.withLock {
            ChatRows(items, names: names, context: .init(me: me, waitingToSend: waiting, deliveries: deliveries, serviceMembers: serviceMembers,
                                                         channelSenders: channelSenders(), echoes: echoes, cut: cut, resets: resets))
        }
    }

    /// The timeline holds an event from before the chat's delete: nothing older shows.
    var reachesCut: Bool {
        lock.withLock { reachesCutLocked }
    }

    private var reachesCutLocked: Bool {
        cut > 0 && items.contains { ($0.event?.timestamp ?? .max) <= cut }
    }

    /// Reads the items as they are now.
    func read<T>(_ body: ([TimelineItem], _ me: String) -> T) -> T {
        let items = lock.withLock { self.items }
        return body(items.map(\.item), me)
    }

    /// Reads what is known of the items as they are now, with no event read from the sdk again.
    func readLoaded<T>(_ body: ([LoadedItem]) -> T) -> T { body(lock.withLock { items }) }

    /// The first unread message (`firstUnreadItem`).
    func firstUnread(after receipt: UserReceipt?) -> String? { readLoaded { firstUnreadItem($0, me: me, receipt: receipt) } }

    /// Whether the loaded items go back to something read: the receipt's event (or one before its time,
    /// when that is a reaction), or this account's own message.
    func reaches(_ receipt: UserReceipt) -> Bool {
        readLoaded { $0.contains { item in
            item.isEvent(receipt.eventId) || item.event.map { event in
                event.timestamp <= (receipt.receipt.timestamp ?? 0) || (event.sender == me && event.canBeUnread)
            } ?? false
        } }
    }

    /// The event ids of replies whose quoted message is not loaded: the sdk loads a quote when
    /// asked with the reply's own id, and only for a reply the server has. A reply read back
    /// from the store can stay pending with nothing loading it, so pending counts.
    func missingQuotes() -> [String] {
        readLoaded { $0.compactMap { item in
            guard let event = item.event, event.missesQuote, !event.eventId.isEmpty else { return nil }
            return event.eventId
        } }
    }

    /// A photo's or a sticker's picture, its sender's thumbnail of it (nil for none), and its names.
    func image(of messageId: String) -> (MediaSource, MediaSource?, MessageImage)? {
        lock.withLock {
            guard let event = item(of: messageId)?.item.asEvent(),
                  case .msgLike(let like) = event.content else { return nil }
            switch like.kind {
            case .message(let message):
                guard case .image(let content) = message.msgType else { return nil }
                return (content.source, content.info?.thumbnailSource, MessageImage(content))
            case .sticker(_, let info, let source):
                return (source, nil, MessageImage(sticker: info, source: source))
            default:
                return nil
            }
        }
    }

    func eventOrTransactionId(of messageId: String) -> EventOrTransactionId? {
        lock.withLock {
            let found = item(of: messageId) ?? echoes.presentationId(transaction: messageId).flatMap { item(of: $0) }
            return found?.item.asEvent()?.eventOrTransactionId
        }
    }

    func event(of messageId: String) -> EventTimelineItem? {
        lock.withLock { item(of: messageId)?.item.asEvent() }
    }

    /// The first edit the server refused for good and the person has not been told of yet. The send queue
    /// keeps it, also over a relaunch, until `MatrixAccount.withdrawEdit`.
    var refusedEdit: RefusedEdit? {
        lock.withLock {
            // only a message the server has can have one, so it is named by its event.
            items.lazy.compactMap { item in item.event.flatMap { event in event.refusedEdit.map { RefusedEdit(messageId: event.eventId, text: $0) } } }.first
        }
    }

    /// The item a `Message.id` names, also one it had before it was sent. A row's number names none; only the
    /// info page's own timeline is asked by its rows' ids (`MediaTimeline.prefix`). Called with the lock held.
    private func item(of messageId: String) -> LoadedItem? {
        guard !messageId.isEmpty else { return nil }
        return items.first {
            $0.isEvent(messageId) || echoes.presentationId($0) == messageId || ($0.id == messageId && messageId.hasPrefix(MediaTimeline.prefix))
        }
    }

    /// Reads an arriving item's event once. Called with the lock held.
    private func load(_ item: TimelineItem) -> LoadedItem {
        let event = item.asEvent(), loaded = LoadedItem(item, event: event)
        if let event {
            remember(event, id: loaded.id)
            // a refused edit waits to be told: its text is kept nowhere else (`refusedEdit`).
            refused += event.refusedChanges.filter { $0 != .edit || loaded.event?.refusedEdit == nil }
                .map { (event.eventOrTransactionId, $0) }
        }
        return loaded
    }

    static func echoKind(_ type: MessageType) -> SendEchoes.Kind? {
        switch type {
        case .text: return .text
        case .audio(let audio) where audio.voice != nil: return .voice
        default: return nil
        }
    }

    private func remember(_ event: EventTimelineItem, id: String) {
        if case .eventId(let eventId) = event.eventOrTransactionId {
            echoes.recordEvent(item: id, event: eventId)
        } else if !event.isRemote, event.isOwn,
                  case .transactionId(let transaction) = event.eventOrTransactionId {
            var kind: SendEchoes.Kind?, body = ""
            if case .msgLike(let like) = event.content, case .message(let message) = like.kind {
                (kind, body) = (Self.echoKind(message.msgType), message.body)
            }
            echoes.recordLocal(kind, body: body, item: id, transaction: transaction)
        }
    }

    /// The event a reply answers: `replyTo` is a message's id in this chat, or an event id ("$…")
    /// as a stored draft keeps one. Nil for none, and for a message the server does not have yet.
    func replyEventId(_ replyTo: String?) -> String? {
        guard let replyTo, !replyTo.isEmpty else { return nil }
        if replyTo.hasPrefix("$") { return replyTo }
        guard case .eventId(let eventId)? = eventOrTransactionId(of: replyTo) else { return nil }
        return eventId
    }

    /// What a reply bar shows of the message with this event id, if the chat holds it.
    func draftReply(eventId: String) -> DraftReply? {
        lock.withLock {
            for item in items {
                guard item.isEvent(eventId), let event = item.item.asEvent() else { continue }
                guard let body = preview(event.content) else { return nil }
                return DraftReply(messageId: eventId, senderName: displayName(event.sender, event.senderProfile),
                                  body: body, isOwn: event.sender == me)
            }
            return nil
        }
    }
}

extension EventTimelineItem {
    /// This account's edits, deletions and reactions the server refused for good. Each stays unseen in the
    /// send queue, holding every later message until it is withdrawn.
    var refusedChanges: [SendTarget] {
        func refused(_ state: EventSendState?) -> Bool {
            if case .sendingFailed(_, isRecoverable: false)? = state { return true }
            return false
        }
        return (refused(editSendState) ? [.edit] : []) + (refused(redactionSendState) ? [.redaction] : [])
            + reactions.filter { $0.senders.contains { refused($0.sendState) } }.map { .reaction(key: $0.key) }
    }
}

extension TimelineDiff {
    /// The items this diff brings into the timeline.
    var values: [TimelineItem] {
        switch self {
        case .append(let values), .reset(let values): return values
        case .pushFront(let value), .pushBack(let value), .insert(_, let value), .set(_, let value): return [value]
        case .clear, .popFront, .popBack, .remove, .truncate: return []
        }
    }
}

extension SignInError {
    init(_ error: Error) {
        switch error {
        case ClientBuildError.InvalidServerName, ClientBuildError.ServerUnreachable,
             ClientBuildError.WellKnownLookupFailed, ClientBuildError.WellKnownDeserializationError:
            self = .serverNotFound
        case ClientBuildError.SlidingSyncVersion:
            self = .serverNotSupported
        case ClientError.MatrixApi(.forbidden, _, _, _):
            self = .wrongPassword
        case ClientError.MatrixApi(.limitExceeded, _, _, _):
            self = .rateLimited
        default:
            self = .other(String(describing: error))
        }
    }
}

extension RoomSummary {
    mutating func fillPreviewSender(sender: String, memberName: String?) {
        if let memberName, !memberName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lastSenderName = memberName
        } else {
            lastSenderName = sender
        }
    }

    mutating func fillLast(timestamp: Timestamp, sender: String, isOwn: Bool, profile: ProfileDetails, content: TimelineItemContent) {
        lastTimestamp = timestamp
        guard let preview = preview(content) else { return }
        // the latest event already carries the sender's profile: its picture costs no request.
        var picture = ""
        if case .ready(_, _, let avatarUrl?, _, _) = profile { picture = avatarUrl }
        showLast(message: preview, kind: previewKind(for: content), senderName: displayName(sender, profile),
                 senderPicture: picture, isOwn: isOwn)
    }
}

/// What a newest message is, for the icon before its line (`RoomSummary.lastKind`): "" for text and
/// for an event that shows no kind. It follows `preview(_:)`.
func previewKind(for content: TimelineItemContent) -> String {
    guard case .msgLike(let like) = content else { return "" }
    switch like.kind {
    case .message(let message): return previewKind(for: message.msgType)
    case .sticker: return "sticker"
    case .poll: return "poll"
    case .liveLocation: return "location"
    case .redacted, .unableToDecrypt, .other: return ""
    }
}

/// What a message of this type is; "" for text.
func previewKind(for type: MessageType) -> String {
    switch type {
    case .image, .gallery: return "photo"
    case .video: return "video"
    case .audio(let content): return content.voice == nil ? "audio" : "voice"
    case .file: return "file"
    case .location: return "location"
    default: return ""
    }
}

/// One line for a message: its text, or what it is when it has none ("Photo"). Nil for an
/// event that is no message (a join, a new name).
private func preview(_ content: TimelineItemContent) -> String? {
    guard case .msgLike(let like) = content else { return nil }
    switch like.kind {
    case .message(let message): return preview(message.msgType, body: message.body)
    case .sticker: return "Sticker"
    case .poll(let question, _, _, _, _, _, _): return question
    case .redacted: return "Message deleted"
    case .unableToDecrypt: return "Encrypted message"
    case .liveLocation: return "Live location"
    case .other: return "Message"
    }
}

/// One line for a message of this type: what it is ("Photo"), or `body` for text.
private func preview(_ type: MessageType, body: String) -> String {
    switch type {
    case .image: return "Photo"
    case .gallery: return "Photos"
    case .video: return "Video"
    case .audio(let content): return content.voice == nil ? "Audio" : "Voice message"
    case .file: return "File"
    case .location: return "Location"
    // a text's words from its html body, as the bubble shows them.
    default: return FormattedText.words(type) ?? body
    }
}

/// One line for a message fetched by its event id, which comes with no body of its own.
func preview(_ type: MessageType) -> String {
    switch type {
    case .text(let content): return FormattedText.plain(content.body, content.formatted)
    case .notice(let content): return FormattedText.plain(content.body, content.formatted)
    case .emote(let content): return FormattedText.plain(content.body, content.formatted)
    case .other(_, let body): return body
    default: return preview(type, body: "Message")
    }
}

/// A sender's display name, or their id until their profile loads.
private func displayName(_ sender: String, _ profile: ProfileDetails) -> String {
    if case .ready(let displayName, _, _, _, _) = profile, let displayName, !displayName.isEmpty { return displayName }
    return sender
}

extension Message {
    /// `name`: the name of a quoted message's sender, when the quote carries none; nil while it is not known.
    init?(_ event: EventTimelineItem, id: String, me: String, name: (String) -> String?) {
        self.init(contentOf: event, id: id, me: me, memberName: name)
        if case .eventId(let eventId) = event.eventOrTransactionId { self.eventId = eventId }
    }

    private init?(contentOf event: EventTimelineItem, id: String, me: String, memberName: (String) -> String?) {
        guard case .msgLike(let content) = event.content else { return nil }
        let name = displayName(event.sender, event.senderProfile)
        var picture = ""
        if case .ready(_, _, let avatarUrl?, _, _) = event.senderProfile { picture = avatarUrl }
        if case .unableToDecrypt = content.kind {
            self.init(id: id, sender: event.sender, senderName: name, body: "", timestamp: event.timestamp,
                      isOwn: event.isOwn, sendState: .sent, image: nil, waitingForKey: true, senderPicture: picture)
            return
        }
        if case .redacted = content.kind {
            self.init(deleted: event, id: id, senderName: name, senderPicture: picture)
            return
        }
        let reactions = event.reactions.map { reaction in
            MessageReaction(key: reaction.key, count: reaction.senders.count, isMine: reaction.senders.contains { $0.senderId == me })
        }
        if case .sticker(_, let info, let source) = content.kind {
            self.init(id: id, sender: event.sender, senderName: name, body: "", timestamp: event.timestamp,
                      isOwn: event.isOwn, sendState: .sent, image: MessageImage(sticker: info, source: source),
                      reply: content.inReplyTo.map { QuotedMessage($0, me: me, names: memberName) }, reactions: reactions,
                      senderPicture: picture)
            isSticker = true
            return
        }
        guard case .message(let message) = content.kind else { return nil }
        let sendState: SendState
        var uploaded: Double?
        switch event.localSendState {
        case .notSentYet(let progress)?:
            sendState = .sending
            uploaded = progress.map(uploadedFraction)
        case .sendingFailed(_, let isRecoverable)?: sendState = isRecoverable ? .waiting : .failed
        // a remote echo has no local send state: the server has it.
        case .sent?, nil: sendState = .sent
        }
        // a text's words and a media message's caption, each from its html when it has one.
        let body = FormattedText.words(message.msgType) ?? message.body
        var image: MessageImage?, file: MessageFile?, video: MessageVideo?, audio: MessageAudio?
        if case .image(let content) = message.msgType {
            image = MessageImage(content)
        } else if case .file(let content) = message.msgType {
            file = MessageFile(content)
        } else if case .video(let content) = message.msgType {
            video = MessageVideo(content)
        } else if case .audio(let content) = message.msgType {
            audio = MessageAudio(content)
        }
        self.init(id: id, sender: event.sender, senderName: name, body: body, timestamp: event.timestamp,
                  isOwn: event.isOwn, sendState: sendState, image: image, isEdited: message.isEdited,
                  reply: content.inReplyTo.map { QuotedMessage($0, me: me, names: memberName) },
                  reactions: reactions, senderPicture: picture)
        self.file = file
        self.video = video
        self.audio = audio
        textSpans = FormattedText.spans(message.msgType)
        if case .text = message.msgType {
            isText = true
            articlePreviews = ArticlePreview.from(event, edited: message.isEdited)
        }
        uploadProgress = uploaded
        isEditable = Message.isEditable(event, message)
        guard isEditable else { return }
        editText = body
        if case .text(let content) = message.msgType, let formatted = content.formatted, case .html = formatted.format {
            if let markdown = EditableText.markdown(html: formatted.body) { editText = markdown } else { editLosesFormatting = true }
        }
    }
}

extension Message {
    /// The file name `MatrixAccount.pictureFile` gives the sender's picture; "" when they have none.
    public var senderPictureName: String { senderPicture.isEmpty ? "" : avatarFileName(senderPicture) }
}

extension QuotedMessage {
    /// The sdk loads a quoted message without its sender's profile, so its name comes from `names`
    /// (the room's members); "" until it is known.
    init(_ details: InReplyToDetails, me: String, names: (String) -> String?) {
        switch details.event() {
        case .ready(let content, let sender, let profile, _, _):
            let name: String
            if case .ready(let shown?, _, _, _, _) = profile { name = shown } else { name = names(sender) ?? "" }
            self.init(senderName: name, body: preview(content) ?? "Message", isOwn: sender == me, eventId: details.eventId())
        case .unavailable, .pending, .error:
            self.init(senderName: "", body: "", isOwn: false, eventId: details.eventId())
        }
    }
}

/// A media url names its picture for good; its hash makes a safe file name.
func mediaKey(_ url: String) -> String {
    SHA256.hash(data: Data(url.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
}

func avatarFileName(_ url: String) -> String { "\(mediaKey(url))-avatar.jpg" }

extension MessageImage {
    init(_ content: ImageMessageContent) {
        let key = mediaKey(content.source.url())
        let ext: String
        switch content.info?.mimetype {
        case "image/png"?: ext = "png"
        case "image/gif"?: ext = "gif"
        case "image/webp"?: ext = "webp"
        case "image/heic"?: ext = "heic"
        default: ext = "jpg"
        }
        let animated = content.info?.mimetype == "image/gif" || content.info?.isAnimated == true
        // an animated one shows its whole file in the chat too, downloaded once under one name.
        self.init(width: Int(content.info?.width ?? 0), height: Int(content.info?.height ?? 0),
                  thumbnailName: animated ? "\(key).\(ext)" : "\(key)-thumbnail.\(ext)", fullName: "\(key).\(ext)",
                  isAnimated: animated)
    }
}
