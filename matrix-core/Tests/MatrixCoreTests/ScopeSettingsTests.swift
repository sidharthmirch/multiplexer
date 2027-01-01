@testable import MatrixCore
import XCTest

final class ScopeSettingsTests: XCTestCase {
    private func room(_ id: String, _ network: String = "signal") -> RoomSummary {
        var room = RoomSummary(id: id, name: id, isDirect: false, lastMessage: "", lastSenderName: "",
                               lastIsOwn: false, lastTimestamp: 0)
        room.network = network
        return room
    }

    func testGroupAvatarRequiresVisibleConfirmedGroupWithoutArtwork() throws {
        let empty = try ScopeSettings(json: nil)
        let hiddenLine = try ScopeSettings(json: #"{"number":{"whatsapp:123":{"inbox":"none"}}}"#)
        let mutedLine = try ScopeSettings(json: #"{"number":{"whatsapp:123":{"mute":"muted"}}}"#)
        var group = room("group", "whatsapp")
        XCTAssertFalse(empty.allowsGroupAvatar(group))
        group.isKindKnown = true
        XCTAssertTrue(empty.allowsGroupAvatar(group))
        XCTAssertTrue(mutedLine.allowsGroupAvatar(group))
        XCTAssertFalse(hiddenLine.allowsGroupAvatar(group))
        group.network = "signal"
        XCTAssertTrue(hiddenLine.allowsGroupAvatar(group))
        group.isDirect = true
        XCTAssertFalse(empty.allowsGroupAvatar(group))
        group.isDirect = false
        group.isOneToOne = true
        XCTAssertFalse(empty.allowsGroupAvatar(group))
        group.isOneToOne = false
        group.avatarName = "group.jpg"
        XCTAssertFalse(empty.allowsGroupAvatar(group))
        group.avatarName = ""
        group.isNumberHidden = true
        XCTAssertFalse(empty.allowsGroupAvatar(group))
        group.isNumberHidden = false
        group.isInboxHidden = true
        XCTAssertFalse(empty.allowsGroupAvatar(group))
        group.isInboxHidden = false
        group.foldedInto = "merge:group"
        XCTAssertFalse(empty.allowsGroupAvatar(group))
    }

    func testRoundTripPreservesMuteAndUnknownKeys() throws {
        let original = try ScopeSettings(json: """
        {"future":[1,true],"network":{"signal":{"inbox":"none","mute":"muted","color":"blue"},"other":{"new":2}}}
        """)
        let json = try original.changing(kind: "network", id: "signal", field: "inbox", value: "dms")
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSDictionary)
        XCTAssertEqual(root["future"] as? NSArray, [1, true] as NSArray)
        let network = try XCTUnwrap(root["network"] as? NSDictionary)
        XCTAssertEqual(network["other"] as? [String: Int], ["new": 2])
        XCTAssertEqual(network["signal"] as? [String: String], ["inbox": "dms", "mute": "muted", "color": "blue"])
        let answer = ScopeSettings.resolve(room("a"), settings: try ScopeSettings(json: json), labelsOf: [], spacesOf: [])
        XCTAssertEqual(answer.inbox, .dms)
        XCTAssertEqual(answer.mute, .muted)
    }

    func testDefaultClearsOnlyInboxAndKeepsReceiversPrivate() throws {
        let settings = try ScopeSettings(json: """
        {"number":{"whatsapp:123":{"inbox":"none"}},"network":{"whatsapp":{"inbox":"dms","mute":"muted","future":1}}}
        """)
        var chat = room("chat", "whatsapp")
        chat.isOneToOne = true
        chat.receiver = "123"
        XCTAssertEqual(settings.inboxOverrides(for: [chat]).filter { $0["kind"] == "number" },
                       [["kind": "number", "id": "chat", "mode": "none", "mute": "inherit"]])
        let cleared = try ScopeSettings(json: settings.changing(kind: "number", id: "whatsapp:123", field: "inbox", value: nil))
        XCTAssertEqual(ScopeSettings.resolve(chat, settings: cleared, labelsOf: [], spacesOf: []).inbox, .dms)
        XCTAssertEqual(try cleared.changing(kind: "network", id: "whatsapp", field: "inbox", value: nil),
                       #"{"network":{"whatsapp":{"future":1,"mute":"muted"}}}"#)
    }

    func testMuteOnlyChoiceUsesDefaultInboxAndClearsIndependently() throws {
        let settings = try ScopeSettings(json: #"{"label":{"family":{"mute":"unmuted"}}}"#)
        XCTAssertEqual(settings.inboxOverrides(for: []),
                       [["kind": "label", "id": "family", "mode": "default", "mute": "unmuted"]])
        XCTAssertEqual(try settings.changing(kind: "label", id: "family", field: "mute", value: nil), "{}")
    }

    func testChangesBeforeSyncKeepBothEditsAndReleaseOnEcho() throws {
        let state = ScopeStates()
        let empty = try ScopeSettings(json: nil)
        let first = try empty.changing(kind: "network", id: "signal", field: "inbox", value: "none")
        state.wrote(try ScopeSettings(json: first))
        let second = try state.value(stored: empty).changing(kind: "label", id: "work", field: "inbox", value: "all")
        let latest = try ScopeSettings(json: second)
        XCTAssertEqual(ScopeSettings.resolve(room("a"), settings: latest, labelsOf: [], spacesOf: []).inbox, .none)
        XCTAssertEqual(ScopeSettings.resolve(room("a"), settings: latest, labelsOf: ["work"], spacesOf: []).inbox, .all)
        state.wrote(latest)
        _ = state.value(stored: try ScopeSettings(json: """
        {"network": {"signal": {"inbox": "none"}}, "label": {"work": {"inbox": "all"}}}
        """))
        XCTAssertFalse(state.value(stored: empty).hasInbox("label"))
    }

    func testTiersAndIndependentTies() throws {
        let settings = try ScopeSettings(json: """
        {"network":{"whatsapp":{"inbox":"all","mute":"muted"}},
         "space":{"home":{"inbox":"dms","mute":"unmuted"}},
         "label":{"work":{"inbox":"none","mute":"muted"},"friends":{"inbox":"all"}},
         "number":{"whatsapp:123":{"inbox":"none"}}}
        """)
        var chat = room("a", "whatsapp")
        chat.isOneToOne = true
        func resolve(_ labels: [String], _ spaces: [String]) -> (inbox: ScopeSettings.Inbox, mute: ScopeSettings.Mute?) {
            ScopeSettings.resolve(chat, settings: settings, labelsOf: labels, spacesOf: spaces)
        }
        XCTAssertEqual(resolve([], []).inbox, .all)
        XCTAssertEqual(resolve(["work"], []).inbox, .none)
        XCTAssertEqual(resolve(["work"], ["home"]).inbox, .dms)
        XCTAssertEqual(resolve(["work", "friends"], ["home"]).inbox, .all)
        chat.receiver = "123"
        XCTAssertEqual(resolve(["friends"], ["home"]).inbox, .none)
        XCTAssertEqual(resolve(["work"], ["home"]).mute, .unmuted)
    }

    /// a chat whose space or number is not known yet reads as unmuted, and an unmuted chat loses its archive mark.
    func testOnlyScopesTheFirstAnswerDoesNotBringWaitForMoreChats() throws {
        for field in [#""inbox":"none""#, #""mute":"muted""#] {
            for kind in ["space", "number"] {
                XCTAssertTrue(try ScopeSettings(json: "{\"\(kind)\":{\"a\":{\(field)}}}").needsUnsyncedData, "\(kind) \(field)")
            }
            for kind in ["network", "label"] {
                XCTAssertFalse(try ScopeSettings(json: "{\"\(kind)\":{\"a\":{\(field)}}}").needsUnsyncedData, "\(kind) \(field)")
            }
        }
        // what an early list would do to a chat its space mutes, before and after the space is known.
        let settings = try ScopeSettings(json: #"{"space":{"home":{"mute":"muted"}}}"#)
        for (spaces, kept) in [([:], false), (["a": ["home"]], true)] as [([String: [String]], Bool)] {
            var chats = [room("a")]
            chats[0].lastTimestamp = 20
            chats[0].isMuted = GroupMute.desired(chats, settings: settings, labels: [], spaces: spaces, user: "@me:example.org",
                                                 current: .init()).muted.contains("a")
            var marks = ChatMarks(archived: ["a": 10])
            marks.dropReturned(chats)
            XCTAssertEqual(marks.archived["a"] != nil, kept)
        }
    }

    func testDMsPinsAndDeletedMemberships() throws {
        let settings = try ScopeSettings(json: """
        {"network":{"signal":{"inbox":"dms"},"matrix":{"inbox":"none"}},
         "label":{"gone":{"inbox":"none"}},"space":{"gone":{"inbox":"none"}}}
        """)
        var direct = room("dm")
        direct.isOneToOne = true
        var pin = room("pin", "matrix")
        pin.isPinned = true
        let rooms = [direct, pin, room("group"), room("unrelated", "other"), room("hidden", "matrix")]
        XCTAssertEqual(ScopeSettings.hiddenFromInbox(rooms, settings: settings, labels: [], spaces: [:]), ["group", "hidden"])
    }

    func testMergeResolvesEachMemberIndependently() throws {
        var left = room("left", "whatsapp")
        left.isOneToOne = true
        left.receiver = "123"
        let merge = ChatMerge(id: "pair", name: "", rooms: ["left", "right"], defaultRoom: "left")
        let rooms = MergeStore.fold([left, room("right")], [merge])
        func row(_ json: String, archived: Bool = false) throws -> RoomSummary {
            var chats = [left, room("right")]
            chats[0].lastTimestamp = 20
            chats[0].unreadCount = 5
            chats[1].lastTimestamp = 10
            chats[1].unreadCount = 1
            chats[1].isArchived = archived
            let hidden = ScopeSettings.hiddenFromInbox(chats, settings: try ScopeSettings(json: json),
                labels: [ChatLabel(id: "work", name: "Work", roomIds: ["right"])], spaces: ["left": ["home"]])
            for i in chats.indices { chats[i].isInboxHidden = hidden.contains(chats[i].id) }
            return MergeStore.fold(chats, [merge]).first { $0.id == merge.chatId }!
        }
        func hidden(_ json: String) throws -> Bool { try row(json).isInboxHidden }
        // Only the member the inbox would show by itself drives the row.
        let whatsapp = #"{"network":{"whatsapp":{"inbox":"none"}}}"#
        XCTAssertEqual(try row(whatsapp).unreadCount, 1)
        XCTAssertEqual(try row(whatsapp).opensRoom, "right")
        XCTAssertTrue(try row(whatsapp, archived: true).isInboxHidden)
        XCTAssertFalse(try hidden(#"{"network":{"signal":{"inbox":"none"}}}"#))
        XCTAssertFalse(try hidden(#"{"network":{"signal":{"inbox":"none"},"whatsapp":{"inbox":"all"}}}"#))
        XCTAssertFalse(try hidden(#"{"label":{"work":{"inbox":"none"}}}"#))
        XCTAssertFalse(try hidden(#"{"space":{"home":{"inbox":"none"}}}"#))
        XCTAssertFalse(try hidden(#"{"number":{"whatsapp:123":{"inbox":"none"}},"label":{"work":{"inbox":"all"}}}"#))
        XCTAssertTrue(try hidden(#"{"space":{"home":{"inbox":"none"}},"label":{"work":{"inbox":"none"}}}"#))
        for json in [
            #"{"network":{"whatsapp":{"mute":"muted"}}}"#,
            #"{"number":{"whatsapp:123":{"mute":"muted"}}}"#,
            #"{"space":{"home":{"mute":"muted"}}}"#,
        ] {
            let desired = GroupMute.desired(rooms, settings: try ScopeSettings(json: json), labels: [],
                                            spaces: ["left": ["home"]], user: "@me:example.org", current: .init())
            XCTAssertEqual(desired.muted, ["left"])
            XCTAssertFalse(desired.rooms.contains { $0.id.hasSuffix("right") })
        }
    }

    func testBulkVisibilityKeepsLegacyPinsAndPreservesIndependentFields() throws {
        let saved = try ScopeSettings(json: """
        {"number":{"whatsapp:123":{"inbox":"none","mute":"muted","future":7},"whatsapp:456":{"inbox":"all","mute":"unmuted"}},
        "space":{"home":{"inbox":"all"}}, "future":[1]}
        """)
        var a = room("a", "whatsapp")
        a.receiver = "123"
        a.isOneToOne = true
        a.isPinned = true
        var b = a
        b.id = "b"
        b.receiver = "456"
        b.isPinned = false
        var group = b
        group.id = "group"
        group.isOneToOne = false
        XCTAssertFalse(saved.hidesNumber(a))
        XCTAssertFalse(saved.hidesNumber(b))

        let hidden = try ScopeSettings(json: saved.changingNumberVisibility(keys: ["whatsapp:123", "whatsapp:456"],
                                                                              hidden: true, includePinned: false))
        XCTAssertFalse(hidden.hidesNumber(a))
        XCTAssertTrue(hidden.hidesNumber(b))
        XCTAssertFalse(hidden.hidesNumber(group))
        XCTAssertEqual(ScopeSettings.hiddenFromInbox([a, b, group], settings: hidden, labels: [],
                                                     spaces: ["b": ["home"]]), ["b"])
        let includingPins = try ScopeSettings(json: hidden.changingNumberVisibility(keys: ["whatsapp:123"],
                                                                                     hidden: true, includePinned: true))
        XCTAssertTrue(includingPins.hidesNumber(a))
        XCTAssertEqual(ScopeSettings.resolve(a, settings: includingPins, labelsOf: [], spacesOf: []).mute, .muted)
        XCTAssertEqual(ScopeSettings.resolve(b, settings: includingPins, labelsOf: [], spacesOf: []).mute, .unmuted)

        let restored = try includingPins.changingNumberVisibility(keys: ["whatsapp:123", "whatsapp:456"],
                                                                  hidden: false, includePinned: false)
        XCTAssertEqual(restored, #"{"future":[1],"number":{"whatsapp:123":{"future":7,"mute":"muted"},"whatsapp:456":{"inbox":"all","mute":"unmuted"}},"space":{"home":{"inbox":"all"}}}"#)
        XCTAssertFalse(try ScopeSettings(json: restored).hidesNumber(a))
        XCTAssertTrue(a.isPinned)
    }

    func testInvalidBatchCannotProduceAPartialDocumentAndSelectionsAreLoginScoped() throws {
        let original = try ScopeSettings(json: #"{"number":{"whatsapp:123":{"mute":"muted"},"whatsapp:456":1}}"#)
        XCTAssertThrowsError(try original.changingNumberVisibility(keys: ["whatsapp:123", "whatsapp:456"],
                                                                   hidden: true, includePinned: true))
        XCTAssertEqual(original.numberRule("whatsapp:123").inbox, "default")
        let a = NumberSelections()
        let b = NumberSelections()
        let id = a.handle(for: "whatsapp:123")
        XCTAssertEqual(a.handle(for: "whatsapp:123"), id)
        XCTAssertEqual(a.keys(for: [id]), ["whatsapp:123"])
        XCTAssertNotEqual(b.handle(for: "whatsapp:123"), id)
        XCTAssertTrue(b.keys(for: [id]).isEmpty)
    }
}
