import Foundation
import Security

/// The passwords a person explicitly saves for Kelp's browser. A browser store has a Keychain service of its own;
/// listing accounts reads attributes only. There is no daemon method for reading a browser password.
package actor BrowserPasswords {
    package struct Login: Hashable, Sendable {
        package let origin: String
        package let username: String

        package init?(site: String, username: String) {
            let site = site.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !site.isEmpty, !site.contains(where: \.isWhitespace), !site.contains("\\"),
                !name.isEmpty, name.rangeOfCharacter(from: .controlCharacters) == nil,
                let origin = BrowserPasswords.origin(URL(string: site.contains("://") ? site : "https://" + site))
            else { return nil }
            self.origin = origin
            self.username = name
        }

        // The account (not the label) is part of the Keychain item's primary key. Neither part can contain a newline.
        fileprivate var account: String { origin + "\n" + username }
        fileprivate init?(account: String) {
            guard let split = account.firstIndex(of: "\n") else { return nil }
            self.init(site: String(account[..<split]), username: String(account[account.index(after: split)...]))
        }
    }

    private let service: String

    package init(store: UUID?) {
        service =
            "\(Keychain.service).browser-passwords.\(Paths.root.standardizedFileURL.path).\(store?.uuidString ?? "shared")"
    }

    /// A password is for the exact HTTPS origin, not for the wider site of an agent's cookie grant (`PageOrigin`).
    package static func origin(_ url: URL?) -> String? {
        guard let url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil,
            let host = parts.encodedHost?.lowercased(), !host.isEmpty, !host.contains("%")
        else { return nil }
        if let port = parts.port, port != 443 {
            guard (1...65535).contains(port) else { return nil }
            return "https://\(host):\(port)"
        }
        return "https://\(host)"
    }

    package func logins(for origin: String? = nil) throws -> [Login] {
        var query = Keychain.query(service: service)
        if let origin { query[kSecAttrLabel as String] = origin }
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else { throw Keychain.error(status) }
        guard let rows = result as? [[String: Any]] else { throw Keychain.error(errSecDecode) }
        return rows.compactMap { row -> Login? in
            guard let account = row[kSecAttrAccount as String] as? String, let login = Login(account: account),
                origin == nil || origin == login.origin
            else { return nil }
            return login
        }.sorted { ($0.origin, $0.username) < ($1.origin, $1.username) }
    }

    package func save(_ password: String, for login: Login) throws {
        guard !password.isEmpty else { throw Keychain.error(errSecParam) }
        try Keychain.write(
            password, matching: Keychain.query(service: service, account: login.account),
            accessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly, label: login.origin)
    }

    package func password(for login: Login) throws -> String {
        try Keychain.read(matching: Keychain.query(service: service, account: login.account))
    }

    package func remove(_ login: Login) throws { try delete(account: login.account) }

    /// Deleting a profile also forgets the passwords of its own browser store, even if it is no longer in use.
    package func removeAll() throws { try delete(account: nil) }

    private func delete(account: String?) throws {
        var query = Keychain.query(service: service, account: account)
        // The Mac's file-based login keychain otherwise removes only the first matching account.
        if account == nil { query[kSecMatchLimit as String] = kSecMatchLimitAll }
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Keychain.error(status) }
    }
}
