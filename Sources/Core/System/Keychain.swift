import Foundation
import Security

/// Secrets (API keys) live in the login keychain, never in config files.
public enum Keychain {
    /// "dev.krill" is from when the app was called Krill, and it is kept so saved keys stay readable.
    /// `KELP_KEYCHAIN_SERVICE` names another service, so tests never touch the real keys. It is read at each call, so
    /// nothing caches the first answer.
    package static var service: String { ProcessInfo.processInfo.environment["KELP_KEYCHAIN_SERVICE"] ?? "dev.krill" }

    package static func query(service: String, account: String? = nil) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        if let account { query[kSecAttrAccount as String] = account }
        return query
    }

    package static func error(_ status: OSStatus) -> NSError {
        NSError(
            domain: NSOSStatusErrorDomain, code: Int(status),
            userInfo: [
                NSLocalizedDescriptionKey: (SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error")
                    + " (\(status))"
            ])
    }

    /// Stores `value`, updating in place, so a failure never leaves the account without its old value (as
    /// delete-then-add would).
    public static func set(_ value: String, account: String) throws {
        try write(
            value, matching: query(service: service, account: account), accessible: kSecAttrAccessibleAfterFirstUnlock)
    }

    package static func write(
        _ value: String, matching query: [String: Any], accessible: CFString, label: String? = nil
    )
        throws
    {
        var fields: [String: Any] = [
            kSecValueData as String: Data(value.utf8), kSecAttrAccessible as String: accessible
        ]
        if let label { fields[kSecAttrLabel as String] = label }
        var status = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(fields) { $1 } as CFDictionary, nil)
            // Another process added it between the two calls (two daemons starting at once).
            if status == errSecDuplicateItem { status = SecItemUpdate(query as CFDictionary, fields as CFDictionary) }
        }
        guard status == errSecSuccess else { throw error(status) }
    }

    public static func get(_ account: String) -> String? {
        do { return try read(account) } catch { return nil }
    }

    /// Returns the value, or nil when there is none. Any other failure (a locked keychain, access refused) is thrown
    /// rather than read as "none", which would ask for credentials that are already there.
    public static func find(_ account: String) throws -> String? {
        try find(matching: query(service: service, account: account))
    }
    package static func find(matching query: [String: Any]) throws -> String? {
        do { return try read(matching: query) } catch let error as NSError where error.code == Int(errSecItemNotFound) {
            return nil
        }
    }

    /// Returns the value, or throws the keychain's reason it can't be read as an OSStatus (-25300 means not there,
    /// -25308 means not allowed now…).
    public static func read(_ account: String) throws -> String {
        try read(matching: query(service: service, account: account))
    }

    package static func read(matching item: [String: Any]) throws -> String {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        guard status == errSecSuccess else { throw error(status) }
        guard let data = out as? Data, let value = String(data: data, encoding: .utf8) else {
            throw error(errSecDecode)
        }
        return value
    }

    /// The user said no to another app's item, or macOS couldn't ask them.
    package struct Denied: Error { package init() {} }

    /// Reads another app's item, and macOS asks the user whether Kelp may. Returns nil when there's no such item,
    /// or none with text in it.
    package static func others(service: String, account: String?) throws -> String? {
        do { return try find(matching: query(service: service, account: account)) } catch let error as NSError {
            let denied = [errSecAuthFailed, errSecUserCanceled, errSecInteractionNotAllowed]
            if denied.contains(OSStatus(error.code)) { throw Denied() }
            return nil
        }
    }

    /// Whether another app has such an item. It isn't read, so macOS asks nothing.
    package static func hasOthers(service: String) -> Bool {
        SecItemCopyMatching(query(service: service) as CFDictionary, nil) == errSecSuccess
    }

    public static func delete(_ account: String) {
        SecItemDelete(query(service: service, account: account) as CFDictionary)
    }
}
