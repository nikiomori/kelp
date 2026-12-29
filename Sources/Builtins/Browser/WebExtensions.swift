// The browser's extensions: WebKit runs them, those of the Mac's Safari apps and those added from a file. They are the
// web's kind (a folder with manifest.json), not Kelp's own.
import AppKit
import Core
import DesignKit
import KelpKit
import UniformTypeIdentifiers
import WebKit
import WorkbenchKit
import os

/// An extension the user added.
struct AddedExtension: Codable, Equatable, Identifiable {
    let id: String
    var name: String, path: String, on = true
    /// What its store calls it, if it came from one.
    var source: String?
    /// What it asked for later and was allowed, beyond its manifest.
    var allowed: [String]?
    /// Whether it's Kelp's copy of a file, which goes with it, not an app's own.
    var copied: Bool { Paths.inside(path, WebExtensionFiles.folder.path) }
}

@available(macOS 15.4, *)
@MainActor @Observable
final class WebExtensions: NSObject {
    static let key = StateSet.extensionsKey
    static func of(_ app: AppModel) -> WebExtensions { app.part { WebExtensions(app) } }
    @ObservationIgnored let app: AppModel
    @ObservationIgnored let controller: WKWebExtensionController
    /// The extensions that run, by the id each was added with.
    private(set) var running: [String: WKWebExtensionContext] = [:]
    /// Why one that is on doesn't run.
    private(set) var problems: [String: String] = [:]
    /// Those on their way from a store, by what it calls them.
    var coming: Set<String> = []
    /// Whether their stores are asked for new versions now.
    var updating = false
    /// Takes a file from a store. A test gives its own.
    @ObservationIgnored var fetch: (URL) async throws -> URL = ExtensionStores.download
    /// The helpers of the Mac's apps that extensions talk to now, by the id Kelp gave each (`ExtensionApps`).
    @ObservationIgnored var helpers: [String: AsyncStream<String>.Continuation] = [:]
    /// Counts the changes of their buttons, which WebKit tells one by one.
    private(set) var changes = 0
    @ObservationIgnored weak var place: BrowserPlace?
    @ObservationIgnored private(set) lazy var window = ExtensionWindow(self)
    /// The small windows they opened.
    @ObservationIgnored var popups: [ExtensionPopup] = []
    /// The pages of their own that are open, in windows and tabs (`ExtensionAwake`).
    @ObservationIgnored let ownPages = NSMapTable<WKWebView, WKWebExtensionContext>.weakToWeakObjects()
    /// How often a background is kept from going idle. A test has less time.
    @ObservationIgnored var awakeEvery = Duration.seconds(10)
    /// The backgrounds that run, followed by their extension's id (`ExtensionAwake`).
    @ObservationIgnored var backgrounds: [String: NSKeyValueObservation] = [:]
    /// The tabs they were told of, and the one in front.
    @ObservationIgnored private var told: (tabs: [ObjectIdentifier: BrowserTab], front: BrowserTab?) = ([:], nil)

    init(_ app: AppModel) {
        self.app = app
        let id = UUID(uuidString: "6B1D2C0E-51B7-4E0C-9E0B-0C5E6B0F7A11")
        let setup = id.map { WKWebExtensionController.Configuration(identifier: $0) } ?? .default()
        // An app's extension is made for Safari and looks for its name. One from a store is told its own
        // (`ExtensionShim`).
        setup.webViewConfiguration.applicationNameForUserAgent = BrowserTab.safariName
        setup.webViewConfiguration.sharePool()   // an extension its alarm woke had a new one each time, once a minute
        _ = Self.knowsChromes
        controller = WKWebExtensionController(configuration: setup)
        super.init()
        controller.delegate = self
        followKelpd()
    }

    /// Those the user added, kept with the daemon's state.
    var added: [AddedExtension] = [] {
        didSet {
            guard added != oldValue, known else { return }
            app.uiState[Self.key] = Logger.kelp("browser").attempt("keeping the extensions") {
                try JSONValue.from(added)
            }
        }
    }
    @ObservationIgnored private var known = false
    /// Reads those kept, once the daemon's state is there.
    func recall() {
        guard !known, app.uiState.loaded else { return }
        added = read(Self.key) ?? []
        known = true
        // A list this Kelp can't read, as a newer one wrote it, is put aside, and is back once it can be read.
        let aside = Self.key + ".unread"
        if let list = app.uiState[Self.key], read(Self.key) == nil {
            app.uiState[aside] = list
        } else if let back = read(aside) {
            added = back + added.filter { one in !back.contains { $0.id == one.id } }
            app.uiState[aside] = nil
        }
    }

    private func read(_ key: String) -> [AddedExtension]? {
        app.uiState[key].flatMap { value in
            Logger.kelp("browser").attempt("reading the extensions") { try value.decode([AddedExtension].self) }
        }
    }

    /// Runs those that are on, once the browser is there, and tells them of its tabs.
    func start(in place: BrowserPlace) {
        guard self.place == nil else { return }
        self.place = place
        recall()
        track(owner: self) { [weak self] in
            self?.added.filter(\.on).map(\.id) ?? []
        } changed: { [weak self] _ in
            self?.follow()
        }
        track(owner: self) { [weak place] in
            Values(
                place?.tabs.front, place?.shut, place?.live.mapValues { [$0.uri, $0.page.title ?? "", "\($0.loading)"] }
            )
        } changed: { [weak self] _ in
            self?.tellTabs()
        }
        Task { await updateDaily() }
    }

    func stop(_ id: String) {
        problems[id] = nil
        guard let context = running[id] else { return }
        for popup in popups where popup.context === context { popup.close() }
        let tabs = endPages(of: context)   // before its background: see `ExtensionAwake`
        Logger.kelp("browser").attempt("stopping an extension") { try controller.unload(context) }
        (running[id], backgrounds[id]) = (nil, nil)
        for (tab, address) in tabs { place?.renew(tab, at: address) }
    }
    func follow() {
        let on = added.filter(\.on)
        for id in running.keys where !on.contains(where: { $0.id == id }) { stop(id) }
        problems = problems.filter { problem in on.contains { $0.id == problem.key } }
        for one in on where running[one.id] == nil && problems[one.id] == nil { Task { await run(one) } }
    }

    /// Runs an extension with what the user agreed to when they added it: all that its manifest asks for.
    /// Limit: a page that opened before it runs gets it once it loads again.
    private func run(_ one: AddedExtension) async {
        do {
            let folder = URL(fileURLWithPath: one.path)
            if one.copied { try ExtensionShim.add(to: folder) }   // a newer Kelp knows more of what is missing
            let context = WKWebExtensionContext(for: try await Self.read(folder))
            Self.name(context, one.id)
            for permission in context.webExtension.requestedPermissions {
                context.setPermissionStatus(.grantedExplicitly, for: permission)
            }
            for pattern in context.webExtension.allRequestedMatchPatterns {
                context.setPermissionStatus(.grantedExplicitly, for: pattern)
            }
            for more in one.allowed ?? [] {
                if let pattern = Self.pattern(more) {
                    context.setPermissionStatus(.grantedExplicitly, for: pattern)
                } else {
                    context.setPermissionStatus(.grantedExplicitly, for: WKWebExtension.Permission(rawValue: more))
                }
            }
            guard running[one.id] == nil, added.contains(where: { $0.id == one.id && $0.on }) else { return }
            context.isInspectable = true
            try controller.load(context)
            running[one.id] = context
            for tab in place?.live.values.filter(\.waitsForItsExtension) ?? [] {
                place?.renew(tab, at: tab.uri)   // it was made before its extension ran
            }
        } catch { problems[one.id] = error.localizedDescription }
    }

    /// Its name and address stay the same, so what it keeps does too. One from Chrome's store has those it has there:
    /// a server that answers only its own extension (Raindrop's) and a page that calls it look for them.
    static func name(_ context: WKWebExtensionContext, _ id: String) {
        context.uniqueIdentifier = id
        let scheme = ExtensionStores.isChromes(id) ? "chrome-extension" : "webkit-extension"
        if let base = URL(string: "\(scheme)://\(id.lowercased())") { context.baseURL = base }
    }
    private static let knowsChromes: Void = WKWebExtension.MatchPattern.registerCustomURLScheme("chrome-extension")

    static func read(_ url: URL) async throws -> WKWebExtension {
        if url.pathExtension == "appex", let bundle = Bundle(url: url) {
            return try await WKWebExtension(appExtensionBundle: bundle)
        }
        return try await WKWebExtension(resourceBaseURL: url)
    }

    /// How a tab of the browser is set up: with the extensions, or for a page of an extension's own, as that wants.
    func setup(for address: String) -> WKWebViewConfiguration {
        if let url = URL(string: address), let own = controller.extensionContext(for: url)?.webViewConfiguration {
            return own
        }
        let usual = WKWebViewConfiguration.pooled()
        usual.webExtensionController = controller
        return usual
    }

    // MARK: adding and removing

    /// Adds an extension once the user has seen what it can do.
    func add(_ url: URL, from store: String? = nil) async {
        do {
            let isApp = url.pathExtension == "appex"
            let id = store.flatMap { ExtensionStores.isChromes($0) ? $0 : nil } ?? UUID().uuidString
            guard !added.contains(where: { $0.id == id }) else { return }
            WebExtensionFiles.remove(id)   // left by one that didn't come whole
            let folder = isApp ? url : try await WebExtensionFiles.keep(url, as: id, app)
            let read = try await Self.read(folder),
                name = read.displayName ?? url.deletingPathExtension().lastPathComponent
            guard
                await confirm(
                    String(localized: "Add “\(name)” to Kelp’s browser?"), detail: Self.can(read),
                    action: String(localized: "Add"))
            else { return isApp ? () : WebExtensionFiles.remove(id) }
            added.append(AddedExtension(id: id, name: name, path: folder.path, source: store))
            Banner.show(String(localized: "\(name) is on. Reload the pages that are open to use it there."))
        } catch {
            Banner.show(
                String(localized: "Couldn’t add \(store ?? url.lastPathComponent): \(error.localizedDescription)"),
                style: .error
            )
        }
    }

    /// Asks for a file or a folder, and adds what is in it.
    func choose() async {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.zip, .folder] + ["xpi", "crx"].compactMap { UTType(filenameExtension: $0) }
        if await runSheet(panel) == .OK, let url = panel.url { await add(url) }
    }

    /// What an extension can do, for the question before it's added.
    static func can(_ read: WKWebExtension) -> String {
        let sites = read.allRequestedMatchPatterns
        var lines: [String] = []
        if sites.contains(where: { $0.matchesAllHosts || $0.matchesAllURLs }) {
            lines.append(String(localized: "It can read and change every page you open, with what you type there."))
        } else if !sites.isEmpty {
            let hosts = Set(sites.compactMap(\.host)).sorted().prefix(6).joined(separator: ", ")
            lines.append(String(localized: "It can read and change pages on \(hosts)."))
        }
        let asks = Set(read.requestedPermissions.map(\.rawValue))
        if !asks.isDisjoint(with: ["tabs", "webNavigation", "webRequest"]) {
            lines.append(String(localized: "It sees which pages you go to."))
        }
        if asks.contains("nativeMessaging") { lines.append(String(localized: "It can talk to its app on this Mac.")) }
        if asks.contains("cookies") { lines.append(String(localized: "It can use your logins on those sites.")) }
        if lines.isEmpty { lines.append(String(localized: "It asks for no pages.")) }
        return lines.joined(separator: "\n")
    }

    func remove(_ one: AddedExtension) async {
        guard
            await confirm(
                String(localized: "Remove “\(one.name)”?"), detail: String(localized: "What it keeps goes with it."),
                action: String(localized: "Remove"), destructive: true)
        else { return }
        await forget(one)
        added.removeAll { $0.id == one.id }
        if one.copied { WebExtensionFiles.remove(one.id) }
    }

    func turn(_ id: String, on: Bool) {
        if let index = added.firstIndex(where: { $0.id == id }) { added[index].on = on }
    }

    /// Where the window an extension's button opens hangs.
    @ObservationIgnored weak var anchor: NSView?

    // MARK: tabs

    private func tellTabs() {
        guard let place else { return }
        let open = window.pages, shown = place.ownPage
        let now = Dictionary(open.map { (ObjectIdentifier($0), $0) }, uniquingKeysWith: { one, _ in one })
        for (id, tab) in told.tabs where now[id] == nil { controller.didCloseTab(tab, windowIsClosing: false) }
        for (id, tab) in now where told.tabs[id] == nil { controller.didOpenTab(tab) }
        for (id, tab) in now where told.tabs[id] != nil {
            controller.didChangeTabProperties([.URL, .title, .loading], for: tab)
        }
        if let front = shown, front !== told.front {
            controller.didActivateTab(front, previousActiveTab: told.front.flatMap { now[ObjectIdentifier($0)] })
        }
        told = (now, shown)
    }
}

@available(macOS 15.4, *)
extension WebExtensions: WKWebExtensionControllerDelegate {
    func webExtensionController(_: WKWebExtensionController, openWindowsFor _: WKWebExtensionContext)
        -> [any WKWebExtensionWindow]
    { [window] + popups }
    func webExtensionController(_: WKWebExtensionController, focusedWindowFor _: WKWebExtensionContext)
        -> (any WKWebExtensionWindow)?
    { popups.first(where: \.isKeyWindow) ?? window }

    func webExtensionController(
        _: WKWebExtensionController, openNewWindowUsing asked: WKWebExtension.WindowConfiguration,
        for context: WKWebExtensionContext
    ) async throws -> (any WKWebExtensionWindow)? { try open(asked, for: context) }

    func webExtensionController(
        _: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration,
        for context: WKWebExtensionContext
    ) async throws -> (any WKWebExtensionTab)? {
        if let url = configuration.url { try Self.check(url, for: context) }
        return place?.open(
            configuration.url?.absoluteString ?? PlaceTabs.blank, inFront: configuration.shouldBeActive,
            inPrivate: false)
    }
    func webExtensionController(_: WKWebExtensionController, openOptionsPageFor context: WKWebExtensionContext)
        async throws
    {
        guard let page = context.optionsPageURL else { return }
        place?.open(page.absoluteString, inPrivate: false)
    }
    func webExtensionController(
        _: WKWebExtensionController, didUpdate _: WKWebExtension.Action, forExtensionContext _: WKWebExtensionContext
    ) {
        changes += 1
    }
    func webExtensionController(
        _: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action,
        for context: WKWebExtensionContext
    ) async throws {
        guard
            let over = [anchor, place?.frontPage?.placeBar.add, place?.pane].compactMap({ $0 }).first(where: {
                $0.window != nil
            }
            )
        else { return }
        // WebKit shows it light, and a page that began dark is told so on its way: Bitwarden's then wore half of each.
        // So it keeps Kelp's look, on paper as in Chrome: white, or dark only for a page that says it can be. The
        // system's own look, on in these windows, would make every page dark, black words or not.
        action.popupPopover?.appearance = over.effectiveAppearance
        if let web = action.popupWebView { hold(web, of: context) }
        action.popupWebView?.setValue(false, forKey: "useSystemAppearance")
        action.popupWebView?.setValue(true, forKey: "drawsBackground")
        action.popupPopover?.show(relativeTo: .zero, of: over, preferredEdge: .minY)
    }

    // What an extension asks for later, beyond what it was added with, the user is asked.
    func webExtensionController(
        _: WKWebExtensionController, promptForPermissions permissions: Set<WKWebExtension.Permission>,
        in _: (any WKWebExtensionTab)?, for context: WKWebExtensionContext
    ) async -> (Set<WKWebExtension.Permission>, Date?) {
        let names = permissions.map {
            $0 == .nativeMessaging ? String(localized: "To talk to its app on this Mac") : $0.rawValue
        }.sorted().joined(separator: ", ")
        return (await allows(names, context, permissions.map(\.rawValue)) ? permissions : [], nil)
    }
    func webExtensionController(
        _: WKWebExtensionController, promptForPermissionToAccess urls: Set<URL>, in _: (any WKWebExtensionTab)?,
        for context: WKWebExtensionContext
    ) async -> (Set<URL>, Date?) {
        let sites = Set(urls.compactMap { $0.host }).sorted().prefix(6).joined(separator: ", ")
        let kept = urls.compactMap { url in url.host.map { "\(url.scheme ?? "https")://\($0)/*" } }
        return (await allows(sites, context, kept) ? urls : [], nil)
    }
    func webExtensionController(
        _: WKWebExtensionController, promptForPermissionMatchPatterns patterns: Set<WKWebExtension.MatchPattern>,
        in _: (any WKWebExtensionTab)?, for context: WKWebExtensionContext
    ) async -> (Set<WKWebExtension.MatchPattern>, Date?) {
        let sites = patterns.map(\.string).sorted().prefix(6).joined(separator: ", ")
        return (await allows(sites, context, patterns.map(\.string)) ? patterns : [], nil)
    }
    /// Asks, and keeps a yes: WebKit forgets it once the extension stops.
    private func allows(_ what: String, _ context: WKWebExtensionContext, _ all: [String]) async -> Bool {
        let yes = await confirm(
            String(localized: "“\(context.webExtension.displayName ?? "")” asks for more"), detail: what,
            action: String(localized: "Allow"), cancel: String(localized: "Don’t Allow"))
        if yes, let index = added.firstIndex(where: { $0.id == context.uniqueIdentifier }) {
            added[index].allowed = Set(added[index].allowed ?? []).union(all).sorted()
        }
        return yes
    }
    /// The pages a kept permission names, or nil when it is one of the other kind ("cookies").
    static func pattern(_ kept: String) -> WKWebExtension.MatchPattern? {
        guard kept.contains("://") || kept == "<all_urls>" else { return nil }
        return Logger.kelp("browser").attempt("reading a permission") { try WKWebExtension.MatchPattern(string: kept) }
    }
}

extension PlaceSidebar {
    /// Shows the extensions' button at the list's foot, also before there is one: they are added there.
    func followExtensions() {
        spaces.show(extensions: false, news: false)
        guard #available(macOS 15.4, *) else { return }
        let all = WebExtensions.of(place.app)
        spaces.extensions = { all.menu(from: $0) }
        track(owner: self) { [weak place] in
            _ = all.changes
            return all.hasNews(on: place?.ownPage)
        } changed: { [weak self] in
            self?.spaces.show(extensions: true, news: $0)
        }
    }
}
