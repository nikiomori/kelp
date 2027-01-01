import AppKit
import CommonCrypto
import Core
import CorePasswords
import DesignKit
import KelpKit
import os

/// The logins another browser built on Chromium keeps on this Mac: Chrome's are the user's Google passwords, as it last
/// synced them. The browser locks them with a key in the Keychain, and macOS asks the user whether Kelp may read it.
/// A sign-in reads the logins of its site from the browser's files, and Kelp keeps neither them nor the key.
/// Limit: a browser is connected with all its profiles, for all of Kelp's.
/// Limit: on Windows Google lets Chrome alone use that key. If the Mac follows, the import of a file is what is left.
@MainActor @Observable
final class ChromiumLogins: LoginSource {
    static let chrome = "Chrome"
    private static let log = Logger.kelp("browser")

    let name: String
    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private let folder: URL
    /// The text of the Keychain item with this name; nil when there is none.
    @ObservationIgnored private let secret: @Sendable (String) async throws -> String?
    @ObservationIgnored private let hasSecret: (String) -> Bool
    /// Counts the changes of `isConnected`, for what shows it: the daemon's state isn't followed.
    private var changes = 0

    init(
        _ name: String, in folder: URL, _ app: AppModel,
        secret: @escaping @Sendable (String) async throws -> String? = { try await ChromiumLogins.read($0) },
        hasSecret: @escaping (String) -> Bool = Keychain.hasOthers
    ) {
        (self.name, self.folder, self.app, self.secret, self.hasSecret) = (name, folder, app, secret, hasSecret)
    }

    /// The browsers of this Mac's user, there or not.
    final class All {
        var browsers: [ChromiumLogins]
        @MainActor init(_ app: AppModel) {
            browsers = BrowserImport.browsers.map {
                ChromiumLogins($0.0, in: URL.applicationSupportDirectory.appending(path: $0.1), app)
            }
        }
    }
    static func all(_ app: AppModel) -> [ChromiumLogins] { app.part { All(app) }.browsers }

    // MARK: connecting

    /// Limit: Dia, Opera and Vivaldi aren't known to name theirs this way. One that doesn't isn't shown (`isHere`).
    private var item: String { (name == "Edge" ? "Microsoft Edge" : name) + " Safe Storage" }

    /// Whether the browser keeps passwords on this Mac, and its key is where Kelp looks. Asks the user nothing.
    var isHere: Bool { !files().isEmpty && hasSecret(item) }
    let isOpen = true
    private(set) var saved: [BrowserPasswords.Login]?
    var home: URL? {
        Self.apps[name].flatMap(NSWorkspace.shared.urlForApplication(withBundleIdentifier:))
    }
    private static let apps = [
        "Arc": "company.thebrowser.Browser", "Brave": "com.brave.Browser", "Chrome": "com.google.Chrome",
        "Chromium": "org.chromium.Chromium", "Dia": "company.thebrowser.dia", "Edge": "com.microsoft.edgemac",
        "Opera": "com.operasoftware.Opera", "Vivaldi": "com.vivaldi.Vivaldi"
    ]

    private(set) var isConnected: Bool {
        get {
            _ = changes
            return app.uiState["browser.logins." + name]?.bool == true
        }
        set {
            app.uiState["browser.logins." + name] = newValue ? true : nil
            changes += 1
        }
    }

    /// Only Chrome's are offered in a chat: a Mac with five browsers would ask five times.
    var offers: Bool {
        name == Self.chrome && !isConnected && app.uiState["browser.loginsUnwanted"]?.bool != true && isHere
    }
    func stopOffering() { app.uiState["browser.loginsUnwanted"] = true }
    func answers(to name: String) -> Bool {
        let name = name.lowercased()
        return name == self.name.lowercased() || self.name == Self.chrome && name == "google"
    }

    /// Reads the key once, so that macOS asks the user now and not when an agent waits.
    func connect() async -> Bool {
        do {
            guard try await secret(item) != nil else {
                Banner.show(String(localized: "Couldn’t find \(name)’s key in your Keychain."), style: .error)
                return false
            }
            isConnected = true
        } catch is Keychain.Denied {
            return false   // the user's own answer
        } catch { Banner.show(AppModel.message(error), style: .error) }
        return isConnected
    }
    func disconnect() { (isConnected, saved) = (false, nil) }
    func unlock(_ password: String) {}

    @concurrent private nonisolated static func read(_ item: String) async throws -> String? {
        try Keychain.others(service: item, account: nil)   // waits for the user's answer
    }

    // MARK: reading

    /// The files with passwords of every profile: those saved on this Mac, and those of the Google account.
    private func files() -> [URL] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        let inside =
            Self.log.attempt("looking through \(name)'s folder") {
                try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            } ?? []
        return ([folder] + inside.sorted { $0.path < $1.path })
            .flatMap { [$0.appending(path: "Login Data For Account"), $0.appending(path: "Login Data")] }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// The rows for the site of `origin` in all of its files, the last changed first.
    private func rows(at origin: String) async throws -> [JSONValue] {
        guard let site = PageOrigin.of(URL(string: origin)).flatMap({ URL(string: $0)?.host }) else { return [] }
        return try await rows(for: site)
    }
    private func rows(for site: String?) async throws -> [JSONValue] {
        var rows: [JSONValue] = []
        for file in files() { rows += try await saved(for: site, in: file) }
        return rows.sorted { $0["changed"]?.int ?? 0 > $1["changed"]?.int ?? 0 }
    }
    private static func login(_ row: JSONValue, _ password: String?) -> FoundLogin.Saved {
        .init(
            addresses: [row["origin_url"]?.string ?? ""], username: row["username_value"]?.string, password: password)
    }

    /// Only passwords are locked, so the names need no key, which macOS may ask the user about.
    func accounts(at origin: String) async throws -> [BrowserPasswords.Login] {
        let locked = try await rows(at: origin).map { Self.login($0, $0["locked"]?.string) }
        return FoundLogin.usable(locked, at: origin).map(\.login)
    }

    func list() async throws {
        let logins = FoundLogin.listed(try await rows(for: nil).map { Self.login($0, nil) })
        if isConnected, saved != logins { saved = logins }
    }

    func logins(at origin: String) async throws -> [FoundLogin] {
        let rows = try await rows(at: origin)
        guard !rows.isEmpty else { return [] }
        let text: String?
        do { text = try await secret(item) } catch is Keychain.Denied {
            throw RPCError.refused("The user didn't let Kelp read \(name)'s key in their Keychain: go on without it.")
        }
        let key = Self.key(text ?? "")
        let opened = rows.map { Self.login($0, Self.open($0["locked"]?.string ?? "", key)) }
        guard opened.contains(where: { $0.password != nil }) else {
            throw RPCError.internalError("Kelp can't open the passwords \(name) keeps on this Mac: go on without them.")
        }
        return FoundLogin.usable(opened, at: origin)
    }

    /// The logins whose address has `site` in it, or all of them, their passwords still locked. Those of a sign-in with
    /// another account, and the sites the user never saves for, have none.
    private func saved(for site: String?, in file: URL) async throws -> [JSONValue] {
        let hex = Data((site ?? "").utf8).map { String(format: "%02x", $0) }.joined()   // "" is in every address
        let query = """
            select origin_url, username_value, hex(password_value) as locked,
            max(date_password_modified, date_created) as changed from logins
            where not blacklisted_by_user and scheme = 0 and length(password_value) > 3
            and instr(origin_url, cast(x'\(hex)' as text))
            """
        // The browser may be writing at that moment: once more, then.
        let first = await BrowserImport.ask(file, query, app)
        let answer = first.code == 0 ? first : await BrowserImport.ask(file, query, app)
        guard answer.code == 0 else {
            Self.log.error("reading \(self.name)'s logins: \(answer.stderr)")
            throw RPCError.internalError("Kelp can't read the passwords \(name) keeps on this Mac: go on without them.")
        }
        // sqlite3 prints nothing for no rows.
        return answer.stdout.isEmpty
            ? [] : try JSONDecoder().decode(JSONValue.self, from: Data(answer.stdout.utf8)).array ?? []
    }

    /// The key the browser makes of its Keychain item's text (Chromium's `os_crypt`).
    nonisolated static func key(_ secret: String) -> Data {
        let secret = Array(secret.utf8CString.dropLast()), salt = Array("saltysalt".utf8)
        var key = [UInt8](repeating: 0, count: kCCKeySizeAES128)
        CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2), secret, secret.count, salt, salt.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003, &key, key.count)
        return Data(key)
    }

    /// A password as the browser locked it, in hex: "v10", then the text under the key.
    nonisolated static func open(_ locked: String, _ key: Data) -> String? {
        let data = Data(hex: locked)
        guard data.prefix(3) == Data("v10".utf8) else { return nil }
        let iv = Data(repeating: UInt8(ascii: " "), count: kCCBlockSizeAES128)
        return Data(data.dropFirst(3)).aes128CBC(key: key, iv: iv).flatMap { String(data: $0, encoding: .utf8) }
    }
}
