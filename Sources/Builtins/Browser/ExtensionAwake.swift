// An extension's background stays while one of the extension's own pages is open, and goes after the last of them.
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
}
