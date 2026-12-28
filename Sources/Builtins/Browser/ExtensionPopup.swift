// The small window an extension opens for a page of its own: Bitwarden's, to choose a passkey for the site that asked.
import AppKit
import DesignKit
import KelpKit
import WebKit

/// It stays over Kelp's window, and closing it is an answer: the extension hears of it. Its page has none of Kelp's own
/// scripts, as a master password is typed there.
/// Limit: the page's `alert` and `confirm` show nothing, as in the window under an extension's button.
@available(macOS 15.4, *)
@MainActor
final class ExtensionPopup: NSPanel {
    let context: WKWebExtensionContext
    let page: ExtensionPage
    private unowned let all: WebExtensions

    /// nil once the extension has stopped.
    init?(_ url: URL, at asked: CGRect, of context: WKWebExtensionContext, in all: WebExtensions) {
        guard let setup = context.webViewConfiguration else { return nil }
        (self.context, self.all) = (context, all)
        page = ExtensionPage(WKWebView(frame: .zero, configuration: setup))
        super.init(
            contentRect: .zero, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        page.window = self
        title = context.webExtension.displayShortName ?? context.webExtension.displayName ?? ""
        isReleasedWhenClosed = false
        hidesOnDeactivate = false   // a panel would, and a password is copied from another app
        tabbingMode = .disallowed
        collectionBehavior = .fullScreenAuxiliary
        for button in [NSWindow.ButtonType.miniaturizeButton, .zoomButton] {
            standardWindowButton(button)?.isHidden = true
        }
        (page.web.navigationDelegate, page.web.uiDelegate) = (self, self)
        appearance = over?.effectiveAppearance   // before the page asks which look it is
        page.web.setValue(false, forKey: "drawsBackground")   // until the page has come: its white would flash
        contentView = page.web
        setFrame(place(asked), display: false)
        all.hold(page.web, of: context)
        page.web.load(URLRequest(url: url))
    }

    private var over: NSWindow? { all.app.workbench.mainWindow }

    /// Where the extension wants it, if that is on the screen of Kelp's window, or else at that window's right, under
    /// its bar.
    private func place(_ asked: CGRect) -> NSRect {
        let screen = (over?.screen ?? .main)?.visibleFrame ?? .zero, room = over?.frame ?? screen
        // What it leaves open isn't a number.
        let size = NSSize(
            width: min(asked.size.width.isNaN ? Metrics.sheetWidth : asked.size.width, screen.width),
            height: min(asked.size.height.isNaN ? Metrics.sheetWidth : asked.size.height, screen.height))
        var at = asked.origin
        if at.x.isNaN || at.y.isNaN || !NSRect(origin: at, size: size).intersects(screen) {
            at = NSPoint(
                x: room.maxX - size.width - Metrics.sheetInset, y: room.maxY - size.height - Metrics.barTwoLine)
        }
        return NSRect(
            x: min(max(at.x, screen.minX), screen.maxX - size.width),
            y: min(max(at.y, screen.minY), screen.maxY - size.height), width: size.width, height: size.height)
    }

    func show(withKeys: Bool) {
        over?.addChildWindow(self, ordered: .above)
        if withKeys { makeKeyAndOrderFront(nil) } else { orderFront(nil) }
    }

    override func close() {
        guard let index = all.popups.firstIndex(where: { $0 === self }) else { return }
        all.popups.remove(at: index)
        let below = parent, hadKeys = isKeyWindow
        below?.removeChildWindow(self)
        super.close()
        if hadKeys { below?.makeKey() }
        all.controller.didCloseTab(page, windowIsClosing: true)
        all.controller.didCloseWindow(self)
    }

    /// ⌘W is for this window, not for the tab under it. By key code: a Russian layout sends another letter.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let isClose =
            event.keyCode == 13
            && event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command
        if isClose { close() }
        return isClose || super.performKeyEquivalent(with: event)
    }
}

@available(macOS 15.4, *)
extension ExtensionPopup: WKWebExtensionWindow {
    func tabs(for _: WKWebExtensionContext) -> [any WKWebExtensionTab] { [page] }
    func activeTab(for _: WKWebExtensionContext) -> (any WKWebExtensionTab)? { page }
    func windowType(for _: WKWebExtensionContext) -> WKWebExtension.WindowType { .popup }
    func frame(for _: WKWebExtensionContext) -> CGRect { frame }
    func screenFrame(for _: WKWebExtensionContext) -> CGRect { screen?.frame ?? .zero }
    func setFrame(_ frame: CGRect, for _: WKWebExtensionContext) async throws { setFrame(place(frame), display: true) }
    func focus(for _: WKWebExtensionContext) async throws { makeKeyAndOrderFront(nil) }
    func close(for _: WKWebExtensionContext) async throws { close() }
}

@available(macOS 15.4, *)
extension ExtensionPopup: WKNavigationDelegate, WKUIDelegate {
    /// From here on it stands on paper, as in Chrome: white, or dark if the page says it can be.
    func webView(_ webView: WKWebView, didFinish _: WKNavigation!) {
        webView.setValue(true, forKey: "drawsBackground")
    }

    /// The window has no address to tell a site by, so only the extension's own pages show in it.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard action.targetFrame?.isMainFrame == true, let url = action.request.url,
            !WebExtensions.isOwn(url, of: context), url.absoluteString != "about:blank"
        else { return .allow }
        lead(to: url, action)
        return .cancel
    }
    func webView(
        _ webView: WKWebView, createWebViewWith _: WKWebViewConfiguration, for action: WKNavigationAction,
        windowFeatures _: WKWindowFeatures
    ) -> WKWebView? {
        if let url = action.request.url { lead(to: url, action) }
        return nil
    }
    private func lead(to url: URL, _ action: WKNavigationAction) {
        if WebExtensions.may(open: url, context) {
            all.place?.open(url.absoluteString, inPrivate: false)
        } else if action.isUsers {
            PreviewLinks.openOutside(url)   // a mailto: link opens in Mail
        }
    }

    func webView(
        _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame _: WKFrameInfo
    ) async -> [URL]? { await BrowserTab.files(parameters, on: self) }
    func webViewDidClose(_ webView: WKWebView) { close() }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { close() }
}

/// The page in such a window, which extensions see as its tab.
@available(macOS 15.4, *)
@MainActor
final class ExtensionPage: NSObject, WKWebExtensionTab {
    let web: WKWebView
    fileprivate(set) weak var window: ExtensionPopup?
    init(_ web: WKWebView) { self.web = web }
    func window(for _: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { window }
    func webView(for _: WKWebExtensionContext) -> WKWebView? { web }
    func activate(for _: WKWebExtensionContext) async throws { window?.makeKeyAndOrderFront(nil) }
    func close(for _: WKWebExtensionContext) async throws { window?.close() }
}

@available(macOS 15.4, *)
extension WebExtensions {
    /// A page of the extension's own opens in a small window, if that is what it asks for. Anything else opens in tabs.
    /// Limit: an extension that waits for a site's window to close isn't told when that tab does.
    func open(_ asked: WKWebExtension.WindowConfiguration, for context: WKWebExtensionContext) throws
        -> any WKWebExtensionWindow
    {
        if asked.windowType == .popup, asked.tabURLs.count == 1, let url = asked.tabURLs.first,
            Self.isOwn(url, of: context), let popup = ExtensionPopup(url, at: asked.frame, of: context, in: self)
        {
            popups.append(popup)
            controller.didOpenWindow(popup)
            controller.didOpenTab(popup.page)
            popup.show(withKeys: asked.shouldBeFocused)
            return popup
        }
        for url in asked.tabURLs { try Self.check(url, for: context) }
        for url in asked.tabURLs {
            place?.open(url.absoluteString, inFront: asked.shouldBeFocused, inPrivate: false)
        }
        return window
    }
}
