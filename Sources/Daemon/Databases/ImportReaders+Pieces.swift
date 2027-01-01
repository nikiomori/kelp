import Core
import CoreDatabases
import Foundation

// Helpers every app's reader uses: engines and SSH in Kelp's terms, the keychain, decryption, reading plists and JSON.

extension ImportReaders {
    /// Maps an app's driver name to Kelp's engine, or returns nil for a driver Kelp doesn't speak.
    static func engine(_ driver: String) -> DatabaseInfo.Engine? {
        let name = driver.lowercased()
        if ["postgres", "cockroach", "redshift", "greenplum", "timescale", "supabase", "neon"].contains(
            where: name.contains)
        {
            return .postgres
        }
        if name.contains("mysql") || name.contains("maria") || name.contains("tidb") || name.contains("planetscale") {
            return .mysql
        }
        if name.contains("duckdb") { return .duckdb }
        if name.contains("sqlite") || name.contains("libsql") { return .sqlite }
        return nil
    }

    /// Turns an SSH tunnel into the form Kelp keeps, `user@host`, and leaves the rest to ssh's own config. The second
    /// value is a note on what that form can't hold (another port, a key of its own).
    static func ssh(host: String, user: String?, port: Int?, key: Bool) -> (String?, String?) {
        guard !host.isEmpty else { return (nil, nil) }
        let alias = user.map { $0 + "@" + host } ?? host
        if let port, port != 22 {
            return (alias, "SSH on port \(port): give \(host) a Port line in ~/.ssh/config.")
        }
        return (alias, key ? "An SSH key of its own: give \(host) an IdentityFile in ~/.ssh/config." : nil)
    }

    /// Sets the stage the user gave the database in that app, and only that, because Production is never guessed from
    /// where the database is. TablePlus' "local" and DBeaver's "dev" are what every new connection gets in those apps,
    /// so they say nothing. Returns a note when the database is Production.
    @discardableResult
    static func production(_ db: inout DatabaseInfo, tag: String?, app: String) -> String? {
        let tag = tag?.lowercased() ?? ""
        if ["production", "prod"].contains(tag) {
            db.set(stage: .production)
            return "Production in \(app): agents only read it."
        }
        if ["development", "dev"].contains(tag) {
            db.set(stage: .development)
        } else if ["staging", "testing", "test"].contains(tag) {
            db.set(stage: .staging)
        }
        return nil
    }

    /// Returns a keychain item in the form that `DatabaseInfo.passwordIn` keeps it.
    static func keychainItem(_ service: String, _ account: String?) -> String {
        service + "\u{1F}" + (account ?? "")
    }

    /// Reads the keychain item that `passwordIn` names, which makes macOS ask the user. Returns nil when the item isn't
    /// there.
    static func borrowed(_ item: String) throws -> String? {
        let parts = item.split(separator: "\u{1F}", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        return try Keychain.others(service: parts[0], account: parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil)
    }

    static func plist(_ url: URL) -> Any? {
        guard let data = FileManager.default.contents(atPath: url.path) else { return nil }
        return optional { try PropertyListSerialization.propertyList(from: data, format: nil) }
    }

    static func jsonObject(_ url: URL) -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: url.path) else { return nil }
        return optional { try JSONSerialization.jsonObject(with: data) } as? [String: Any]
    }

    static func string(_ value: Any?) -> String {
        switch value {
        case let text as String: text
        case let number as NSNumber: number.stringValue
        default: ""
        }
    }

    static func nonEmpty(_ value: Any?) -> String? {
        let text = string(value).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    static func int(_ value: Any?) -> Int? { Int(string(value)) }

    /// Joins two notes into one line: what SSH needs, then why the database is Production.
    static func both(_ first: String?, _ second: String?) -> String? {
        let parts = [first, second].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Runs a read of another app's file and returns nil when it fails. The file may be missing, cut short, or of a
    /// version Kelp doesn't know, and then there is nothing to bring in.
    static func optional<T>(_ body: () throws -> T?) -> T? {
        do { return try body() } catch { return nil }
    }
}
