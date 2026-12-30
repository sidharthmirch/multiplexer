@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// Fakes of the SDK's objects, made with its own `init(noHandle:)`: only what the tests reach is overridden.
/// A call to any other method would crash on the missing handle, so a new call shows at once.
/// A value that concurrent callbacks share. A change in place (`+=`, `append`, a key) holds the lock throughout.
@propertyWrapper
final class FakeLocked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(wrappedValue: Value) { value = wrappedValue }
    var wrappedValue: Value {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
        _modify {
            lock.lock()
            defer { lock.unlock() }
            yield &value
        }
    }
}

final class FakeTaskHandle: TaskHandle, @unchecked Sendable {
    private let end: @Sendable () -> Void
    private let lock = NSLock()
    private var ended = false
    init(_ end: @escaping @Sendable () -> Void = {}) {
        self.end = end
        super.init(noHandle: .init())
    }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    // the sdk's handle ends its listener when it is let go, too.
    override func cancel() {
        let first = lock.withLock { defer { ended = true }; return !ended }
        if first { end() }
    }
    override func isFinished() -> Bool { lock.withLock { ended } }
    deinit { cancel() }
}

final class FakeRoomList: RoomList, @unchecked Sendable {
    unowned let service: FakeSyncService
    init(_ service: FakeSyncService) {
        self.service = service
        super.init(noHandle: .init())
    }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func entriesWithDynamicAdapters(pageSize: UInt32, listener: RoomListEntriesListener) -> RoomListEntriesWithDynamicAdaptersResult {
        let result = FakeRoomEntries()
        service.subscribed(listener, result)
        return result
    }
    override func loadingState(listener: RoomListLoadingStateListener) throws -> RoomListLoadingStateResult {
        RoomListLoadingStateResult(state: .loaded(maximumNumberOfRooms: service.listed), stateStream: FakeTaskHandle())
    }
}

final class FakeRoomEntries: RoomListEntriesWithDynamicAdaptersResult, @unchecked Sendable {
    init() { super.init(noHandle: .init()) }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func controller() -> RoomListDynamicEntriesController { FakeEntriesController() }
}

final class FakeEntriesController: RoomListDynamicEntriesController, @unchecked Sendable {
    init() { super.init(noHandle: .init()) }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func setFilter(kind: RoomListEntriesDynamicFilterKind) -> Bool { true }
}

final class FakeRoomListService: RoomListService, @unchecked Sendable {
    unowned let service: FakeSyncService
    init(_ service: FakeSyncService) {
        self.service = service
        super.init(noHandle: .init())
    }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func state(listener: RoomListServiceStateListener) -> TaskHandle { service.listenToList(listener) }
    override func allRooms() async throws -> RoomList { try service.allRooms() }
}

/// firstAnswer: the newest chats came, the next ones did not. unordered: nor did their order.
enum FakeSyncOutcome { case timeout, listFailure, firstAnswer, unordered, ready }
struct FakeListFailed: Error {}

final class FakeSyncService: SyncService, @unchecked Sendable {
    private let lock = NSLock()
    private var _outcome: FakeSyncOutcome
    private var _starts = 0, _stops = 0, _subscriptions = 0, _stateListeners = 0
    private var stateListener: RoomListServiceStateListener?
    private var observer: SyncServiceStateObserver?
    private weak var entries: AnyObject?
    private var _roomEntries: FakeRoomEntries?
    let started = AsyncStream<Void>.makeStream()
    /// How many rooms the server says its list has.
    @FakeLocked var listed: UInt32 = 330

    init(_ outcome: FakeSyncOutcome) {
        _outcome = outcome
        super.init(noHandle: .init())
    }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }

    var outcome: FakeSyncOutcome {
        get { lock.withLock { _outcome } }
        set { lock.withLock { _outcome = newValue } }
    }
    var starts: Int { lock.withLock { _starts } }
    var stops: Int { lock.withLock { _stops } }
    var subscriptions: Int { lock.withLock { _subscriptions } }
    var stateListeners: Int { lock.withLock { _stateListeners } }
    var listening: Bool { lock.withLock { stateListener != nil } }
    var watched: Bool { lock.withLock { observer != nil } }
    /// What the last subscription handed out.
    var roomEntries: FakeRoomEntries? { lock.withLock { _roomEntries } }
    var listener: RoomListEntriesListener? { lock.withLock { entries as? RoomListEntriesListener } }

    override func roomListService() -> RoomListService { FakeRoomListService(self) }
    func listenToList(_ listener: RoomListServiceStateListener) -> TaskHandle {
        lock.withLock {
            stateListener = listener
            _stateListeners += 1
        }
        return FakeTaskHandle { [weak self] in self?.lock.withLock { self?.stateListener = nil } }
    }
    override func state(listener: SyncServiceStateObserver) -> TaskHandle {
        lock.withLock { observer = listener }
        return FakeTaskHandle { [weak self] in self?.lock.withLock { self?.observer = nil } }
    }
    /// what the sdk does at an error: the sync is over, and only its state says so.
    func answer(_ state: RoomListServiceState) { lock.withLock { stateListener }?.onUpdate(state: state) }
    func fail(_ state: SyncServiceState = .error) {
        lock.withLock { stateListener }?.onUpdate(state: state == .error ? .error : .terminated)
        lock.withLock { observer }?.onUpdate(state: state)
    }
    override func start() async {
        let outcome = lock.withLock { _starts += 1; return _outcome }
        started.continuation.yield(())
        lock.withLock { observer }?.onUpdate(state: .running)
        guard outcome != .timeout else { return }
        // each answer tells the state again.
        let answers: [RoomListServiceState] = outcome == .firstAnswer ? [.settingUp] : [.settingUp, .running, .running]
        for state in answers { answer(state) }
    }
    override func stop() async { lock.withLock { _stops += 1 } }
    func allRooms() throws -> RoomList {
        if outcome == .listFailure { throw FakeListFailed() }
        return FakeRoomList(self)
    }
    func subscribed(_ listener: RoomListEntriesListener, _ result: FakeRoomEntries) {
        lock.withLock {
            _subscriptions += 1
            entries = listener
            _roomEntries = result
        }
        // the list service tells the order, of no rooms too.
        if outcome != .unordered { listener.onUpdate(roomEntriesUpdate: []) }
    }

    func assertStopped(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(starts, 1, "starts", file: file, line: line)
        XCTAssertEqual(stops, 1, "stops", file: file, line: line)
        XCTAssertFalse(listening, "the list is still listened to", file: file, line: line)
        XCTAssertNil(listener, "the entries are still listened to", file: file, line: line)
        XCTAssertFalse(watched, "the sync's state is still watched", file: file, line: line)
    }
}

final class FakeSyncServiceBuilder: SyncServiceBuilder, @unchecked Sendable {
    unowned let client: FakeClient
    init(_ client: FakeClient) {
        self.client = client
        super.init(noHandle: .init())
    }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func withRoomListTimelineLimit(limit: UInt32) -> SyncServiceBuilder {
        client.timelineLimit = Int(limit)
        return self
    }
    override func finish() async throws -> SyncService { try await client.buildSyncService() }
}

extension FakeLocked where Value == Int {
    /// The value, then counted up, as one step.
    func next() -> Int {
        var taken = 0
        func take(_ value: inout Int) { taken = value; value += 1 }
        take(&wrappedValue)
        return taken
    }
}

/// The server's account data, and what another device or a failure does to it.
final class FakeHomeserverState: @unchecked Sendable {
    static let shared = FakeHomeserverState()
    @FakeLocked var events: [String: String] = [:]
    @FakeLocked var muted: [String] = []
    @FakeLocked var deleted: [String] = []
    @FakeLocked var down = false
    /// The access token it takes, and how many reads it answered.
    @FakeLocked var token = "t"
    @FakeLocked var reads = 0
    /// What a proxy or a login page in front of the server answers instead of it.
    @FakeLocked var foreign: (status: Int, body: String)?
    /// The writes sent, and the answers to the next ones, which do not reach the server now: the test lands one later.
    @FakeLocked var puts: [String] = []
    @FakeLocked var lostPuts: [Int] = []
    /// Run when the push rules are read.
    @FakeLocked var readingPushRules: () -> Void = {}

    func reset() {
        (events, muted, deleted, down, token, reads, foreign, readingPushRules) = ([:], [], [], false, "t", 0, nil, {})
        (puts, lostPuts) = ([], [])
    }
}

final class FakeHomeserver: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "home.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let server = FakeHomeserverState.shared, path = request.url!.pathComponents
        // a room's own account data is kept by its room: "<room id>/<type>".
        let room = path.suffix(4)
        let type = (room.first == "rooms" && path.suffix(2).first == "account_data" ? room.dropFirst().first! + "/" : "") + path.last!
        // the archive and delete marks are written without the sdk.
        if request.httpMethod == "PUT", let stream = request.httpBodyStream {
            stream.open()
            var body = Data(), bytes = [UInt8](repeating: 0, count: 4096)
            while case let n = stream.read(&bytes, maxLength: bytes.count), n > 0 { body.append(contentsOf: bytes[..<n]) }
            let content = String(decoding: body, as: UTF8.self)
            server.puts.append(content)
            if let status = server.lostPuts.first {
                server.lostPuts.removeFirst()
                client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!,
                                    cacheStoragePolicy: .notAllowed)
                client?.urlProtocolDidFinishLoading(self)
                return
            }
            server.events[type] = content
        }
        if request.httpMethod == "DELETE" { server.deleted.append(type) }
        var content = server.events[type]
        if type == "pushrules", request.httpMethod == "GET" {
            server.readingPushRules()
            content = server.events[type] ?? #"{"global": {"override": [], "room": []}}"#
        }
        server.reads += 1
        let known = request.value(forHTTPHeaderField: "Authorization") == "Bearer " + server.token
        let response = HTTPURLResponse(url: request.url!, statusCode: server.foreign?.status ?? (server.down ? 500 : !known ? 401 : content == nil ? 404 : 200),
                                       httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((server.foreign?.body ?? content ?? #"{"errcode": "M_NOT_FOUND"}"#).utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// The sdk's push rules, which keep no rule here.
final class FakeNotificationSettings: NotificationSettings, @unchecked Sendable {
    init() { super.init(noHandle: .init()) }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func setDelegate(delegate: NotificationSettingsDelegate?) {}
    override func getRoomsWithUserDefinedRules(enabled: Bool?) async -> [String] { [] }
    override func getDefaultRoomNotificationMode(isEncrypted: Bool, isOneToOne: Bool) async -> RoomNotificationMode { .allMessages }
    override func setCustomPushRule(ruleId: String, ruleKind: RuleKind, actions: [Action], conditions: [PushCondition]) async throws {}
    override func setRoomNotificationMode(roomId: String, mode: RoomNotificationMode) async throws {
        if mode == .mute { FakeHomeserverState.shared.muted.append(roomId) }
    }
    override func restoreDefaultRoomNotificationMode(roomId: String) async throws {}
}

func fakeRoomInfo(_ id: String, heroes: [String] = []) -> RoomInfo {
    RoomInfo(id: id, encryptionState: .notEncrypted, creators: nil, displayName: "Chat", rawName: nil, topic: nil,
             avatarUrl: nil, isDirect: true, isDm: true, isPublic: nil, isSpace: false, successorRoom: nil,
             isFavourite: false, isLowPriority: false, canonicalAlias: nil, alternativeAliases: [], membership: .joined,
             inviter: nil, heroes: heroes.map { RoomHero(userId: $0, displayName: nil, avatarUrl: nil, status: nil, call: nil) },
             activeMembersCount: 2, invitedMembersCount: 0, joinedMembersCount: 2, activeServiceMembersCount: 0,
             serviceMembers: [], highlightCount: 0, notificationCount: 0, cachedUserDefinedNotificationMode: nil,
             hasRoomCall: false, activeRoomCallParticipants: [], activeRoomCallConsensusIntent: .none,
             isMarkedUnread: false, numUnreadMessages: 0, numUnreadNotifications: 0, numUnreadMentions: 0,
             fullyReadEventId: nil, pinnedEventIds: [], joinRule: nil, historyVisibility: .shared,
             powerLevels: nil, roomVersion: nil, privilegedCreatorsRole: false)
}

/// A joined one-to-one room with a text as its newest event.
class FakeRoom: Room, @unchecked Sendable {
    let roomId: String
    @FakeLocked var heroes: [String] = []
    @FakeLocked var timelineFake: Timeline?
    init(_ roomId: String) {
        self.roomId = roomId
        super.init(noHandle: .init())
    }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func id() -> String { roomId }
    override func membership() -> Membership { .joined }
    override func isSpace() -> Bool { false }
    override func isDirect() async -> Bool { true }
    override func roomInfo() async throws -> RoomInfo { fakeRoomInfo(roomId, heroes: heroes) }
    override func avatarUrl() -> String? { nil }
    override func displayName() -> String? { "Chat" }
    override func membersNoSync() async throws -> RoomMembersIterator { throw URLError(.unsupportedURL) }
    override func latestEvent() async -> LatestEventValue {
        .local(timestamp: 9, sender: "@b:x", profile: .pending, content: textContent("hi"), state: .isSending)
    }
    /// The transactions its send queue holds.
    @FakeLocked var queued: [String] = []
    override func subscribeToSendQueueUpdates(listener: SendQueueListener) async throws -> TaskHandle {
        queued.forEach { listener.onUpdate(update: .newLocalEvent(transactionId: $0)) }
        // only now: a test's update before the replay's end would be undone by it.
        queueListener = listener
        queueLooks += 1
        return FakeTaskHandle()
    }
    @FakeLocked var queueListener: SendQueueListener?
    /// How many times the queue was subscribed to: a test waits for its own look, not an earlier one's listener.
    @FakeLocked private(set) var queueLooks = 0
    /// One message's own timeline.
    @FakeLocked var eventTimelineFake: Timeline?
    override func timelineWithConfiguration(configuration: TimelineConfiguration) async throws -> Timeline { eventTimelineFake! }
    override func enableSendQueue(enable: Bool) {}
    override func isSendQueueEnabled() -> Bool { true }
    override func timeline() async throws -> Timeline { timelineFake! }
    override func subscribeToMessageLikeEvents(eventType: MessageLikeEventType, listener: RoomMessageLikeEventsListener) -> TaskHandle { FakeTaskHandle() }
    override func loadUserReceipt(receiptType: ReceiptType, thread: ReceiptThread, userId: String) async throws -> UserReceipt? {
        UserReceipt(eventId: "$read", receipt: Receipt(timestamp: 10))
    }
    override func loadOrFetchEvent(eventId: String) async throws -> TimelineEvent { FakeTimelineEvent() }
}

/// Another member's read receipt points at this: newer than any message the tests show.
final class FakeTimelineEvent: TimelineEvent, @unchecked Sendable {
    init() { super.init(noHandle: .init()) }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func content() throws -> TimelineEventContent { throw URLError(.cannotDecodeContentData) }
    override func senderId() -> String { "@someone:x" }
    override func timestamp() -> Timestamp { 1_000 }
}

func textContent(_ text: String) -> TimelineItemContent {
    messageContent(text, .text(content: TextMessageContent(body: text, formatted: nil)))
}

func messageContent(_ body: String, _ type: MessageType) -> TimelineItemContent {
    .msgLike(content: MsgLikeContent(kind: .message(content: MessageContent(
        msgType: type, body: body, isEdited: false, mentions: nil)),
        inReplyTo: nil, threadRoot: nil, threadSummary: nil))
}

/// The sdk's client: its store is what the last sync brought, its writes go to the server.
final class FakeClient: Client, @unchecked Sendable {
    @FakeLocked var store: [String: String] = [:]
    @FakeLocked var token = "t"
    /// How long a write waits, as the sdk does when the server limits its rate.
    @FakeLocked var writeDelay: UInt64 = 0
    @FakeLocked var services: [FakeSyncService] = []
    @FakeLocked var timelineLimit = 1 // SDK 26.10.27 default for all_rooms
    @FakeLocked var attempts = 0
    @FakeLocked var whileBuilding: (() async -> Void)?
    @FakeLocked var knownRooms: [FakeRoom] = []
    @FakeLocked var listingRooms: () -> Void = {}
    @FakeLocked private var sendQueueStarts = 0
    @FakeLocked private(set) var backfills = 0

    init() { super.init(noHandle: .init()) }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }

    override func enableSendQueueUploadProgress(enable: Bool) {}
    override func setDelegate(delegate: ClientDelegate?) throws -> TaskHandle? { FakeTaskHandle() }
    override func userId() throws -> String { "@a:home.test" }
    override func session() throws -> Session {
        Session(accessToken: token, refreshToken: nil, userId: "@a:home.test", deviceId: "D",
                homeserverUrl: "https://home.test", oauthData: nil, slidingSyncVersion: .native)
    }
    /// A request of the sdk's own refreshes an expired token.
    override func ignoredUsers() async throws -> [String] { token = FakeHomeserverState.shared.token; return [] }
    override func accountData(eventType: String) async throws -> String? { store[eventType] }
    override func setAccountData(eventType: String, content: String) async throws {
        try await Task.sleep(nanoseconds: writeDelay)
        FakeHomeserverState.shared.events[eventType] = content
    }
    override func getNotificationSettings() async -> NotificationSettings { FakeNotificationSettings() }
    /// What every media request answers.
    @FakeLocked var media = Data()
    override func getMediaContent(mediaSource: MediaSource) async throws -> Data { media }
    override func getMediaThumbnail(mediaSource: MediaSource, width: UInt64, height: UInt64) async throws -> Data { media }
    @FakeLocked var spaces: SpaceService?
    override func spaceService() async -> SpaceService { spaces! }
    override func rooms() -> [Room] {
        listingRooms()
        return knownRooms
    }
    override func getRoom(roomId: String) throws -> Room? { knownRooms.first { $0.roomId == roomId } ?? FakeRoom(roomId) }
    override func syncService() -> SyncServiceBuilder { FakeSyncServiceBuilder(self) }
    func buildSyncService() async throws -> SyncService {
        await whileBuilding?()
        // each caller takes its own attempt.
        let attempt = _attempts.next()
        return services[attempt]
    }
    override func runSearchBackfill(strategy: SearchBackfillStrategy) -> TaskHandle {
        backfills += 1
        return FakeTaskHandle()
    }
    @FakeLocked var queueListener: SendQueueRoomUpdateListener?
    /// What an earlier launch left in the queues, as transaction: the event the server makes of it.
    @FakeLocked var unsent: [String: String] = [:]
    /// The sdk's queues start enabled.
    @FakeLocked private var sendQueuesEnabled = true
    @FakeLocked var whileSubscribing: (() async throws -> Void)?
    /// As the sdk does: it starts the queues, tells what they still hold, and only then hears of a send.
    override func subscribeToSendQueueUpdates(listener: SendQueueRoomUpdateListener) async throws -> TaskHandle {
        sendUnsent()
        try await whileSubscribing?()
        unsent.keys.forEach { listener.onUpdate(roomId: "!a", update: .newLocalEvent(transactionId: $0)) }
        queueListener = listener
        return FakeTaskHandle()
    }
    override func enableAllSendQueues(enable: Bool) async {
        sendQueuesEnabled = enable
        sendUnsent()
        if enable { sendQueueStarts += 1 }
    }
    /// A look at an enabled queue sends what it holds; only a listener there by then hears it.
    func sendUnsent() {
        guard sendQueuesEnabled else { return }
        let sent = unsent
        unsent = [:]
        for (transaction, event) in sent { queueListener?.onUpdate(roomId: "!a", update: .sentEvent(transactionId: transaction, eventId: event)) }
    }
    func assertSendQueueStarts(_ count: Int, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<200 where sendQueueStarts < count { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(sendQueueStarts, count, "the chats' send queues did not start again", file: file, line: line)
    }
    override func logout() async throws {}
}

/// An account on a fake client, with a fresh store folder that is removed with it.
func fakeAccount(_ client: FakeClient, in test: XCTestCase) throws -> MatrixAccount {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("mux-fake-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    test.addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
    return MatrixAccount(client: client, storeDirectory: directory)
}

/// A timeline row with one text message from someone else, or of this account (`own`). No `eventId`
/// is a message still waiting to be sent, named by `id`.
final class FakeItem: TimelineItem, @unchecked Sendable {
    let id: String
    private let event: EventTimelineItem
    @FakeLocked var reads = 0
    init(_ id: String, eventId: String? = nil, own: Bool = false, timestamp: UInt64 = 1,
         type: MessageType = .text(content: TextMessageContent(body: "hi", formatted: nil))) {
        self.id = id
        event = EventTimelineItem(
            isRemote: eventId != nil, eventOrTransactionId: eventId.map { .eventId(eventId: $0) } ?? .transactionId(transactionId: id),
            sender: own ? "@a:home.test" : "@b:x", senderProfile: .pending, forwarder: nil, forwarderProfile: nil, isOwn: own,
            isEditable: false, content: messageContent("hi", type),
            reactions: [], eventTypeRaw: nil, timestamp: timestamp, localSendState: nil, editSendState: nil, redactionSendState: nil,
            localCreatedAt: nil, readReceipts: [:], origin: nil, canBeRepliedTo: true,
            lazyProvider: LazyTimelineItemProvider(noHandle: .init()))
        super.init(noHandle: .init())
    }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func uniqueId() -> TimelineUniqueId { .init(id: id) }
    override func asEvent() -> EventTimelineItem? { reads += 1; return event }
}

/// An open chat's timeline: its listener hears `opening` as it is added, and there is nothing older.
class FakeChatTimeline: Timeline, @unchecked Sendable {
    @FakeLocked var opening: [TimelineItem] = []
    init(_ opening: [TimelineItem] = []) {
        super.init(noHandle: .init())
        self.opening = opening
    }
    required init(unsafeFromHandle handle: UInt64) { fatalError() }
    override func addListener(listener: TimelineListener) async -> TaskHandle {
        listener.onUpdate(diff: [.append(values: opening)])
        return FakeTaskHandle()
    }
    override func fetchDetailsForEvent(eventId: String) async throws {}
    override func fetchMembers() async {}
    override func paginateBackwards(numEvents: UInt16) async throws -> Bool { true }
}

/// Waits up to `timeout` seconds for `done`.
func waitFor(_ timeout: TimeInterval, _ what: String, file: StaticString = #filePath, line: UInt = #line,
             _ done: () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while !done() {
        if Date() > deadline { XCTFail("timed out: \(what)", file: file, line: line); return }
        try await Task.sleep(nanoseconds: 50_000_000)
    }
}
