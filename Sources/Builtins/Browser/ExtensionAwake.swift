// An extension's background answers also while the Mac is busy, stays while one of the extension's own pages is open,
// and goes after the last of them.
import KelpKit
import WebKit

/// WebKit puts an idle background away after 30 seconds. On macOS 27.3.1, when that is before the extension's last page
/// has gone, the process it ran in is left behind; every later start lands in there, without the extension's
/// functions, and fails until Kelp is started again. The window under an extension's button, open for 35 seconds and
/// closed, was enough.
@available(macOS 15.4, *)
extension WebExtensions {
    /// Takes note of a page of the extension's own, and keeps its background from going idle while the page is there.
    /// What it gives ends once the page is gone.
    @discardableResult func hold(_ web: WKWebView, of context: WKWebExtensionContext) -> Task<Void, any Error>? {
        guard ownPages.object(forKey: web) == nil else { return nil }
        ownPages.setObject(context, forKey: web)
        guard context.webExtension.hasBackgroundContent else { return nil }
        return Task { [weak web, weak context, awakeEvery] in
            while web != nil, let context, context.isLoaded {
                context.loadBackgroundContent { _ in }   // one that runs is only given its 30 seconds anew
                try await Task.sleep(for: awakeEvery)
            }
        }
    }

    /// Ends the extension's own pages now, not once nothing holds them. Gives its tabs, to be made anew.
    /// Limit: the way to end a page at once isn't public. Without it WebKit ends them a moment too late.
    func endPages(of context: WKWebExtensionContext) -> [(tab: BrowserTab, address: String)] {
        let pages = (ownPages.keyEnumerator().allObjects as? [WKWebView] ?? [])
            .filter { ownPages.object(forKey: $0) === context }
        let tabs = (place?.live.values.filter { pages.contains($0.web) } ?? []).map { ($0, $0.uri) }
        let close = Selector(("_close"))
        for page in pages where page.responds(to: close) { page.perform(close) }
        return tabs
    }

    /// WebKit gives a background the lowest priority until a window of its extension shows. While the Mac is busy, as
    /// with agents that build, it then gets no time at all: a site that asked for a passkey waited half a minute, until
    /// the user pressed the password manager's button. A script under way has the priority of a page in sight, so one
    /// that never ends runs in each background; WebKit still puts an idle one away.
    /// Limit: WebKit's word of a new background isn't public. Without it they run as WebKit has them.
    @objc(_webExtensionController:didCreateBackgroundWebView:forExtensionContext:)
    func webExtensionController(
        _: WKWebExtensionController, didCreateBackground web: WKWebView, for context: WKWebExtensionContext
    ) {
        // Its page is still to come, and would end a script that ran before it.
        backgrounds[context.uniqueIdentifier] = web.observe(\.isLoading) { web, _ in
            MainActor.assumeIsolated {   // WebKit changes it on the main thread
                guard !web.isLoading else { return }
                web.callAsyncJavaScript(Self.staysUnderWay, in: nil, in: .world(name: "kelp.awake")) { _ in }
            }
        }
    }
    /// The page holds the promise, or WebKit would take the script for one that nothing can end.
    private static let staysUnderWay = "await new Promise(done => { globalThis.kelpAwake = done; })"
}
