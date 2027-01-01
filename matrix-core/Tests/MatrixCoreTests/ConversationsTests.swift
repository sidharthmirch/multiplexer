@testable import MatrixCore
import XCTest

final class ConversationsTests: XCTestCase {
    func testDiscoveryRejectsForeignInsecureAndCredentialedEndpoints() throws {
        let home = URL(string: "https://chat.example.org")!
        XCTAssertNoThrow(try ConversationHTTP.trusted(URL(string: "https://chat.example.org/bridges/one")!, home: home))
        for value in ["https://evil.example.org/bridge", "http://chat.example.org/bridge", "https://user:pass@chat.example.org/bridge", "https://chat.example.org:444/bridge", "https://chat.example.org/bridge?token=secret", "https://chat.example.org/bridge#fragment"] {
            XCTAssertThrowsError(try ConversationHTTP.trusted(URL(string: value)!, home: home))
        }
    }

    func testWhoamiLabelsEachLoginAndContactUsesRemoteIDForStartingChat() throws {
        let data = Data(#"{"network":{"displayname":"whatsapp","network_id":"whatsapp"},"logins":[{"id":"123","name":"+123","profile":{"name":"alice"}}]}"#.utf8)
        let bridge = URL(string: "https://chat.example.org/bridges/wa")!
        let who = try JSONDecoder().decode(ConversationWhoami.self, from: data)
        let sources = who.sources(base: bridge)
        XCTAssertEqual(sources.count, 1)
        XCTAssertEqual(sources[0].account.name, "whatsapp: alice (+123)")
        XCTAssertEqual(sources[0].account.network, "whatsapp")
        XCTAssertEqual(who.whatsappProfileNames(), ["whatsapp:123": "alice"])
        let contact = try JSONDecoder().decode(ConversationResolved.self, from: Data(#"{"id":"remote/123","name":"bob","identifiers":["tel:+123"],"avatar_url":"mxc://example.org/avatar","dm_room_mxid":"!dm:example.org"}"#.utf8))
        let row = contact.contact(source: sources[0])
        XCTAssertEqual(row.identifier, "remote/123")
        XCTAssertEqual(row.name, "bob")
        XCTAssertEqual(row.avatar, "mxc://example.org/avatar")
        XCTAssertEqual(row.accountId, sources[0].account.id)
        XCTAssertEqual(contact.dm_room_mxid, "!dm:example.org")
    }

    func testWhoamiMasksPhoneNumberLoginNames() throws {
        let bridge = URL(string: "https://chat.example.org/bridges/wa")!
        func names(_ json: String) throws -> [String] {
            let data = Data(#"{"network":{"displayname":"whatsapp","network_id":"whatsapp"},"logins":\#(json)}"#.utf8)
            return try JSONDecoder().decode(ConversationWhoami.self, from: data).sources(base: bridge).map(\.account.name)
        }
        // Shared last digits grow until each is distinct, as in ChatNumbers.
        XCTAssertEqual(try names(#"[{"id":"1","name":"+14155550101"},{"id":"2","name":"+1 (650) 555-0101","profile":{"name":"Alex"}}]"#),
                       ["whatsapp: ··55550101", "whatsapp: Alex (··05550101)"])
        // A number-only login, a plain label, and an id that is a number when nothing else names the login.
        XCTAssertEqual(try names(#"[{"id":"1","name":"+14155550101"},{"id":"2","name":"Work","profile":{"name":"Alex"}},{"id":"14155559999"},{"id":"123456"}]"#),
                       ["whatsapp: ··0101", "whatsapp: Alex (Work)", "whatsapp: ··9999", "whatsapp: 123456"])
        let data = Data(#"{"network":{"displayname":"whatsapp","network_id":"whatsapp"},"logins":[{"id":"1","name":"+14155550101"}]}"#.utf8)
        let who = try JSONDecoder().decode(ConversationWhoami.self, from: data)
        XCTAssertEqual(who.logins[0].name, "+14155550101")
        XCTAssertEqual(who.connections().map(\.label), ["··0101"])
    }

    func testWhoamiDecodesMissingProfileAndNameAndExtractsWhatsappProfileNames() throws {
        let bridge = URL(string: "https://chat.example.org/bridges/wa")!
        let wa = Data(#"{"network":{"displayname":"whatsapp","network_id":"whatsapp"},"logins":[{"id":"111"},{"id":"222","name":"+222"},{"id":"333","profile":{}},{"id":"444","name":"+444","profile":{"name":"  "}},{"id":"555","name":"+555","profile":{"name":"  Personal  "}}]}"#.utf8)
        let decoded = try JSONDecoder().decode(ConversationWhoami.self, from: wa)
        XCTAssertEqual(decoded.sources(base: bridge).map(\.account.name), [
            "whatsapp: 111", "whatsapp: +222", "whatsapp: 333", "whatsapp: +444", "whatsapp: Personal (+555)"
        ])
        XCTAssertEqual(decoded.whatsappProfileNames(), ["whatsapp:555": "Personal"])

        let signal = Data(#"{"network":{"displayname":"signal","network_id":"signal"},"logins":[{"id":"sig1","profile":{"name":"Alice"}}]}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(ConversationWhoami.self, from: signal).whatsappProfileNames(), [:])
    }

    func testMatrixIdentifierCanBeSelectedWithoutDirectoryResults() {
        XCTAssertTrue(ConversationHTTP.isMatrixID("@alice:example.org"))
        XCTAssertFalse(ConversationHTTP.isMatrixID("alice"))
        XCTAssertFalse(ConversationHTTP.isMatrixID("@alice:"))
        XCTAssertFalse(ConversationHTTP.isMatrixID("@alice:example.org/path"))
    }

    func testHTTPFailureNeverIncludesResponseBodyOrToken() {
        let error = ConversationError.http(501)
        XCTAssertEqual(error.localizedDescription, "conversation source returned http 501")
    }

    func testIdentifierNotFoundIsAnEmptySearch() async throws {
        let http = http([
            ("contacts", 200, #"{"contacts":[]}"#),
            ("search_users", 501, #"{}"#),
            ("resolve_identifier", 404, #"{"errcode":"M_NOT_FOUND"}"#),
        ])
        let rows = try await http.contacts(source(), query: "nobody")
        XCTAssertTrue(rows.items.isEmpty)
    }

    func testDiscoveryFailurePreservesMatrixAccount() async throws {
        let http = http([("mautrix", 500, #"{}"#)])
        let accounts = try await http.accounts()
        XCTAssertEqual(accounts.items.map(\.id), ["matrix"])
        XCTAssertFalse(accounts.problem.isEmpty)
    }

    func testConnectionsDistinguishEmptyDiscoveryFromUnreachableBridges() async throws {
        let bridges = ("mautrix", 200, #"{"fi.mau.bridges":["https://chat.example.org/a","https://chat.example.org/b"]}"#)
        let failure = ("whoami", 503, "{}")
        let discoveryFailed = await http([("mautrix", 503, "{}")]).connections()
        XCTAssertNil(discoveryFailed)
        let none = await http([("mautrix", 200, "{}")]).connections()
        XCTAssertEqual(none?.reachable, [])
        let failed = await http([bridges, failure, failure]).connections()
        XCTAssertNil(failed)
        let empty = ("whoami", 200, #"{"network":{"displayname":"Signal","network_id":"signal"},"logins":[]}"#)
        let partial = await http([bridges, failure, empty]).connections()
        XCTAssertEqual(partial?.reachable, ["signal"])
        XCTAssertEqual(partial?.logins, [])
        XCTAssertEqual(partial?.failedBases, [URL(string: "https://chat.example.org/a")!])
        XCTAssertEqual(partial?.complete, false)
    }

    func testFailedPeopleRefreshPreservesCacheAndWaitsBeforeRetry() async throws {
        let http = http([
            ("mautrix", 200, #"{"fi.mau.bridges":["https://chat.example.org/bridge"]}"#),
            ("whoami", 200, #"{"network":{"displayname":"signal","network_id":"signal"},"logins":[{"id":"login/+1","name":"alice"}]}"#),
            ("contacts", 500, #"{}"#),
        ])
        let cache = ContactBook()
        let book = [BookContact(id: "local", name: "Saved Person", phones: ["+14155550101"])]
        cache.set(book)
        let person = BridgePerson(userId: "test", name: "Saved Person", network: "signal", accountId: "test", phones: [], room: "")
        let saved = BridgePeople(people: [person], refreshed: ["test"], known: ["test"], complete: true)
        XCTAssertTrue(cache.startFetch(force: true))
        let result = await http.people()
        XCTAssertNil(result)
        XCTAssertFalse(cache.finishFetch(result))
        XCTAssertEqual(cache.snapshot()?.book, book)
        XCTAssertFalse(cache.startFetch(force: false), "failed refreshes must wait before trying again")
        XCTAssertTrue(cache.startFetch(force: true), "an explicit refresh can bypass the retry delay")
        cache.finishFetch(saved)
        XCTAssertFalse(cache.startFetch(force: false))
    }

    func testAllAccountsRetainsMatrixAndHealthyBridgeWhenAnotherFails() async throws {
        let http = http([
            ("mautrix", 200, #"{"fi.mau.bridges":["https://chat.example.org/a","https://chat.example.org/b"]}"#),
            ("whoami", 200, #"{"network":{"displayname":"signal","network_id":"signal"},"logins":[{"id":"login/+1","name":"a"}]}"#),
            ("whoami", 200, #"{"network":{"displayname":"whatsapp","network_id":"whatsapp"},"logins":[{"id":"login/+1","name":"b"}]}"#),
            ("contacts", 500, #"{}"#),
            ("contacts", 200, #"{"contacts":[{"id":"bob","name":"Bob"}]}"#),
        ])
        let matrix = ConversationContact(id: "matrix:bob", accountId: "matrix", name: "Bob", identifier: "@bob:example.org", network: "matrix", avatar: "")
        let found = try await http.contactListing(accountId: "", query: "", matrix: ConversationListing(items: [matrix], problem: ""))
        XCTAssertEqual(found.items.map(\.network), ["matrix", "whatsapp"])
        XCTAssertTrue(found.problem.contains("signal"))
    }

    func testSelectedAccountFailureRemainsAnError() async throws {
        let http = http([
            ("mautrix", 200, #"{"fi.mau.bridges":["https://chat.example.org/bridge"]}"#),
            ("whoami", 200, #"{"network":{"displayname":"signal","network_id":"signal"},"logins":[{"id":"login/+1","name":"a"}]}"#),
            ("contacts", 500, #"{}"#),
        ])
        let id = String(decoding: try JSONEncoder().encode(["https://chat.example.org/bridge", "login/+1"]), as: UTF8.self)
        do {
            _ = try await http.contactListing(accountId: id, query: "", matrix: ConversationListing(items: [], problem: ""))
            XCTFail("selected source failure was hidden")
        } catch ConversationError.http(500) { }
    }
    func testUnknownPhoneResolvesBeforeSelectionWithoutCreatingChat() async throws {
        let http = http([
            ("contacts", 200, #"{"contacts":[]}"#),
            ("search_users", 501, #"{"error":"unsupported"}"#),
            ("resolve_identifier", 200, #"{"id":"123","name":"bob","identifiers":["tel:+123"]}"#),
        ])
        let rows = try await http.contacts(source(), query: "+123")
        XCTAssertEqual(rows.items.map(\.identifier), ["123"])
        XCTAssertEqual(rows.items.map(\.name), ["bob"])
        XCTAssertEqual(ConversationProtocol.paths().count, 3)
        XCTAssertFalse(ConversationProtocol.paths().contains { $0.contains("create_dm") })
    }

    func testEmptyRemoteSearchResolvesUsernameAndReusesBridgeRoom() async throws {
        let http = http([
            ("contacts", 200, #"{"contacts":[]}"#),
            ("search_users", 200, #"{"results":[]}"#),
            ("resolve_identifier", 200, #"{"id":"bob","name":"bob"}"#),
            ("resolve_identifier", 200, #"{"id":"bob","dm_room_mxid":"!existing:example.org"}"#),
        ])
        let rows = try await http.contacts(source(), query: "bob")
        let room = try await http.start(source(), identifier: XCTUnwrap(rows.items.first).identifier)
        XCTAssertEqual(room, "!existing:example.org")
        XCTAssertFalse(ConversationProtocol.paths().contains { $0.contains("create_dm") })
    }

    func testBridgeCreatesOnlyOnExplicitStartAndEncodesRemoteIdentifier() async throws {
        let http = http([
            ("resolve_identifier", 200, #"{"id":"remote/123"}"#),
            ("create_dm", 200, #"{"id":"remote/123","dm_room_mxid":"!new:example.org"}"#),
        ])
        let room = try await http.start(source(), identifier: "remote/123")
        XCTAssertEqual(room, "!new:example.org")
        XCTAssertTrue(ConversationProtocol.paths().allSatisfy { $0.contains("remote%2F123") })
    }

    func testBridgeSearchFailureKeepsMatchingSavedContacts() async throws {
        let http = http([
            ("contacts", 200, #"{"contacts":[{"id":"ana","name":"Ána","dm_room_mxid":"!saved:example.org"}]}"#),
            ("search_users", 503, "{}"),
        ])
        let found = try await http.contacts(source(), query: "ana")
        XCTAssertEqual(found.items.map(\.directRoom), ["!saved:example.org"])
        XCTAssertFalse(found.problem.isEmpty)
    }

    func testLocalSearchProjectsMergedAndHiddenRoomsByLogin() {
        let personal = #"["https://chat.example.org/bridge","100"]"#
        let work = #"["https://chat.example.org/bridge","200"]"#
        let accounts = [ConversationAccount(id: personal, name: "Personal", network: "whatsapp"),
                        ConversationAccount(id: work, name: "Work", network: "whatsapp")]
        let peer = "@whatsapp_12025550101:example.org"
        var a = newChat("!personal", name: "Álina", peer: peer, receiver: "100")
        a.isArchived = true
        var b = newChat("!work", name: "Álina", peer: peer, receiver: "200")
        b.isNumberHidden = true
        var c = newChat("!other", name: "Álina", peer: peer, receiver: "")
        c.network = "signal"
        c.roomName = "Harbor"
        let merge = ChatMerge(id: "m", name: "Álina", rooms: [a.id, b.id, c.id], defaultRoom: c.id)
        let rooms = MergeStore.fold([a, b, c], [merge])
        let people = [BridgePerson(userId: peer, name: "Álina", network: "whatsapp", accountId: personal,
                                   phones: ["+12025550101"], room: a.id),
                      BridgePerson(userId: peer, name: "Álina", network: "whatsapp", accountId: work,
                                   phones: ["+12025550101"], room: b.id)]
        func lookup(_ words: String, account: String = "") -> [RoomSummary] {
            MatrixAccount.localConversationMatches(words, rooms: rooms, book: [], people: people,
                                                   accountId: account, accounts: accounts).chats
        }
        let all = lookup("ali")
        XCTAssertEqual(Set(all.map(\.id)), [merge.chatId, b.id])
        XCTAssertEqual(all.first(where: { $0.id == merge.chatId })?.opensRoom, c.id)
        XCTAssertEqual(lookup("ali", account: personal).map(\.opensRoom), [a.id])
        XCTAssertEqual(lookup("ali", account: work).map(\.opensRoom), [b.id])
        XCTAssertTrue(lookup("ali", account: "matrix").isEmpty)
    }

    func testLocalSearchUsesCurrentContactAccessAndKeepsDistinctEndpoints() {
        var old = newChat("!old", name: "Saved Label", peer: "@alias:example.org", receiver: "100")
        old.nameBeforeContacts = "Remote Label"
        old.phonesBeforeContacts = []
        old.phones = ["+12025550109"]
        let book = [BookContact(id: "a", name: "Álina", phones: ["+12025550101", "+12025550102"]),
                    BookContact(id: "b", name: "Álina", phones: ["+12025550103"])]
        let people = ["personal", "work"].map { login in
            BridgePerson(userId: "@remote:example.org", identifier: "handle", name: "Remote", network: "whatsapp",
                         accountId: login, phones: ["+12025550101"], room: "")
        }
        let found = MatrixAccount.localConversationMatches("ali", rooms: [old], book: book, people: people,
                                                          accountId: "", accounts: [])
        XCTAssertEqual(Set(found.people.map(\.accountId)), ["personal", "work", ""])
        XCTAssertEqual(found.people.filter { $0.accountId.isEmpty }.map(\.dialablePhone), ["+12025550102", "+12025550103"])
        let other = BridgePerson(userId: "@other:example.org", name: "Other", network: "whatsapp", accountId: "work",
                                 phones: ["+912025550102"], room: "")
        let selected = MatrixAccount.localConversationMatches("2025550102", rooms: [], book: book, people: [other],
                                                             accountId: "work", accounts: [], exactPhone: true)
        XCTAssertEqual(selected.people.map(\.accountId), [""], "a selected number must not resolve to a longer substring match")
        let revoked = MatrixAccount.localConversationMatches("saved", rooms: [old], book: [], people: [],
                                                            accountId: "", accounts: [])
        XCTAssertTrue(revoked.chats.isEmpty)
        XCTAssertTrue(revoked.people.isEmpty)
    }

    private func newChat(_ id: String, name: String, peer: String, receiver: String) -> RoomSummary {
        var room = RoomSummary(id: id, name: name, isDirect: true, lastMessage: "", lastSenderName: "",
                               lastIsOwn: false, lastTimestamp: 0)
        room.isOneToOne = true
        room.network = "whatsapp"
        room.counterpart = peer
        room.receiver = receiver
        return room
    }

    func testGhostChatReusesTheBridgesRoomWithoutCreatingOne() async throws {
        let http = http([
            ("resolve_identifier", 200, #"{"id":"123","mxid":"@whatsapp_123:example.org","dm_room_mxid":"!dm:example.org"}"#),
        ])
        let room = try await http.startWithGhost("@whatsapp_123:example.org", network: "whatsapp", sources: [source()])
        XCTAssertEqual(room, "!dm:example.org")
        XCTAssertEqual(ConversationProtocol.paths().count, 1)
        XCTAssertEqual(URL(string: ConversationProtocol.paths()[0])?.lastPathComponent, "@whatsapp_123:example.org")
    }

    func testGhostChatIsMadeOnlyThroughTheBridgeOfThePersonsNetwork() async throws {
        let http = http([
            ("resolve_identifier", 200, #"{"id":"42","mxid":"@instagram_42:example.org"}"#),
            ("create_dm", 200, #"{"id":"42","mxid":"@instagram_42:example.org","dm_room_mxid":"!new:example.org"}"#),
        ])
        let room = try await http.startWithGhost("@instagram_42:example.org", network: "instagram",
                                                 sources: [source(), source(path: "meta", network: "facebook")])
        XCTAssertEqual(room, "!new:example.org")
        // the whatsapp login is never asked, and the meta login only twice.
        XCTAssertEqual(ConversationProtocol.paths().count, 2)
        XCTAssertTrue(ConversationProtocol.paths().allSatisfy { $0.contains("/meta/") })
    }

    func testGhostChatSkipsABridgeThatDoesNotOwnThePerson() async throws {
        let http = http([
            ("resolve_identifier", 404, #"{"errcode":"M_NOT_FOUND"}"#),
            ("resolve_identifier", 200, #"{"id":"42","mxid":"@instagram_99:example.org"}"#),
        ])
        do {
            _ = try await http.startWithGhost("@instagram_42:example.org", network: "instagram",
                                              sources: [source(path: "meta", network: "facebook"), source(path: "ig", network: "instagram")])
            XCTFail("a chat was made through a bridge that does not own the person")
        } catch ConversationError.noBridgeAccount { }
        XCTAssertFalse(ConversationProtocol.paths().contains { $0.contains("create_dm") })
    }

    func testGhostChatRefusesToChooseBetweenTwoLoginsThatOwnThePerson() async throws {
        let http = http([
            ("resolve_identifier", 200, #"{"id":"42","mxid":"@instagram_42:example.org"}"#),
            ("resolve_identifier", 200, #"{"id":"42","mxid":"@instagram_42:example.org"}"#),
        ])
        do {
            _ = try await http.startWithGhost("@instagram_42:example.org", network: "instagram",
                                              sources: [source(path: "meta", network: "facebook"), source(path: "meta", network: "facebook")])
            XCTFail("a chat was made from one of two accounts")
        } catch ConversationError.severalBridgeAccounts { }
        XCTAssertFalse(ConversationProtocol.paths().contains { $0.contains("create_dm") })
    }

    func testGhostChatWithoutCreateFindsOnlyAndMakesNothing() async throws {
        let http = http([("resolve_identifier", 200, #"{"id":"42","mxid":"@instagram_42:example.org"}"#)])
        do {
            _ = try await http.startWithGhost("@instagram_42:example.org", network: "instagram",
                                              sources: [source(path: "meta", network: "facebook")], create: false)
            XCTFail("a chat was made without create")
        } catch ConversationError.noDirectChat { }
        XCTAssertEqual(ConversationProtocol.paths().count, 1)
    }

    func testBridgeNetworksForAPersonsNetwork() {
        XCTAssertEqual(ConversationHTTP.networkIDs(for: "instagram"), ["instagram", "facebook"])
        XCTAssertEqual(ConversationHTTP.networkIDs(for: "messenger"), ["messenger", "facebook"])
        XCTAssertEqual(ConversationHTTP.networkIDs(for: "whatsapp"), ["whatsapp"])
    }

    func testDiscoveryRejectsForeignOriginBeforeSendingBearer() async throws {
        let http = http([("mautrix", 200, #"{"fi.mau.bridges":["https://foreign.example.org/bridge"]}"#)])
        let sources = await http.sources()
        XCTAssertTrue(sources.items.isEmpty)
        XCTAssertFalse(sources.problem.isEmpty)
        XCTAssertEqual(ConversationProtocol.paths().count, 1)
    }

    func testUnauthorizedDiscoveredBridgeDoesNotHideOtherAvailableAccounts() async throws {
        let http = http([
            ("mautrix", 200, #"{"fi.mau.bridges":["https://chat.example.org/a-denied","https://chat.example.org/b-available"]}"#),
            ("whoami", 401, #"{"error":"not authorized"}"#),
            ("whoami", 200, #"{"network":{"displayname":"signal","network_id":"signal"},"logins":[{"id":"login","name":"alice"}]}"#),
        ])
        let accounts = try await http.accounts()
        XCTAssertEqual(accounts.items.map(\.network), ["matrix", "signal"])
        XCTAssertEqual(accounts.items.first?.id, "matrix")
        XCTAssertFalse(accounts.problem.isEmpty)
        XCTAssertEqual(ConversationProtocol.paths().count, 3)
    }

    func testAllDiscoveredBridgesUnauthorizedStillReturnsAnAvailableSourceList() async throws {
        let http = http([
            ("mautrix", 200, #"{"fi.mau.bridges":["https://chat.example.org/denied"]}"#),
            ("whoami", 401, #"{"error":"not authorized"}"#),
        ])
        let accounts = try await http.accounts()
        XCTAssertEqual(accounts.items.map(\.id), ["matrix"])
    }

    func testRedirectDelegateRefusesSameOriginAndForeignRedirects() {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let original = URL(string: "https://chat.example.org/bridge")!
        let task = session.dataTask(with: original)
        let response = HTTPURLResponse(url: original, statusCode: 302, httpVersion: nil, headerFields: nil)!
        for destination in ["https://chat.example.org/other", "https://foreign.example.org/bridge"] {
            ConversationRedirects().urlSession(session, task: task, willPerformHTTPRedirection: response,
                newRequest: URLRequest(url: URL(string: destination)!)) { followed in
                    XCTAssertNil(followed)
                }
        }
    }

    private func source(path: String = "bridge", network: String = "whatsapp") -> ConversationSource {
        ConversationSource(base: URL(string: "https://chat.example.org/\(path)")!, login: "login/+1",
                           account: ConversationAccount(id: path, name: network, network: network))
    }

    private func http(_ replies: [(String, Int, String)]) -> ConversationHTTP {
        Self.http(replies, in: self)
    }

    static func http(_ replies: [(String, Int, String)], in test: XCTestCase) -> ConversationHTTP {
        ConversationProtocol.configure(replies)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ConversationProtocol.self]
        let transport = URLSession(configuration: config, delegate: ConversationRedirects(), delegateQueue: nil)
        test.addTeardownBlock { transport.invalidateAndCancel() }
        return ConversationHTTP(saved: SavedSession(userId: "@test:example.org", deviceId: "test",
                                                    homeserverUrl: "https://chat.example.org", accessToken: "fixture-token",
                                                    nativeSlidingSync: true), transport: transport)
    }

}


final class ConversationProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var replies: [(String, Int, String)] = []
    private static var requests: [String] = []

    static func configure(_ values: [(String, Int, String)]) {
        lock.withLock { replies = values; requests = [] }
    }
    static func paths() -> [String] { lock.withLock { requests } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let reply: (String, Int, String)? = Self.lock.withLock {
            Self.requests.append(request.url!.absoluteString)
            return Self.replies.isEmpty ? nil : Self.replies.removeFirst()
        }
        guard let reply else {
            XCTFail("unexpected conversation request")
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        XCTAssertTrue(request.url!.path.contains(reply.0))
        if reply.0 == "mautrix" { XCTAssertNil(request.value(forHTTPHeaderField: "Authorization")) }
        else {
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-token")
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems
            if reply.0 != "whoami" {
                XCTAssertEqual(query?.first(where: { $0.name == "login_id" })?.value, "login/+1")
            }
            XCTAssertEqual(query?.first(where: { $0.name == "user_id" })?.value, "@test:example.org")
            XCTAssertEqual(request.httpMethod, ["search_users", "create_dm"].contains(reply.0) ? "POST" : "GET")
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: reply.1, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.2.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
