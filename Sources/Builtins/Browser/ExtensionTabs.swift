// The browser's tabs as its extensions see them, and the tabs that show an extension's own pages.
import AppKit
import KelpKit
import WebKit

/// The browser as an extension sees it: one window, with the tabs whose pages are loaded. It never sees a private one,
/// nor one of a space that is shut.
@available(macOS 15.4, *)
@MainActor
final class ExtensionWindow: NSObject, WKWebExtensionWindow {
    private unowned let all: WebExtensions
    init(_ all: WebExtensions) { self.all = all }
    var pages: [BrowserTab] {
        all.place.map { place in place.openPages.compactMap { place.live[$0.id] } } ?? []
    }
    func tabs(for _: WKWebExtensionContext) -> [any WKWebExtensionTab] { pages }
    func activeTab(for _: WKWebExtensionContext) -> (any WKWebExtensionTab)? {
        all.place?.ownPage
    }
    func windowType(for _: WKWebExtensionContext) -> WKWebExtension.WindowType { .normal }
    func isPrivate(for _: WKWebExtensionContext) -> Bool { false }
    func frame(for _: WKWebExtensionContext) -> CGRect { all.place?.view.window?.frame ?? .zero }
    /// Without it WebKit takes the window's height for its place from the top, and an extension puts its own by that.
    func screenFrame(for _: WKWebExtensionContext) -> CGRect { all.place?.view.window?.screen?.frame ?? .zero }
}

@available(macOS 15.4, *)
extension BrowserTab: WKWebExtensionTab {
    private var extensions: WebExtensions { .of(app) }
    func window(for _: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { extensions.window }
    func indexInWindow(for _: WKWebExtensionContext) -> Int {
        extensions.window.pages.firstIndex { $0 === self } ?? NSNotFound
    }
    func webView(for _: WKWebExtensionContext) -> WKWebView? { web }
    func title(for _: WKWebExtensionContext) -> String? { page.title }
    func url(for _: WKWebExtensionContext) -> URL? { page.url }
    func isLoadingComplete(for _: WKWebExtensionContext) -> Bool { !loading }
    func isPinned(for _: WKWebExtensionContext) -> Bool { home?.tabs[home?.id(of: self)]?.pinned == true }
    func isSelected(for _: WKWebExtensionContext) -> Bool { home?.frontPage === self }
    func loadURL(_ url: URL, for context: WKWebExtensionContext) async throws {
        try WebExtensions.check(url, for: context)
        load(url.absoluteString)
    }
    func activate(for _: WKWebExtensionContext) async throws { home?.id(of: self).map { home?.all.show($0) } }
    func close(for _: WKWebExtensionContext) async throws { home?.close(self) }
}

extension BrowserTab {
    /// Where an extension's own pages are: at WebKit's address, or at Chrome's for one from Chrome's store.
    static let extensionSchemes: Set<String> = ["webkit-extension", "chrome-extension"]
    static func isExtensions(_ url: URL?) -> Bool { url?.scheme.map(extensionSchemes.contains) == true }
    /// Only the browser's own tabs have its extensions: beside an agent a page is as the agent's work made it.
    static func setup(for address: String, home: BrowserPlace?) -> WKWebViewConfiguration {
        guard #available(macOS 15.4, *), let home else { return .pooled() }
        let all = WebExtensions.of(home.app)
        all.start(in: home)
        return all.setup(for: address)
    }
}

extension BrowserTab {
    /// Whether `url` can't load in this tab's page, but would in one made anew: it is an extension's own and this page
    /// isn't, or the other way round.
    func needsNewPage(for url: URL) -> Bool {
        guard #available(macOS 15.4, *), home != nil else { return false }
        let mine = asked.extensionPage
        guard Self.isExtensions(url) else { return mine != nil && url.scheme?.hasPrefix("http") == true }
        return mine != url.host && WebExtensions.of(app).controller.extensionContext(for: url) != nil
    }
    /// Whether the tab was made for an extension's own page before that extension ran.
    var waitsForItsExtension: Bool {
        URL(string: uri).map { Self.isExtensions($0) && needsNewPage(for: $0) } ?? false
    }
}

@available(macOS 15.4, *)
extension WebExtensions {
    /// An extension sends a tab to the web, to an empty page or to a page of its own, never to a file of this Mac.
    static func check(_ url: URL, for context: WKWebExtensionContext) throws {
        if !may(open: url, context) { throw URLError(.unsupportedURL) }
    }
    static func may(open url: URL, _ context: WKWebExtensionContext) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased()) || url.absoluteString == "about:blank"
            || isOwn(url, of: context)
    }
    static func isOwn(_ url: URL, of context: WKWebExtensionContext) -> Bool {
        url.scheme == context.baseURL.scheme && url.host == context.baseURL.host
    }
}
