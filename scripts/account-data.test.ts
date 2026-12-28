import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

const core = resolve(import.meta.dir, '../matrix-core/Sources/MatrixCore');
const source = (name: string) => readFileSync(join(core, name + '.swift'), 'utf8');
/** From the line holding `from` to the first line after it that is `}` at the same indentation. */
function block(name: string, from: string): string {
  const text = source(name), at = text.indexOf(from);
  if (at < 0) throw new Error(`Missing Swift block ${from} in ${name}`);
  const start = text.lastIndexOf('\n', at) + 1, indent = text.slice(start, start + text.slice(start).search(/\S/));
  const stop = text.indexOf(`\n${indent}}\n`, at);
  if (stop < 0) throw new Error(`Unclosed Swift block ${from} in ${name}`);
  return text.slice(start, stop + indent.length + 2).replace(/^(\s*)private /, '$1');
}

// the account's own change functions, on an account whose store is behind the server.
const fixture = () => `
import Foundation
${block('Bookmarks', 'public struct Bookmark:')}
${block('Bookmarks', 'struct Bookmarks:')}
${block('Bookmarks', 'struct SavedBookmark:').replace(/\n    \/\/\/ What the list shows of a message;[\s\S]*?(?=\n    init\?\(json)/, '')}
${block('Bookmarks', 'final class BookmarkStates:')}
${block('ChatActions', 'final class ChatStates:')}
${block('ChatActions', 'struct MarksNotSaved:')}
${block('ChatActions', 'func marksContent(')}
${block('ChatActions', 'func saveMarks(')}
${block('ChatActions', 'final class LateSaves:')}
${block('ChatInfo', 'enum CustomNames {')}
${block('ChatInfo', 'final class ChatInfoStates:')}
${block('ChatNumbers', 'enum ChatNumbers {')}
${block('MessageActions', 'struct EmojiUses:')}
${block('MessageActions', 'final class EmojiUseStates:')}

/// The sdk's push rules, which keep no rule here.
struct NotificationSettings: Sendable {
    enum Mode { case allMessages, mute }
    func getDefaultRoomNotificationMode(isEncrypted: Bool, isOneToOne: Bool) async -> Mode { .allMessages }
    enum Kind { case override }
    enum Tweak { case highlight(value: Bool) }
    enum Action { case setTweak(value: Tweak) }
    enum Value { case string(value: String) }
    enum Condition { case eventMatch(key: String, pattern: String), eventPropertyContains(key: String, value: Value) }
    func setCustomPushRule(ruleId: String, ruleKind: Kind, actions: [Action], conditions: [Condition]) async throws {}
    func setRoomNotificationMode(roomId: String, mode: Mode) async throws {
        if mode == .mute { Server.shared.muted.append(roomId) }
    }
    func restoreDefaultRoomNotificationMode(roomId: String) async throws {}
}
struct Room {
    enum Encryption { case notEncrypted }
    struct Info { var encryptionState = Encryption.notEncrypted, activeMembersCount = 2 }
    func roomInfo() async throws -> Info { Info() }
}
struct MediaTimeline: Sendable {}
public enum MatrixCoreError: Error { case noRoom(String), noMerge, notInMerge }
enum MatrixChange { case rooms, bookmarks, info(String) }

/// The server's account data, and what another device or a failure does to it.
final class Server: @unchecked Sendable {
    static let shared = Server()
    var events: [String: String] = [:]
    var muted: [String] = [], deleted: [String] = []
    var down = false
    /// The access token it takes, and how many reads it answered.
    var token = "t"
    var reads = 0
    /// What a proxy or a login page in front of the server answers instead of it.
    var foreign: (status: Int, body: String)?
}
final class FakeHomeserver: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "home.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let server = Server.shared, type = request.url!.lastPathComponent
        // the archive and delete marks are written without the sdk.
        if request.httpMethod == "PUT", let stream = request.httpBodyStream {
            stream.open()
            var body = Data(), bytes = [UInt8](repeating: 0, count: 4096)
            while case let n = stream.read(&bytes, maxLength: bytes.count), n > 0 { body.append(contentsOf: bytes[..<n]) }
            server.events[type] = String(decoding: body, as: UTF8.self)
        }
        if request.httpMethod == "DELETE" { server.deleted.append(type) }
        let content = server.events[type]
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
/// The sdk's client: its store is what the last sync brought, its writes go to the server.
final class Client: @unchecked Sendable {
    func userId() throws -> String { "@a:home.test" }
    var store: [String: String] = [:]
    var token = "t"
    /// A request of the sdk's own refreshes an expired token.
    func ignoredUsers() async throws -> [String] { token = Server.shared.token; return [] }
    func accountData(eventType: String) async throws -> String? { store[eventType] }
    /// How long a write waits, as the sdk does when the server limits its rate.
    var writeDelay: UInt64 = 0
    func setAccountData(eventType: String, content: String) async throws {
        try await Task.sleep(nanoseconds: writeDelay)
        Server.shared.events[eventType] = content
    }
}
final class MatrixAccount: @unchecked Sendable {
    let client = Client(), groupMuteSync = GroupMuteSync()
    let serverAccountData = ServerAccountData()
    let bookmarkStates = BookmarkStates(), chats = ChatStates(), infoStates = ChatInfoStates(), numberStates = ChatInfoStates()
    let reminderStates = ReminderStates(), mergeStates = MergeStates(), emojiUses = EmojiUseStates(), scopeStates = ScopeStates()
    var meanwhile: () -> Void = {}
    var syncHasAnswered = true
    func savedSession() throws -> SavedSession {
        SavedSession(userId: "@a:home.test", deviceId: "D", homeserverUrl: "https://home.test", accessToken: client.token,
                     refreshToken: nil, oauthData: nil, nativeSlidingSync: true)
    }
    func notify(_ change: MatrixChange) {}
    func rooms() async throws -> [RoomSummary] { meanwhile(); return [] }
    func roomsForSearch() async throws -> [RoomSummary] { [] }
    func startSync(timeout: TimeInterval) async throws {}
    func room(_ id: String, timeout: TimeInterval) async throws -> Room { Room() }
    func newestTimestamp(_ room: Room) async -> UInt64 { 9 }
    func notificationSettings() async -> NotificationSettings { NotificationSettings() }
    func groupMutes(_ rooms: [RoomSummary], settings: ScopeSettings, current: GroupMute.Snapshot) async throws -> GroupMute.Desired { fatalError() }
    // reads the push rules and the rooms before it saves the choice.
    func applyGroupMutes(_ settings: ScopeSettings, beforeWrites: () async throws -> Void = {}) async throws {
        meanwhile()
        try await beforeWrites()
    }
}
extension MatrixAccount {
${block('Bookmarks', 'private func currentBookmarks()')}
${block('Bookmarks', 'public func removeBookmark(')}
${block('Bookmarks', 'private func changeBookmarks(')}
${block('ChatActions', 'private func changeMarks(')}
${block('ChatActions', 'private func watchLateSaves()')}
${block('ChatActions', 'func chatMarks()')}
${block('ChatActions', 'public func mute(')}
${block('ChatActions', 'private func mayHaveUnmuteException(')}
${block('ChatActions', 'public func unmute(')}
    static func mentionRule(_ id: String) -> String { id }
${block('ChatActions', 'private func expecting(')}
${block('ScopeSettings', 'public func scopeSettings()')}
${block('ChatInfo', 'func writeName(')}
${block('Reminders', 'private func changeReminders(')}
${block('Reminders', 'public func reminders()')}
${block('Reminders', 'func fillReminders(')}
${block('Merges', 'private func changeMerges(')}
    static let recentEmojiType = "io.element.recent_emoji"
${block('MessageActions', 'private func changeEmojiUses(')}
${block('ScopeSettings', 'public func setScope(')}
${block('PushRulesServer', 'private func refreshScopes(')}
${block('PushRulesServer', 'public func clearGroupMutes()')}
}

/// One account data event: how to write it with some entries, read its entries, and add one
/// through the account's own change.
struct Value {
    var type: String
    var json: ([String]) -> String
    var entries: (String?) -> Set<String>
    var add: (MatrixAccount, String) async throws -> Void
}

func saved(_ id: String) -> SavedBookmark {
    SavedBookmark(roomId: "!r", eventId: id, sender: "@b:x", senderName: "B", body: "", kind: .text, fileName: "", timestamp: 1, savedAt: 2)
}
func merge(_ id: String) -> ChatMerge { ChatMerge(id: id, name: id, rooms: ["!a" + id, "!b" + id], defaultRoom: "!a" + id) }
func reminder(_ id: String) -> Reminder { Reminder(roomId: id, at: 2, setAt: 1) }
func names(_ type: String, _ states: @escaping (MatrixAccount) -> ChatInfoStates) -> Value {
    Value(type: type, json: { CustomNames.json(Dictionary(uniqueKeysWithValues: $0.map { ($0, "Name") })) },
          entries: { Set(CustomNames.names(json: $0).keys) },
          add: { try await $0.writeName(roomId: $1, key: $1, name: "Name", type: type, states: states($0)) })
}
func scopes(_ ids: [String], _ field: String, _ value: String) -> String {
    ids.reduce("{}") { json, id in try! ScopeSettings(json: json).changing(kind: "network", id: id, field: field, value: value) }
}
func scopeIds(_ json: String?) -> Set<String> {
    let root = try! JSONSerialization.jsonObject(with: Data((json ?? "{}").utf8)) as! [String: Any]
    return Set((root["network"] as? [String: Any] ?? [:]).keys)
}

let values: [String: Value] = [
    "bookmarks": Value(type: Bookmarks.type, json: { ids in var list = Bookmarks(); list.items = ids.map(saved); return list.json() },
                       entries: { Set(Bookmarks(json: $0).items.map(\\.eventId)) },
                       add: { account, id in try await account.changeBookmarks { $0.items.insert(saved(id), at: 0) } }),
    "marks": Value(type: ChatMarks.type, json: { ChatMarks(archived: Dictionary(uniqueKeysWithValues: $0.map { ($0, 1) })).json() },
                   entries: { Set(ChatMarks(json: $0).archived.keys) },
                   add: { account, id in try await account.changeMarks { $0.archived[id] = 1 } }),
    "names": names(CustomNames.type) { $0.infoStates },
    "numbers": names(ChatNumbers.type) { $0.numberStates },
    "reminders": Value(type: ReminderStore.type, json: { ReminderStore.json(Dictionary(uniqueKeysWithValues: $0.map { ($0, reminder($0)) })) },
                       entries: { Set(ReminderStore.reminders(json: $0).keys) },
                       add: { account, id in try await account.changeReminders { $0[id] = reminder(id) } }),
    "merges": Value(type: MergeStore.type, json: { MergeStore.json($0.map(merge)) },
                    entries: { Set(MergeStore.merges(json: $0).map(\\.id)) },
                    add: { account, id in try await account.changeMerges { $0.append(merge(id)) } }),
    "emojis": Value(type: MatrixAccount.recentEmojiType,
                    json: { ids in var uses = EmojiUses(); ids.forEach { uses.add($0) }; return uses.json() },
                    entries: { Set(EmojiUses(json: $0).frequent(limit: 100)) },
                    add: { account, id in try await account.changeEmojiUses { $0.add(id) } }),
    "scopes": Value(type: ScopeSettings.type, json: { scopes($0, "inbox", "none") }, entries: scopeIds,
                    add: { try await $0.setScope(kind: "network", id: $1, field: "inbox", value: "none") }),
]

@main struct Check {
    static func main() async throws {
        URLProtocol.registerClass(FakeHomeserver.self)
        let server = Server.shared, account = MatrixAccount()
        var lost: [String] = []
        func check(_ what: String, _ type: String, _ entries: (String?) -> Set<String>, _ wanted: Set<String>) {
            let gone = wanted.subtracting(entries(server.events[type]))
            if !gone.isEmpty { lost.append(what + " lost " + gone.sorted().joined(separator: ",")) }
        }
        switch CommandLine.arguments[1] {
        case "mute":
            // synced rules with only another chat's exception: the server's rules are not asked for.
            account.client.store["m.push_rules"] = String(decoding: try JSONSerialization.data(withJSONObject: ["global": ["override": [
                ["rule_id": GroupMute.unmutePrefix + "!b", "enabled": true, "actions": [], "conditions": [GroupMute.roomMatch("!b")]] as [String: Any],
            ], "room": []]]), as: UTF8.self)
            server.down = true
            try await account.mute(roomId: "!a")
            if server.reads != 0 || server.muted != ["!a"] { lost.append("ordinary mute needed push rules or skipped the SDK") }
        case "mute-active", "mute-reset", "mute-leftover", "mute-unstored", "mute-unanswered":
            let id = GroupMute.unmutePrefix + "!a"
            let rules = ["!a", "!b"].map { room in
                ["rule_id": GroupMute.unmutePrefix + room, "enabled": true, "actions": [],
                 "conditions": [GroupMute.roomMatch(room)]] as [String: Any]
            }
            let data = try JSONSerialization.data(withJSONObject: ["global": ["override": rules, "room": []]])
            server.events["pushrules"] = String(decoding: data, as: UTF8.self)
            server.events[id] = "{}"
            switch CommandLine.arguments[1] {
            case "mute-active": account.client.store[ScopeSettings.type] = scopes(["net"], "mute", "muted")
            case "mute-reset": try? await account.groupMuteSync.reconcile(reset: true) { throw URLError(.timedOut) }
            case "mute-leftover": account.client.store["m.push_rules"] = server.events["pushrules"]
            // no rules stored yet: only the server knows of the exception.
            case "mute-unstored": break
            // the stored rules are an earlier launch's, from before the exception.
            default:
                account.client.store["m.push_rules"] = #"{"global": {"override": [], "room": []}}"#
                account.syncHasAnswered = false
            }
            try await account.mute(roomId: "!a")
            if server.deleted != [id] || server.muted != ["!a"] { lost.append("mute failed to remove just its own exception") }
        case "removed-elsewhere":
            // the list still shows a bookmark another device removed: removing it updates the list.
            account.client.store[Bookmarks.type] = values["bookmarks"]!.json(["old"])
            server.events[Bookmarks.type] = values["bookmarks"]!.json([])
            try await account.removeBookmark(roomId: "!r", eventId: "old")
            let shown = account.bookmarkStates.value(stored: Bookmarks(json: account.client.store[Bookmarks.type]))
            if !shown.items.isEmpty { lost.append("a removed bookmark still shows") }
        case "done-elsewhere":
            // another device already did it, and this one's store does not know: the list takes the server's.
            for name in ["marks", "reminders", "merges", "scopes"] {
                account.client.store[values[name]!.type] = name == "scopes" ? scopes(["old"], "mute", "muted") : values[name]!.json(["old"])
                server.events[values[name]!.type] = values[name]!.json([])
            }
            try await account.changeMarks { $0.archived["old"] = nil }
            try await account.changeReminders { $0["old"] = nil }
            try await account.changeMerges { $0.removeAll { $0.id == "old" } }
            try await account.clearGroupMutes()
            let store = account.client.store
            if !account.chats.marks(stored: ChatMarks(json: store[ChatMarks.type])).archived.isEmpty { lost.append("an unarchived chat still shows archived") }
            if await !account.reminders().isEmpty { lost.append("a cleared reminder still shows") }
            if !account.mergeStates.merges(stored: MergeStore.merges(json: store[MergeStore.type])).isEmpty { lost.append("a merge taken apart still shows") }
            if try account.scopeStates.value(stored: ScopeSettings(json: store[ScopeSettings.type])).hasMutes { lost.append("a group mute reset still mutes") }
        case "space-saved":
            // a chat just added to a space, which no group mute follows: a failed read must not say it was not.
            account.client.store[ScopeSettings.type] = scopes(["old"], "mute", "muted")
            server.down = true
            do { try await account.refreshScopes(kind: "space", deletedLabel: nil) } catch { lost.append("a saved space change failed") }
        case "together":
            // three changes at one moment, the first held by the server's rate limit.
            for (name, value) in values {
                server.events[value.type] = value.json(["old"])
                account.client.writeDelay = 100_000_000
                async let first: Void = value.add(account, "1")
                async let second: Void = value.add(account, "2")
                async let third: Void = value.add(account, "3")
                _ = try await (first, second, third)
                check(name, value.type, value.entries, ["old", "1", "2", "3"])
            }
        case "unmute":
            // another device took the chat out of the archive: unmuting it here does not put it back.
            let marks = values["marks"]!
            account.client.store[marks.type] = marks.json(["old", "kept"])
            server.events[marks.type] = marks.json(["kept"])
            try await account.unmute(roomId: "old")
            if marks.entries(server.events[marks.type]) != ["kept"] { lost.append("an unmute archived the chat again") }
            // an archived one stays archived through the messages that came while it was muted.
            try await account.unmute(roomId: "kept")
            if ChatMarks(json: server.events[marks.type]).archived["kept"] != 9 { lost.append("an unmute left an old archive mark") }
        case "busy-list":
            // a reminder answered here that another device already cleared: every refresh of the list finds it.
            account.client.store[ReminderStore.type] = values["reminders"]!.json(["old"])
            server.events[ReminderStore.type] = values["reminders"]!.json([])
            for _ in 0..<20 {
                var rooms = [RoomSummary(id: "old", name: "", isDirect: true, lastMessage: "", lastSenderName: "", lastIsOwn: true, lastTimestamp: 5)]
                await account.fillReminders(&rooms)
                if rooms[0].reminderAt != nil { lost.append("an answered reminder shows") }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            try await Task.sleep(nanoseconds: 200_000_000)
            if server.reads != 1 { lost.append("20 refreshes read the server \\(server.reads) times") }
        case "slow-mute":
            // another device changes while a mute reads the push rules and rooms.
            let type = ScopeSettings.type
            server.events[type] = scopes(["old"], "mute", "muted")
            account.meanwhile = { server.events[type] = scopes(["old", "other"], "mute", "muted") }
            try await account.setScope(kind: "network", id: "mine", field: "mute", value: "muted")
            check("a mute", type, scopeIds, ["old", "other", "mine"])
        case "slow-rooms":
            // another device archives while the marks' change reads the rooms.
            let value = values["marks"]!
            server.events[value.type] = value.json(["old"])
            account.meanwhile = { server.events[value.type] = value.json(["old", "other"]) }
            try await value.add(account, "mine")
            check("an archive", value.type, value.entries, ["old", "other", "mine"])
        case "expired-token":
            let value = values["reminders"]!
            server.events[value.type] = value.json(["old"])
            server.token = "refreshed"
            try await value.add(account, "mine")
            check("a change with an expired token", value.type, value.entries, ["old", "mine"])
        case "foreign-answers":
            for (name, value) in values {
                let kept = value.json(["old"])
                server.events[value.type] = kept
                for answer in [(200, "<html>Sign in to this Wi-Fi</html>"), (200, ""), (200, "[]"), (404, "<html>Not found</html>"),
                               (404, #"{"errcode": "M_UNRECOGNIZED"}"#)] {
                    server.foreign = answer
                    do { try await value.add(account, "mine"); lost.append("\\(name): \\(answer) did not fail") } catch {}
                    if server.events[value.type] != kept { lost.append("\\(name): \\(answer) replaced the event") }
                }
                // no event yet, and one that is empty.
                server.foreign = nil
                for none in [nil, "{}"] {
                    server.events[value.type] = none
                    try await value.add(account, "mine")
                    check("\\(name): the first change of all", value.type, value.entries, ["mine"])
                }
            }
        case "newer-version":
            // what a newer version of the app adds, beside and in the entries, stays.
            func object(_ json: String?) -> [String: Any] { try! JSONSerialization.jsonObject(with: Data(json!.utf8)) as! [String: Any] }
            func text(_ object: [String: Any]) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self) }
            for (name, value) in values {
                var content = object(value.json(["old"]))
                content["later"] = ["key": 1]
                for (key, entries) in content where key != "later" {
                    if var list = entries as? [[String: Any]] {
                        for i in list.indices { list[i]["later"] = 1 }
                        content[key] = list
                    } else if var map = entries as? [String: Any] {
                        for (id, entry) in map { if var entry = entry as? [String: Any] { entry["later"] = 1; map[id] = entry } }
                        // an entry of a kind this version cannot read.
                        if name != "scopes" { map["unread"] = ["kind": "later"] }
                        content[key] = map
                    }
                }
                server.events[value.type] = text(content)
                try await value.add(account, "mine")
                check("\\(name)", value.type, value.entries, ["old", "mine"])
                let after = object(server.events[value.type])
                if after["later"] == nil { lost.append("\\(name) lost a newer key") }
                for (key, entries) in content where key != "later" {
                    for (id, entry) in entries as? [String: Any] ?? [:]
                    where !((after[key] as! [String: Any])[id] as? NSObject == entry as? NSObject) { lost.append("\\(name) lost a newer \\(id)") }
                    for entry in entries as? [[String: Any]] ?? []
                    where !(after[key] as! [NSObject]).contains(entry as NSObject) { lost.append("\\(name) lost a newer entry's key") }
                }
                // entries kept in a way this version cannot read: the change fails.
                for later: Any in ["v2", [["v2": 1]]] {
                    let kept = text(Dictionary(uniqueKeysWithValues: content.map { ($0.key, $0.key == "later" ? $0.value : later) }))
                    if later is [Any], !(content.values.contains { $0 is [Any] }) { continue }
                    server.events[value.type] = kept
                    do { try await value.add(account, "mine") } catch {}
                    if name != "scopes", server.events[value.type] != kept { lost.append("\\(name) replaced entries it cannot read") }
                }
            }
            // a changed merge keeps its newer keys, and removing what is there still works.
            server.events[MergeStore.type] = #"{"merges": [{"id": "a", "name": "", "rooms": ["!1", "!2"], "default": "!1", "later": 1}, {"id": "b", "name": "", "rooms": ["!3", "!4"], "default": "!3"}]}"#
            try await account.changeMerges { $0[0].defaultRoom = "!2"; $0.remove(at: 1) }
            let merges = object(server.events[MergeStore.type])["merges"] as! [[String: Any]]
            if merges.count != 1 || merges[0]["default"] as? String != "!2" || merges[0]["later"] == nil { lost.append("a changed merge: \\(merges)") }
            server.events[ReminderStore.type] = values["reminders"]!.json(["old", "other"])
            try await account.changeReminders { $0["old"] = nil }
            if values["reminders"]!.entries(server.events[ReminderStore.type]) != ["other"] { lost.append("a cleared reminder stayed") }
        case "clear-mutes":
            let type = ScopeSettings.type
            account.client.store[type] = scopes(["old"], "mute", "muted")
            server.events[type] = scopes(["old", "other"], "mute", "muted")
            try await account.clearGroupMutes()
            check("clearing mutes", type, scopeIds, ["old", "other"])
        case let name:
            let value = values[name]!
            // the store is behind: another device has added since its last sync.
            account.client.store[value.type] = value.json(["old"])
            server.events[value.type] = value.json(["old", "other"])
            try await value.add(account, "mine")
            check("the first change", value.type, value.entries, ["old", "other", "mine"])
            // and adds again right after this device's own write.
            server.events[value.type] = value.json(value.entries(server.events[value.type]).sorted() + ["late"])
            try await value.add(account, "next")
            check("the next change", value.type, value.entries, ["old", "other", "mine", "late", "next"])
            // a server that cannot be read gets no write.
            server.down = true
            let before = server.events[value.type]
            do { try await value.add(account, "offline"); lost.append("a change with no server read did not fail") } catch {}
            if server.events[value.type] != before { lost.append("a change with no server read was written") }
        }
        if !lost.isEmpty {
            FileHandle.standardError.write(Data(lost.joined(separator: "; ").utf8))
            exit(1)
        }
    }
}
`;

test('a change of account data keeps what other devices saved since the last sync', () => {
  const directory = mkdtempSync(join(tmpdir(), 'mux-account-data-'));
  try {
    const main = join(directory, 'Fixture.swift'), binary = join(directory, 'check');
    writeFileSync(main, fixture());
    const sources = ['AccountData', 'RoomSummary', 'ChatActions', 'Reminders', 'Merges', 'ScopeSettings', 'SavedSession', 'RoomName',
      'RoomNetwork', 'Labels', 'GroupMute', 'PushRulesServer', 'PhoneNumber', 'NumberMask', 'MessageExpiry', 'MessageWindow']
      .map(name => join(core, name + '.swift'));
    const compile = Bun.spawnSync(['swiftc', '-parse-as-library', '-D', 'MATRIX_CORE_PURE_TESTS', main, ...sources, '-o', binary]);
    if (compile.exitCode !== 0) throw new Error(compile.stderr.toString());
    const failures = ['bookmarks', 'marks', 'names', 'numbers', 'reminders', 'merges', 'emojis', 'scopes', 'clear-mutes', 'removed-elsewhere', 'slow-mute', 'slow-rooms',
      'expired-token', 'foreign-answers', 'newer-version',
      'done-elsewhere', 'busy-list', 'mute-active', 'mute-reset', 'mute-leftover', 'mute-unstored', 'mute-unanswered', 'mute', 'unmute', 'space-saved', 'together']
      .flatMap(name => {
        const run = Bun.spawnSync([binary, name], { timeout: 20_000 });
        return run.exitCode === 0 ? [] : [`${name}: ${run.stderr.toString() || 'exit ' + run.exitCode}`];
      });
    expect(failures).toEqual([]);
  } finally { rmSync(directory, { recursive: true, force: true }); }
}, 120_000);
