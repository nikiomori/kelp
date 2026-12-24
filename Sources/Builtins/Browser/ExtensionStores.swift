// The stores browser extensions are found in. On an extension's page there, the page's bar has a button that adds it.
import AppKit
import Core
import DesignKit
import KelpKit
import WebKit

enum ExtensionStores {
    static let all = [
        (name: "Chrome Web Store", address: "https://chromewebstore.google.com/category/extensions"),
        (name: "Firefox Add-ons", address: "https://addons.mozilla.org/firefox/extensions/")
    ]
    struct Package: Equatable, Sendable { let id: String, url: URL }

    /// The extension whose page in a store this is, and where the store gives out its file.
    static func package(at address: URL?) -> Package? {
        guard let address, address.scheme == "https" else { return nil }
        let path = address.pathComponents
        switch address.host {
        case "chromewebstore.google.com":
            return path.contains("detail") ? path.last(where: isChromes).flatMap(package(id:)) : nil
        case "addons.mozilla.org":
            guard let at = path.firstIndex(of: "addon"), path.indices.contains(at + 1),
                let id = path[at + 1].addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(["-", "_"]))
            else { return nil }
            return package(id: id)
        default: return nil
        }
    }
    /// By what its store calls it: Chrome's are 32 letters from a to p, Firefox's are names.
    static func package(id: String) -> Package? {
        let url =
            isChromes(id)
            ? chrome("redirect", id)
            : URL(string: "https://addons.mozilla.org/firefox/downloads/latest/\(id)/latest.xpi")
        return url.map { Package(id: id, url: $0) }
    }
    static func isChromes(_ id: String) -> Bool { id.wholeMatch(of: #/[a-p]{32}/#) != nil }
    /// The store answers a browser as new as this one; it checks nothing else.
    static func chrome(_ response: String, _ id: String) -> URL? {
        URL(
            string: "https://clients2.google.com/service/update2/crx?response=\(response)"
                + "&prodversion=\(ExtensionShim.version)&acceptformat=crx2,crx3&x=id%3D\(id)%26uc")
    }

    /// Opens a store in the browser.
    @MainActor static func open(_ address: String, _ app: AppModel) {
        if !app.workbench.inPlace { app.workbench.switchPlace() }
        BrowserPlace.current(app)?.open(fromApp: address)
        app.workbench.bringToFront()
    }
}

@available(macOS 15.4, *)
extension WebExtensions {
    /// Takes an extension from its store, and adds it once the user has seen what it can do.
    func add(_ package: ExtensionStores.Package) async {
        guard coming.insert(package.id).inserted else { return }
        defer { coming.remove(package.id) }
        do {
            let file = try await fetch(package.url)
            defer { ExtensionStores.drop(file) }
            await add(file, from: package.id)
        } catch {
            Banner.show(
                String(localized: "Couldn’t get the extension: \(error.localizedDescription)"), style: .error)
        }
    }

    /// The ways to add one, in the menu of the extensions' button.
    func addItems(to menu: NSMenu) {
        menu.addItem(.sectionHeader(title: String(localized: "Add an Extension")))
        for store in ExtensionStores.all {
            menu.add(store.name) { [app] in ExtensionStores.open(store.address, app) }
        }
        menu.add(String(localized: "From a File…")) { Task { await self.choose() } }
    }
}
