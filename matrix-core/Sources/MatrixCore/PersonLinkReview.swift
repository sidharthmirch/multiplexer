#if !MATRIX_CORE_PURE_TESTS
import Foundation

private struct ReviewEndpoints {
    struct Entry {
        let room: RoomSummary
        let key: String
        let contact: ContactIdentityIndex.Result

        var member: PersonLinkState.Member { .init(endpoint: key, room: room.id) }
        var card: BookContact? {
            if case .matched(let match) = contact { return match.contact }
            return nil
        }
    }

    let rooms: [RoomSummary]
    let entries: [String: Entry]
    let revision: Int
    private let contacts: PersonEndpoints

    init(_ rooms: [RoomSummary], contacts: ContactBook, includeHidden: Bool = false) {
        self.rooms = rooms
        let (index, revision) = contacts.identitySnapshot()
        self.revision = revision
        self.contacts = index
        entries = Dictionary(rooms.compactMap { room in
            index.endpoint(for: room, includeHidden: includeHidden).map {
                (room.id, Entry(room: room, key: DevicePersonLinks.key($0.identity), contact: $0.contact))
            }
        }, uniquingKeysWith: { first, _ in first })
    }

    func emailCard(_ email: String) -> String? { contacts.card(forEmail: email) }

    func matchingEmail(_ card: String, state: PersonLinkState?) -> [String] {
        var ids = Set(entries.values.filter { $0.card?.id == card }.map(\.room.id))
        for link in state?.links ?? [] where link.members.contains(where: { ids.contains($0.room) && entries[$0.room]?.member == $0 }) {
            for member in link.members where entries[member.room]?.member == member { ids.insert(member.room) }
        }
        var seen = Set<String>()
        return rooms.compactMap { room in
            guard ids.contains(room.id) else { return nil }
            let id = room.foldedInto.map { MergeStore.prefix + $0 } ?? room.id
            return seen.insert(id).inserted ? id : nil
        }
    }

    func suggestions(_ state: PersonLinkState, dismissed: Bool = false) -> [MergeSuggestion] {
        let linked = Set(state.links.flatMap { $0.members.map(\.endpoint) })
        let candidates = entries.values.compactMap { entry -> MergeSuggestions.Candidate? in
            guard entry.room.foldedInto == nil, !linked.contains(entry.key), let card = entry.card else { return nil }
            return .init(room: entry.room, key: entry.key, contact: card)
        }
        return MergeSuggestions.groups(candidates, state: state, dismissed: dismissed)
    }

    func select(_ ids: [String]) throws -> [Entry] {
        let selected = ids.compactMap { entries[$0] }
        guard ids.count >= 2, ids.count == selected.count, Set(selected.map(\.key)).count == ids.count else {
            throw PersonLinkError.changed
        }
        return selected
    }
}

extension MatrixAccount {
    public static func isContactEmail(_ query: String) -> Bool { ContactIdentityIndex.email(query) != nil }

    public func personLinkReview(anchor: String, query: String) async throws -> PersonLinkReview {
        let listed = try await roomsForSearch()
        let rooms = try await currentNumberVisibility(listed)
        let merges = await merges()
        try checkLogin()
        let found = ReviewEndpoints(rooms, contacts: contactBook)
        let state = try personLinks.read()
        let visible = Dictionary(rooms.filter { !$0.isHidden && !$0.isNumberHidden }.map { ($0.id, $0) },
                                 uniquingKeysWith: { first, _ in first })
        let email = ContactIdentityIndex.email(query)
        let emailCard = email.flatMap(found.emailCard)
        let text = SearchIndex.fold(query).trimmingCharacters(in: .whitespacesAndNewlines)
        func matches(_ name: String, _ ids: [String], _ merge: String = "") -> Bool {
            guard anchor.isEmpty || anchor == merge || ids.contains(anchor) else { return false }
            if email != nil {
                guard let emailCard else { return false }
                return ids.contains { found.entries[$0]?.card?.id == emailCard }
            }
            return text.isEmpty || SearchIndex.fold(name).contains(text) || ids.contains { id in
                guard let room = visible[id] else { return false }
                return [room.nameBeforeContacts ?? room.name, room.roomName].contains { SearchIndex.fold($0).contains(text) }
            }
        }
        var linked: [LinkedPerson] = []
        var usedMerges = Set<String>()
        for link in state.links {
            let members = link.members.compactMap { found.entries[$0.room]?.member == $0 ? $0.room : nil }
            let merge = merges.first { $0.id == link.id || Set($0.rooms) == Set(link.members.map(\.room)) }
            let mergeId = merge?.chatId ?? ""
            let inboxID = merge?.chatId ?? MergeStore.prefix + link.id
            guard let first = members.first, let room = visible[first] else {
                if anchor.isEmpty && query.isEmpty && merge == nil {
                    linked.append(LinkedPerson(id: link.id, name: "Unavailable Chats", rooms: [], merge: ""))
                }
                continue
            }
            if let merge { usedMerges.insert(merge.id) }
            var name = room.nameBeforeContacts ?? room.name
            let cards = members.compactMap { found.entries[$0]?.card }
            if cards.count == members.count, let card = cards.first, cards.allSatisfy({ $0.id == card.id }),
               let local = RoomName.visible(card.name), !room.hasExplicitIMessageRoomName,
               room.nameBeforeContacts != nil || room.roomName == room.name {
                name = local
            }
            if matches(name, members, inboxID) {
                linked.append(LinkedPerson(id: link.id, name: name, rooms: members, merge: mergeId))
            }
        }
        for merge in merges where !usedMerges.contains(merge.id) {
            let members = merge.rooms.filter { visible[$0] != nil }
            guard let room = visible[merge.defaultRoom] ?? members.first.flatMap({ visible[$0] }) else { continue }
            let name = merge.name.isEmpty ? room.nameBeforeContacts ?? room.name : merge.name
            if matches(name, members, merge.chatId) {
                linked.append(LinkedPerson(id: merge.chatId, name: name, rooms: members, merge: merge.chatId))
            }
        }
        let suggestions = found.suggestions(state).filter { matches($0.name, $0.rooms) }
        let dismissed = found.suggestions(state, dismissed: true).filter { matches($0.name, $0.rooms) }
        let emailRooms = emailCard.map { found.matchingEmail($0, state: state) } ?? []
        let localMembers = Set(state.links.filter { link in
            link.members.allSatisfy { found.entries[$0.room]?.member == $0 } &&
                merges.allSatisfy { Set($0.rooms).isDisjoint(with: link.members.map(\.room)) }
        }.flatMap { $0.members.map(\.room) })
        return try contactBook.confirmIdentity(found.revision) {
            PersonLinkReview(suggestions: suggestions, linked: linked, dismissed: dismissed,
                eligible: rooms.filter { ($0.foldedInto == nil || localMembers.contains($0.id)) && found.entries[$0.id] != nil }.map(\.id),
                emailRooms: emailRooms)
        }
    }

    /// Email lookup uses the authorized card on verified routes. No email becomes a destination.
    func roomsForContactEmail(_ query: String, in rooms: [RoomSummary]) -> [String]? {
        guard let email = ContactIdentityIndex.email(query) else { return nil }
        let found = ReviewEndpoints(rooms, contacts: contactBook)
        guard let card = found.emailCard(email) else { return [] }
        let matching = found.matchingEmail(card, state: try? personLinks.read())
        return (try? contactBook.confirmIdentity(found.revision) { matching }) ?? []
    }

    public func changePersonLink(_ action: String, rooms ids: [String], defaultRoom: String,
                                 linkId: String, suggested: Bool) async throws -> PersonLinkChange {
        try await personLinks.writes.run {
            try self.checkLogin()
            var state = try self.personLinks.read()
            if action == "unlink" {
                let local = state.links.first { $0.id == linkId }
                guard local != nil || linkId.hasPrefix(MergeStore.prefix) else { throw PersonLinkError.changed }
                let lookedForMerge = try await self.removePersonMerge(linkId: linkId, local: local)
                try self.checkLogin()
                if local != nil {
                    state.unlink(linkId)
                    do { try self.savePersonLinkState(state) }
                    catch {
                        return PersonLinkChange(id: linkId, problem: lookedForMerge
                            ? "The chats are separate. The link is still saved on this device. Try unlinking again."
                            : "The link is still saved on this device. Try unlinking again.")
                    }
                    self.notify(.rooms)
                }
                return PersonLinkChange(id: "", problem: "")
            }

            // Rebuild joined rooms and their visibility instead of trusting the open sheet.
            let joined = try await self.storedRooms()
            let rooms = try await self.currentNumberVisibility(joined)
            try self.checkLogin()
            let found = ReviewEndpoints(rooms, contacts: self.contactBook)
            let selected = try found.select(ids)
            let members = selected.map(\.member)
            let sameCard = selected.first?.card.map { card in selected.allSatisfy { $0.card?.id == card.id } } ?? false
            let sameLink = state.links.contains { link in
                link.members.count == members.count && members.allSatisfy(link.members.contains)
            }
            let keys = selected.map(\.key)
            if action == "dismiss" || action == "undo" {
                guard sameCard, !sameLink, selected.allSatisfy({ $0.room.foldedInto == nil }) else { throw PersonLinkError.changed }
                state.keepSeparate(keys, dismissed: action == "dismiss")
                try self.contactBook.confirmIdentity(found.revision) { try self.savePersonLinkState(state) }
                self.notify(.rooms)
                return PersonLinkChange(id: "", problem: "")
            }

            guard action == "link" || action == "merge",
                  sameLink || selected.allSatisfy({ $0.room.foldedInto == nil }),
                  !suggested || sameLink || (sameCard && Set(selected.map(\.room.network)).count >= 2 &&
                      keys.allSatisfy { a in keys.allSatisfy { !state.isDismissed(a, $0) } }) else {
                throw PersonLinkError.changed
            }
            let link = try state.link(members)
            if !sameLink { state.setInboxDefaults(link.id, room: defaultRoom) }
            if action == "merge" { state.markMerge(link.id, attempted: true) }
            if !sameLink || (action == "merge" && link.attemptedMerge != true) {
                try self.contactBook.confirmIdentity(found.revision) { try self.savePersonLinkState(state) }
                self.notify(.rooms)
            }
            if action == "merge" {
                do { try await self.mergeLinkedPerson(link, defaultRoom: defaultRoom) }
                catch {
                    return PersonLinkChange(id: link.id, problem: "The contact is linked on this device. The merge couldn’t be confirmed. Try again.")
                }
            }
            return PersonLinkChange(id: link.id, problem: "")
        }
    }

    private func mergeLinkedPerson(_ link: PersonLinkState.Link, defaultRoom: String) async throws {
        try await changeMerges { all in
            try self.checkLogin()
            try MergeStore.addLinked(link, defaultRoom: defaultRoom, to: &all)
        }
    }

    func updateLinkedChat(_ id: String, defaultRoom: String?, alwaysReplyOnDefault: Bool?) async throws -> Bool {
        let result = try await personLinks.writes.run {
            let synced = await self.merges()
            if synced.contains(where: { $0.id == id || $0.chatId == id }) {
                return PersonLinkChange(id: "", problem: "")
            }
            var state = try self.personLinks.read()
            guard let link = state.links.first(where: { $0.id == id || MergeStore.prefix + $0.id == id }) else {
                return PersonLinkChange(id: "", problem: "")
            }
            let rooms = try await self.roomsForSearch()
            guard let group = self.deviceLinkedChats(state.links, alongside: synced, rooms: rooms, loading: false)
                .first(where: { $0.id == link.id }) else { throw MatrixCoreError.noMerge }
            if let defaultRoom {
                let current = try await self.currentNumberVisibility(rooms.filter { $0.id == defaultRoom })
                guard group.rooms.contains(defaultRoom), current.first?.isNumberHidden == false else {
                    throw MatrixCoreError.notInMerge
                }
            }
            state.setInboxDefaults(link.id, room: defaultRoom, always: alwaysReplyOnDefault)
            try self.savePersonLinkState(state)
            self.notify(.rooms)
            return PersonLinkChange(id: link.id, problem: "")
        }
        return !result.id.isEmpty
    }

    private func removePersonMerge(linkId: String, local: PersonLinkState.Link?) async throws -> Bool {
        let merges = await merges()
        let ids = Set(local?.members.map(\.room) ?? [])
        guard local == nil || local?.attemptedMerge == true ||
              merges.contains(where: { $0.id == linkId || Set($0.rooms) == ids }) else { return false }
        try await changeMerges { all in
            try self.checkLogin()
            all.removeAll { $0.id == linkId || $0.chatId == linkId || Set($0.rooms) == ids }
        }
        return true
    }

    public func unmergeKeepingPerson(_ id: String) async throws {
        _ = try await personLinks.writes.run {
            let merge = await self.merges().first { $0.chatId == id || $0.id == id }
            try self.checkLogin()
            let before = try self.personLinks.read()
            var state = before
            let mergeRooms = Set(merge?.rooms ?? [])
            let existing = state.links.first {
                $0.id == id || MergeStore.prefix + $0.id == id || Set($0.members.map(\.room)) == mergeRooms
            }
            var retained = existing
            if retained == nil, let merge {
                let rooms = (try? await self.storedRooms()) ?? []
                if let endpoints = try? ReviewEndpoints(rooms, contacts: self.contactBook, includeHidden: true).select(merge.rooms) {
                    retained = try? state.link(endpoints.map(\.member))
                }
            }
            if let retained {
                state.separateInbox(retained.id)
            }
            if state != before {
                try self.savePersonLinkState(state)
                self.notify(.rooms)
            }
            if merge != nil || existing == nil {
                try await self.unmerge(id)
            } else if let existing, existing.attemptedMerge == true {
                _ = try await self.removePersonMerge(linkId: existing.id, local: existing)
            }
            if let retained, retained.attemptedMerge == true {
                state.markMerge(retained.id, attempted: false)
                try? self.savePersonLinkState(state)
            }
            return PersonLinkChange(id: "", problem: "")
        }
    }
}
#endif
