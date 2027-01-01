import AppKit
import Contacts
import PigCore

/// The user's contacts, for showing names instead of phone numbers.
enum ContactAccess {
    static var status: CNAuthorizationStatus { CNContactStore.authorizationStatus(for: .contacts) }

    /// Asks the first time; afterwards macOS answers for the user.
    static func request() async { _ = try? await CNContactStore().requestAccess(for: .contacts) }

    static func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts")!)
    }

    static func read() -> ContactBook {
        var book = ContactBook()
        let keys: [CNKeyDescriptor] = [
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
            CNContactOrganizationNameKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor, CNContactEmailAddressesKey as CNKeyDescriptor,
        ]
        try? CNContactStore().enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { c, _ in
            let name = CNContactFormatter.string(from: c, style: .fullName) ?? c.organizationName
            guard !name.isEmpty else { return }
            book.add(name, handles: c.phoneNumbers.map(\.value.stringValue) + c.emailAddresses.map { $0.value as String })
        }
        return book
    }
}
