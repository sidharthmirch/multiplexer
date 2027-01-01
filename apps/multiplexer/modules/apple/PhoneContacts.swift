import Contacts
import Foundation

// only the opt-in bit is persisted. contact values live in memory and never enter account data.
@MainActor final class PhoneContacts {
    private let store = CNContactStore()
    private var book: [BookContact]?
    private var bookAccess = ContactsAccess.none
    private var dirty = true
    private var revision = 0
    var searchGeneration: Int { revision }
    private var preferenceRevision = 0
    private var observers: [NSObjectProtocol] = []
    private let key = "phone-contacts-enabled"
    var changed: (() -> Void)?

    init() {
        observers.append(NotificationCenter.default.addObserver(forName: .CNContactStoreDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.invalidate(contactsChanged: true) }
        })
    }
    deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    // the change of a limited selection comes as a change of the contacts.
    func invalidate(contactsChanged: Bool = false) {
        invalidateBook(clear: !canRead || contactsChanged || mustForgetBook())
        changed?()
    }
    private func invalidateBook(clear: Bool) {
        revision += 1
        dirty = true
        guard clear else { return }
        book = nil
        if appliedBook != nil {
            applied?.setAddressBook(nil)
            appliedBook = nil
        }
    }
    private static func isLimited(_ status: CNAuthorizationStatus) -> Bool {
        #if os(iOS)
        if #available(iOS 18, *) { return status == .limited }
        #endif
        return false
    }
    private var access: ContactsAccess {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        return status == .authorized ? .full : Self.isLimited(status) ? .limited : .none
    }
    private var allowed: Bool { access != .none }
    private func mustForgetBook() -> Bool {
        book != nil && bookAccess.mustForgetBook(now: access, contactsChanged: false)
    }
    private var canRead: Bool { UserDefaults.standard.bool(forKey: key) && allowed }

    func update(_ enabled: Bool?) async throws {
        if let enabled {
            preferenceRevision += 1
            let choice = preferenceRevision
            if enabled && CNContactStore.authorizationStatus(for: .contacts) == .notDetermined {
                invalidateBook(clear: true)
                _ = try await store.requestAccess(for: .contacts)
                guard preferenceRevision == choice else { return }
            }
            let canEnable = enabled && allowed
            UserDefaults.standard.set(canEnable, forKey: key)
            invalidateBook(clear: !canEnable || mustForgetBook())
            guard canEnable else { return }
        } else if !canRead {
            if book != nil { invalidateBook(clear: true) }
            return
        } else if mustForgetBook() {
            invalidateBook(clear: true)
        }
        guard dirty else { return }
        let readingRevision = revision, readingAccess = access
        let read = await Task.detached {
            var values: [BookContact] = []
            let request = CNContactFetchRequest(keysToFetch: [CNContactIdentifierKey as CNKeyDescriptor,
                CNContactFormatter.descriptorForRequiredKeys(for: .fullName), CNContactPhoneNumbersKey as CNKeyDescriptor,
                CNContactEmailAddressesKey as CNKeyDescriptor])
            try CNContactStore().enumerateContacts(with: request) { contact, _ in
                let phones = contact.phoneNumbers.map { $0.value.stringValue }
                let emails = contact.emailAddresses.map { $0.value as String }
                let name = CNContactFormatter.string(from: contact, style: .fullName) ?? phones.first ?? ""
                if !name.isEmpty || !emails.isEmpty {
                    values.append(BookContact(id: contact.identifier, name: name, phones: phones, emails: emails))
                }
            }
            return values
        }.result
        guard canRead else { invalidateBook(clear: true); return }
        guard revision == readingRevision else { return }
        guard !readingAccess.mustForgetBook(now: access, contactsChanged: false) else { invalidateBook(clear: true); return }
        book = try read.get()
        bookAccess = readingAccess
        dirty = false
    }
    private weak var applied: MatrixAccount?
    private var appliedBook: [BookContact]?
    func apply(_ account: MatrixAccount) {
        if book != nil, !canRead || mustForgetBook() { invalidateBook(clear: true) }
        if applied !== account || appliedBook != book {
            account.setAddressBook(book)
            applied = account
            appliedBook = book
        }
    }
    var record: [String: Any] {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        let denied = status == .denied || status == .restricted
        return ["on": book != nil, "denied": denied, "limited": Self.isLimited(status), "count": book?.count ?? 0]
    }
}
