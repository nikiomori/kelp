// The sites' own icons, for a page's row, its tab and its tile. Kept in memory and in Kelp's home, so a page that
// isn't loaded yet has its icon too.
import AppKit
import Core
import DesignKit
import KelpKit
import WebKit
import os

@MainActor @Observable
final class SiteIcons {
    static func of(_ app: AppModel) -> SiteIcons { app.part { SiteIcons() } }

    /// Counts the icons that came, so what shows one is drawn again.
    private var came = 0
    /// By site. nil: there is no file of it.
    @ObservationIgnored private var icons: [String: NSImage?] = [:]
    @ObservationIgnored private var letters: [String: NSImage] = [:]
    @ObservationIgnored private var asked: Set<String> = []
    @ObservationIgnored private let folder: URL
    /// Loads an icon's bytes. A test gives its own.
    @ObservationIgnored var fetch: @Sendable (URL) async -> Data? = SiteIcons.download

    init(
        folder: URL = Paths.root.appendingPathComponent("site-icons", isDirectory: true)
    ) {
        self.folder = folder
    }

    /// The icon of the address's site, or nil while none is known. Read under observation.
    /// Limit: one icon a site, so Google Docs and Sheets share the one that came last.
    func icon(_ address: String) -> NSImage? {
        _ = came
        guard let site = Self.site(address) else { return nil }
        if let known = icons[site] { return known }
        let read = FileManager.default.contents(atPath: file(site).path).flatMap(Self.image)
        icons[site] = .some(read)
        return read
    }

    /// What stands for the address in a list or on its plate: the site's icon, its first letter while none is known, or
    /// the browser's glyph for what is no site.
    func shown(_ address: String) -> NSImage {
        guard let site = Self.site(address) else { return .symbol("safari") }
        return icon(address) ?? letter(site)
    }
    /// The same image each time: a tab's row is compared with what it showed.
    private func letter(_ site: String) -> NSImage {
        if let known = letters[site] { return known }
        let made = IconTile.site(site, size: Metrics.iconSlot)
        letters[site] = made
        return made
    }

    /// Takes the icon the page names, once for each site while Kelp runs.
    func learn(from tab: BrowserTab) {
        guard let page = tab.web.url, let site = Self.site(page.absoluteString), asked.insert(site).inserted else {
            return
        }
        Task {
            let named = await tab.namedIcon()
            for address in [named, URL(string: "/favicon.ico", relativeTo: page)?.absoluteURL].compactMap({ $0 }) {
                guard let data = await fetch(address), take(data, for: site) else { continue }
                return
            }
        }
    }

    @discardableResult func take(_ data: Data, for site: String) -> Bool {
        guard let image = Self.image(data) else { return false }
        icons[site] = image
        came += 1
        Logger.kelp("browser").attempt("keeping a site's icon") {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file(site), options: .atomic)
        }
        return true
    }

    private func file(_ site: String) -> URL { folder.appendingPathComponent(Self.name(site)) }
    private static func name(_ site: String) -> String { site.replacingOccurrences(of: ":", with: "_") }

    /// Forgets the sites none of `addresses` is of: a file of an icon tells where the user was.
    func keep(only addresses: [String]) {
        let sites = Set(addresses.compactMap(Self.site)), files = Set(sites.map(Self.name))
        for name in FileManager.default.subpaths(atPath: folder.path) ?? [] where !files.contains(name) {
            Logger.kelp("browser").attempt("forgetting a site's icon") {
                try FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            }
        }
        icons = icons.filter { sites.contains($0.key) }
        letters = letters.filter { sites.contains($0.key) }
        asked.formIntersection(sites)
    }

    /// The host an icon is kept by, with its port: two dev servers on this Mac are two sites.
    nonisolated static func site(_ address: String) -> String? {
        guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased()),
            let host = url.host?.lowercased(), !host.isEmpty, !host.contains("/")
        else { return nil }
        return host + (url.port.map { ":\($0)" } ?? "")
    }

    private static func image(_ data: Data) -> NSImage? {
        guard let image = NSImage(data: data), image.isValid, image.size.width > 0 else { return nil }
        image.size = NSSize(width: Metrics.appIcon, height: Metrics.appIcon)
        return IconTile.legible(image)
    }

    /// Without the user's cookies, and no more than 1 MB of it.
    nonisolated private static func download(_ url: URL) async -> Data? {
        guard ["http", "https", "data"].contains(url.scheme?.lowercased()) else { return nil }
        do {
            let (data, answer) = try await URLSession.cookieless.data(from: url)
            let code = (answer as? HTTPURLResponse)?.statusCode ?? 200
            return (200..<300).contains(code) && data.count <= 1_000_000 ? data : nil
        } catch {
            Logger.kelp("browser").debug("no icon came: \(error)")
            return nil
        }
    }
}

extension BrowserTab {
    /// The icon the page's head names: the largest up to 64 pt, or one that scales.
    fileprivate func namedIcon() async -> URL? {
        await said(
            """
            const size = l => l.type === 'image/svg+xml' ? 64 : parseInt(l.sizes && l.sizes[0]) || 16;
            const all = [...document.querySelectorAll('link[rel~="icon"]')].filter(l => l.href && size(l) <= 64);
            return all.sort((a, b) => size(b) - size(a))[0]?.href ?? null;
            """
        ).flatMap(URL.init)
    }

    /// The text a script of Kelp's gives, or nil when it gave none or the page went away meanwhile.
    func said(_ script: String) async -> String? {
        do { return try await web.callAsyncJavaScript(script, contentWorld: Self.world) as? String } catch {
            Logger.kelp("browser").debug("a page gave no text: \(error)")
            return nil
        }
    }
}
