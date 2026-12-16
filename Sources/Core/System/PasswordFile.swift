import Foundation

/// The passwords in a file another manager exported: the CSV that Bitwarden, 1Password, Chrome, Firefox and Apple
/// Passwords write, known by its column names, or Bitwarden's JSON.
package struct PasswordFile: Sendable {
    package struct Row: Equatable, Sendable {
        package let login: BrowserPasswords.Login, password: String
        /// Bitwarden's folder or 1Password's tags.
        package let tags: [String]
    }
    package enum Unreadable: Error { case encrypted, unknown }

    /// A login for each site an item names that Kelp keeps passwords for (`BrowserPasswords.origin`), the first of two
    /// with one site and username.
    package private(set) var rows: [Row] = []
    /// What the file has and Kelp doesn't take, so nobody deletes the file thinking it's all here.
    package private(set) var withoutHTTPS = 0, withoutName = 0, repeated = 0, codes = 0, notes = 0, others = 0

    /// Whether its tags were folders, as Bitwarden's are.
    package private(set) var hasFolders = false
    private var passwords: [BrowserPasswords.Login: String] = [:]

    package init(_ data: Data) throws {
        guard let text = String(data: data, encoding: .utf8) else { throw Unreadable.unknown }
        if text.first(where: { !$0.isWhitespace && $0 != "\u{FEFF}" }) == "{" {
            let json: JSONValue
            do { json = try JSONDecoder().decode(JSONValue.self, from: data) } catch { throw Unreadable.unknown }
            try read(json)
        } else {
            try read(DataRows.parse(text))
        }
    }

    /// Bitwarden's columns, which Chrome, Firefox and Kelp read too.
    /// Limit: Apple Passwords wants other names for them.
    fileprivate static let columns = [
        "folder", "favorite", "type", "name", "notes", "fields", "reprompt", "login_uri", "login_username",
        "login_password", "login_totp"
    ]

    private struct Item {
        var sites: [String], name: String, password: String, tags: [String], code: String, note: String
    }

    /// Limit: what a column is called in these managers' English, which they write in any language.
    private mutating func read(_ table: [[String]]) throws {
        let names = (table.first ?? []).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        func column(_ known: String...) -> Int? { known.lazy.compactMap(names.firstIndex(of:)).first }
        guard let site = column("login_uri", "url", "website"), let name = column("login_username", "username"),
            let password = column("login_password", "password")
        else { throw Unreadable.unknown }
        hasFolders = column("folder") != nil
        let kind = column("type"), tags = column("folder", "tags")
        let code = column("login_totp", "otpauth", "one-time password"), note = column("notes", "note")
        for row in table.dropFirst() {
            func cell(_ at: Int?) -> String { at.flatMap { $0 < row.count ? row[$0] : nil } ?? "" }
            // Bitwarden writes an item's several addresses in one cell.
            take(
                Item(
                    sites: cell(site).split { $0 == "," || $0.isNewline }.map(String.init), name: cell(name),
                    password: cell(password), tags: Self.tags(cell(tags)), code: cell(code), note: cell(note)),
                isLogin: kind == nil || cell(kind) == "login")
        }
    }

    private mutating func read(_ json: JSONValue) throws {
        if json["encrypted"]?.bool == true { throw Unreadable.encrypted }
        guard let items = json["items"]?.array else { throw Unreadable.unknown }
        hasFolders = true
        let folders = Dictionary(
            (json["folders"]?.array ?? []).compactMap { folder in
                folder["id"]?.string.map { ($0, folder["name"]?.string ?? "") }
            }, uniquingKeysWith: { $1 })
        for item in items {
            let login = item["login"]
            take(
                Item(
                    sites: (login?["uris"]?.array ?? []).compactMap { $0["uri"]?.string },
                    name: login?["username"]?.string ?? "", password: login?["password"]?.string ?? "",
                    tags: Self.tags(item["folderId"]?.string.flatMap { folders[$0] } ?? ""),
                    code: login?["totp"]?.string ?? "", note: item["notes"]?.string ?? ""),
                isLogin: item["type"]?.int == 1)
        }
    }

    private static func tags(_ cell: String) -> [String] {
        cell.split { $0 == "," || $0 == ";" }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private mutating func take(_ item: Item, isLogin: Bool) {
        if !item.code.isEmpty { codes += 1 }
        if !item.note.isEmpty { notes += 1 }
        guard isLogin, !item.password.isEmpty else { return others += 1 }
        guard !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return withoutName += 1 }
        var logins: [BrowserPasswords.Login] = []
        for site in item.sites {
            guard let login = BrowserPasswords.Login(site: site, username: item.name), !logins.contains(login)
            else { continue }
            logins.append(login)
        }
        if logins.isEmpty { withoutHTTPS += 1 }
        for login in logins {
            if let first = passwords[login] {
                if first != item.password { repeated += 1 }
            } else {
                passwords[login] = item.password
                rows.append(Row(login: login, password: item.password, tags: item.tags))
            }
        }
    }
}

extension BrowserPasswords {
    /// Everything saved as the text of a file another manager reads, the hidden ones too: site, username, password and
    /// tags.
    package func exported() throws -> String {
        try DataRows.write(
            [PasswordFile.columns]
                + saved().map { login, password, tags in
                    let site = BrowserPasswords.site(login.origin)
                    return [
                        tags.joined(separator: ","), "", "login", site, "", "", "0", login.origin,
                        login.username, password, ""
                    ]
                })
    }
}
