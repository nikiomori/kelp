import AppKit
import Core
import DesignKit
import WebKit
import WorkbenchKit

/// Links clicked in a rendered preview (Markdown, notebooks) open elsewhere instead of replacing the preview: web pages
/// in a browser tab, the repo's files in their own tab, and mail in the mail app. Jumps within the page (#heading) stay
/// in the page. Nothing else opens: the page may come from a cloned repository, and a link to its `tool.app` or to some
/// other app's URL scheme would run it (files from `git clone` carry no quarantine for Gatekeeper to check).
/// For the same reason, no code from the page itself runs (an agent's HTML page, a notebook's output). Its scripts are
/// off, Kelp's scripts run beside it in a world of their own (`load`), and its main frame stays on what Kelp loaded,
/// so no meta refresh or form can take it away.
@MainActor
package final class PreviewLinks: NSObject, WKNavigationDelegate {
    package enum Target: Equatable { case web(String), file(String), mail(URL), refused }
    private let app: AppModel
    /// What `load` showed last. It is the one place the main frame may go other than by a clicked link.
    private var shown = "about:blank"
    /// Whether the page shown may run scripts. Only a page Kelp made entirely may (a design's canvas), and its
    /// agent-written parts sit in frames sandboxed without scripts. WebKit draws no `srcdoc` frame while the page's
    /// scripts are off.
    private var pageScripts = false
    package init(app: AppModel) { self.app = app }
    /// Called when the page's process ended (it ran out of memory, or WebKit crashed): the page is gone from the view.
    package var onEnded: (() -> Void)?

    package func webViewWebContentProcessDidTerminate(_: WKWebView) { onEnded?() }

    /// Called when a page has come whole.
    package var onShown: (() -> Void)?

    package func webView(_: WKWebView, didFinish _: WKNavigation!) { onShown?() }

    /// Loads `html` as the preview's page. Kelp's `scripts` (JavaScript) run in `world`, in order, once the document is
    /// read. The tab's message handlers belong to that world, not to the page's.
    package func load(
        _ html: String, baseURL: URL?, scripts: [String] = [], world: WKContentWorld = .defaultClient,
        pageScripts: Bool = false, in web: WKWebView
    ) {
        self.pageScripts = pageScripts
        let uc = web.configuration.userContentController
        uc.removeAllUserScripts()
        for script in scripts {
            uc.addUserScript(
                WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world))
        }
        shown = baseURL.map(Self.sansFragment) ?? "about:blank"
        web.loadHTMLString(html, baseURL: baseURL)
    }

    package func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction, preferences: WKWebpagePreferences,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        preferences.allowsContentJavaScript = pageScripts
        decisionHandler(policy(action, in: webView), preferences)
    }

    private func policy(_ action: WKNavigationAction, in webView: WKWebView) -> WKNavigationActionPolicy {
        let url = action.request.url
        guard action.navigationType == .linkActivated, let url else {
            // The page's frames may load whatever they load (their scripts are off too), but the page itself stays.
            return action.targetFrame?.isMainFrame == false || url.map(Self.sansFragment) == shown ? .allow : .cancel
        }
        if url.fragment != nil, Self.sansFragment(url) == webView.url.map(Self.sansFragment) { return .allow }
        Self.open(url, in: app)
        return .cancel
    }

    /// Opens a clicked link by its `target`. A web page opens as a browser tab and a file as a tab (asking first with
    /// `ask` when it's outside the projects, as a `kelp://` link does). Mail opens in Mail, and anything else is
    /// refused.
    package static func open(_ url: URL, in app: AppModel, ask: (@MainActor (String) async -> Bool)? = nil) {
        switch target(url) {
        case .web(let address): app.workbench.open(address)
        case .file(let path):
            KelpLinks(app).whenAllowed(path, ask: ask ?? KelpLinks.askToOpen) { app.workbench.open(TabURI.file(path)) }
        case .mail(let mail): openOutside(mail)
        case .refused: refuse(url)
        }
    }

    /// A local link (localhost, 127.0.0.1) opened in a remote project points at its host. Returns `url` with the port
    /// forwarded to it on this Mac. Any other link, or one in a project on this Mac, comes back unchanged; nil when the
    /// port can't be forwarded (a banner says why). A terminal's ⌘-click and ⌘P's pasted link both come here.
    package static func hostLink(_ url: String, in wid: String?, _ app: AppModel) async -> String? {
        guard let wid, app.worktree(wid).flatMap({ RemoteHost.of($0.path) }) != nil,
            var components = URLComponents(string: url), ["localhost", "127.0.0.1"].contains(components.host)
        else { return url }
        guard let forward = await app.call(PortsForward(worktreeId: wid, port: components.port ?? 80)) else {
            return nil
        }
        components.port = forward.port
        return components.string
    }

    /// Opens a web page, or an HTML file Kelp wrote (a page exported to show it at its own width), in the Mac's other
    /// browser, as that browser's page: never by the file's own handler, so nothing else runs it.
    package static func openInBrowser(_ url: URL) {
        guard url.isFileURL ? url.pathExtension == "html" : ["http", "https"].contains(url.scheme?.lowercased()),
            let browser = otherBrowser
        else { return refuse(url) }
        handToBrowser(url, browser)
    }
    /// A test's stands in for the Mac's.
    static var handToBrowser: (_ url: URL, _ browser: URL) -> Void = {
        NSWorkspace.shared.open([$0], withApplicationAt: $1, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Whether the Mac opens web links in Kelp.
    package static var kelpOpensLinks: Bool {
        guard let web = URL(string: "https://example.com"), let now = NSWorkspace.shared.urlForApplication(toOpen: web)
        else { return false }
        return Bundle(url: now)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    /// The Mac's web browser, or another one there is while that is Kelp itself.
    package static var otherBrowser: URL? {
        guard let web = URL(string: "https://example.com") else { return nil }
        let all = NSWorkspace.shared.urlsForApplications(toOpen: web)
        return other(than: NSWorkspace.shared.urlForApplication(toOpen: web), among: all) {
            Bundle(url: $0)?.bundleIdentifier
        }
    }
    static func other(than usual: URL?, among all: [URL], id: (URL) -> String?) -> URL? {
        let others = ([usual].compactMap { $0 } + all).filter { id($0)?.hasPrefix("dev.kelp.app") != true }
        return others.first == usual ? usual : others.first { id($0) == "com.apple.Safari" } ?? others.first
    }

    /// The one place Kelp hands a URL to macOS to open in another app (ArchitectureTests enforces that). It opens a web
    /// page, mail, or a pane of System Settings. A file, an app or another app's scheme could run something, so those
    /// are refused here; another app's link opens once the user says so (`openInApp`).
    package static func openOutside(_ url: URL) {
        guard opensOutside(url) else { return refuse(url) }
        hand(url)
    }
    /// A test's stands in for the Mac's.
    static var hand: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// Shows a bot's chat in OpenBot, which a button that says so asks for.
    package static func openInOpenBot(_ bot: String) { if let link = Bot.link(bot) { hand(link) } }

    /// Opens a link to another app (vscode://, linear://), from a terminal's ⌘-click or an agent's `kelp open`, once
    /// the user says so in a sheet naming the app macOS would use. Its Always keeps the answer for that kind of link
    /// (`SettingKeys.appLinks`, listed in Settings › General). Web pages, mail and System Settings go as `openOutside`
    /// sends them. A file's link, Kelp's own and a kind no app here opens are refused, as before. A web page's is asked
    /// about each time: an Always given in a terminal is no word about every site. One it goes to by itself is so also
    /// for mail and System Settings, and is refused without a word. `opener`, `ask` and `open` stand in for macOS and
    /// the sheet in tests.
    package static func openInApp(
        _ url: URL, in app: AppModel, from source: AppLinkSource = .kelp, opener: ((URL) -> URL?)? = nil,
        ask: (@MainActor (NSAlert) async -> Bool)? = nil,
        open: (@MainActor (URL) -> Void)? = nil
    ) async {
        if source != .page, opensOutside(url) { return openOutside(url) }
        guard let kind = url.scheme?.lowercased(), let name = appName(url, opener: opener) else {
            return source == .page ? () : refuse(url)
        }
        if source != .kelp || !app.settings[SettingKeys.appLinks].contains(kind) {
            let alert = question(url, app: name)
            alert.showsSuppressionButton = source == .kelp
            guard await (ask ?? { await runSheet($0) == .alertFirstButtonReturn })(alert) else { return }
            if alert.suppressionButton?.state == .on {
                app.settings.set(
                    SettingKeys.appLinks, app.settings[SettingKeys.appLinks].filter { $0 != kind } + [kind])
            }
        }
        (open ?? hand)(url)
    }

    /// Where a link to another app comes from: Kelp's own places, a click on a web page, or such a page by itself.
    package enum AppLinkSource { case kelp, click, page }

    /// The question before a link opens in another app: which app, the link itself, and Always for its kind.
    static func question(_ url: URL, app name: String) -> NSAlert {
        let alert = NSAlert(
            question: String(localized: "Open the link in \(name)?"), detail: url.absoluteString,
            action: String(localized: "Open"))
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = String(localized: "Always open \(url.scheme?.lowercased() ?? ""):// links")
        return alert
    }

    /// The name of the app macOS would open a link to another app in. Nil for a page, a file and Kelp's own links,
    /// which never go to another app this way, and for a kind no app here opens.
    static func appName(_ url: URL, opener: ((URL) -> URL?)? = nil) -> String? {
        guard let kind = url.scheme?.lowercased(), !["http", "https", "file", "kelp"].contains(kind),
            let app = (opener ?? { NSWorkspace.shared.urlForApplication(toOpen: $0) })(url)
        else { return nil }
        let name = FileManager.default.displayName(atPath: app.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    /// The mail (mailto:) or link to another app (linear://…) that `kelp open` names: mail opens in Mail, and another
    /// app's link asks as a ⌘-click on it does (`openInApp`). Nil for what opens as before: Kelp's tabs, a page, a
    /// file, and a kind no app here opens.
    static func appLink(_ uri: String, in app: AppModel, opener: ((URL) -> URL?)? = nil) -> URL? {
        guard !TabURI.runs(uri), app.extensions.tabProvider(for: uri) == nil, let url = URL(string: uri),
            target(url) == .mail(url) || target(url) == .refused && appName(url, opener: opener) != nil
        else { return nil }
        return url
    }
    static func opensOutside(_ url: URL) -> Bool {
        ["http", "https", "mailto", "x-apple.systempreferences"].contains(url.scheme?.lowercased() ?? "")
    }

    /// Says why nothing opened, with the link to copy. A terminal's links follow the same rules (`target`).
    private static func refuse(_ url: URL) {
        Banner.show(
            String(localized: "Kelp opens links to web pages and files only, not “\(url.absoluteString)”."),
            action: (
                String(localized: "Copy Link"),
                {
                    copyText(url.absoluteString)
                }
            ))
    }

    package static func target(_ url: URL) -> Target {
        switch url.scheme?.lowercased() {
        case "http", "https": return .web(url.absoluteString)
        case "mailto": return .mail(url)
        case "file" where isPlainFile(url.resolvingSymlinksInPath()): return .file(url.resolvingSymlinksInPath().path)
        // A remote project's file is on its host, so its tab reads it from there, and nothing here runs.
        case "file" where Remotes(home: Paths.root).containing(url.standardizedFileURL.path) != nil:
            return .file(url.standardizedFileURL.path)
        default: return .refused
        }
    }

    /// Whether the URL is a regular file, so not a folder, an app or any other bundle (which the Finder would launch).
    private static func isPlainFile(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
    }

    private static func sansFragment(_ url: URL) -> String { url.absoluteString.components(separatedBy: "#")[0] }
}

extension WKNavigationAction {
    /// Whether the user's click or key led to it. WebKit has no public word for it; without its own it counts as so.
    package var isUsers: Bool {
        !responds(to: Selector(("_isUserInitiated"))) || value(forKey: "_isUserInitiated") as? Bool != false
    }
}
