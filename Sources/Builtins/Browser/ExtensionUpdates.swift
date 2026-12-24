// New versions of the extensions that came from a store: looked for once a day as the browser opens, or when asked in
// Settings. One that wants more than the user agreed to waits until they ask, and then says what it wants.
import AppKit
import Core
import DesignKit
import KelpKit
import WebKit
import os

extension ExtensionStores {
    /// Where the store says which version it has.
    static func check(_ id: String) -> URL? {
        isChromes(id)
            ? chrome("updatecheck", id) : URL(string: "https://addons.mozilla.org/api/v5/addons/addon/\(id)/")
    }
    /// The version in that answer: Chrome's is XML, Firefox's JSON.
    static func version(in answer: Data) -> String? {
        if answer.first == UInt8(ascii: "{") {
            return Logger.kelp("browser").attempt("reading a store's answer") {
                try JSONDecoder().decode(JSONValue.self, from: answer)["current_version"]?["version"]?.string
            } ?? nil
        }
        return String(decoding: answer, as: UTF8.self)
            .firstMatch(of: #/<updatecheck\b[^>]*\sversion="([^"]+)"/#).map { String($0.1) }
    }

    /// Takes a file from a store. The caller removes it.
    static func download(_ url: URL) async throws -> URL {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (file, answer) = try await session.download(from: url)
        guard (answer as? HTTPURLResponse)?.statusCode != 200 else { return file }
        drop(file)
        throw NSError(
            domain: NSURLErrorDomain, code: NSURLErrorBadServerResponse,
            userInfo: [
                NSLocalizedDescriptionKey: String(
                    localized: "The store doesn’t give this extension to other browsers.")
            ])
    }
    static func drop(_ file: URL) {
        Logger.kelp("browser").attempt("removing an extension's download") {
            try FileManager.default.removeItem(at: file)
        }
    }
}

@available(macOS 15.4, *)
extension WebExtensions {
    static let checkedKey = "browser.extensionsChecked"

    /// Looks for new versions if a day has passed since the last time.
    func updateDaily(now: Date = Date()) async {
        guard added.contains(where: { $0.source != nil }),
            Int(now.timeIntervalSince1970) - (app.uiState[Self.checkedKey]?.int ?? 0) > 86_400
        else { return }
        app.uiState[Self.checkedKey] = .int(Int(now.timeIntervalSince1970))
        await update(asked: false)
    }

    func update(asked: Bool) async {
        guard !updating else { return }
        updating = true
        defer { updating = false }
        var done: [String] = [], failed: [String] = []
        for one in added {
            guard let store = one.source else { continue }
            do { if try await update(one, from: store, asked: asked) { done.append(one.name) } } catch {
                Logger.kelp("browser").error("updating \(one.name, privacy: .public): \(error)")
                failed.append(one.name)
            }
        }
        guard asked else { return }
        if !failed.isEmpty {
            Banner.show(String(localized: "Couldn’t update \(failed.joined(separator: ", "))."), style: .error)
        } else if done.isEmpty {
            Banner.show(String(localized: "The extensions are up to date."))
        } else {
            Banner.show(String(localized: "Updated \(done.joined(separator: ", "))."))
        }
    }

    /// Whether a new version took the old one's place, with what the extension keeps.
    private func update(_ one: AddedExtension, from store: String, asked: Bool) async throws -> Bool {
        guard let check = ExtensionStores.check(store), let package = ExtensionStores.package(id: store) else {
            return false
        }
        let answer = try await fetch(check)
        defer { ExtensionStores.drop(answer) }
        let old = try await Self.read(URL(fileURLWithPath: one.path))
        guard let latest = ExtensionStores.version(in: try Data(contentsOf: answer)),
            latest.compare(old.version ?? "0", options: .numeric) == .orderedDescending
        else { return false }
        let file = try await fetch(package.url), id = UUID().uuidString
        defer { ExtensionStores.drop(file) }
        let folder = try await WebExtensionFiles.keep(file, as: id, app)
        defer { WebExtensionFiles.remove(id) }
        let new = try await Self.read(folder)
        if !Self.asks(new).isSubset(of: Self.asks(old)) {
            guard asked,
                await confirm(
                    String(localized: "The new “\(one.name)” asks for more. Update it?"), detail: Self.can(new),
                    action: String(localized: "Update"))
            else { return false }
        }
        guard added.contains(where: { $0.id == one.id }) else { return false }
        stop(one.id)
        defer { follow() }
        let path = try WebExtensionFiles.replace(one.id, with: id, folder)
        if let at = added.firstIndex(where: { $0.id == one.id }) { added[at].path = path.path }
        return true
    }
    private static func asks(_ one: WKWebExtension) -> Set<String> {
        Set(one.requestedPermissions.map(\.rawValue) + one.allRequestedMatchPatterns.map(\.string))
    }
}
