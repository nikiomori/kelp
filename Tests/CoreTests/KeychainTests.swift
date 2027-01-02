import Foundation
import Security
import TestSupport
import Testing

@testable import Core

/// The tests' keychain in memory (TestSupportC/keychain.c) answers as the user's own does, which the service whose name
/// ends in ".real" is in.
@Test(arguments: ["", ".real"])
func theTestsKeychainAnswersAsTheRealOne(_ ending: String) throws {
    let service = TestIsolation.keychainService + ".\(UUID().uuidString)" + ending
    let both = Keychain.query(service: service), ada = Keychain.query(service: service, account: "ada")
    let every = both.merging([kSecMatchLimit as String: kSecMatchLimitAll]) { $1 }
    defer { SecItemDelete(every as CFDictionary) }
    func add(_ item: [String: Any]) -> OSStatus {
        SecItemAdd(item.merging([kSecValueData as String: Data("one".utf8)]) { $1 } as CFDictionary, nil)
    }
    func listed() -> [String] {
        var found: CFTypeRef?
        let query = every.merging([kSecReturnAttributes as String: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess else { return [] }
        let items = found as? [[String: Any]] ?? []
        #expect(items.allSatisfy { $0[kSecAttrCreationDate as String] is Date && $0[kSecValueData as String] == nil })
        return items.compactMap { $0[kSecAttrAccount as String] as? String }.sorted()
    }
    #expect(try Keychain.find(matching: ada) == nil && listed() == [])
    #expect(SecItemUpdate(ada as CFDictionary, [kSecAttrLabel: "x"] as CFDictionary) == errSecItemNotFound)
    #expect(SecItemDelete(ada as CFDictionary) == errSecItemNotFound)
    #expect(add(ada) == errSecSuccess && add(ada) == errSecDuplicateItem)
    #expect(add(Keychain.query(service: service, account: "bob")) == errSecSuccess && listed() == ["ada", "bob"])
    try Keychain.write("two", matching: ada, accessible: kSecAttrAccessibleAfterFirstUnlock)
    #expect(try Keychain.read(matching: ada) == "two")
    #expect(SecItemDelete(both as CFDictionary) == errSecSuccess && listed().count == 1)   // one at a time
    #expect(SecItemDelete(every as CFDictionary) == errSecSuccess && listed() == [])
}
