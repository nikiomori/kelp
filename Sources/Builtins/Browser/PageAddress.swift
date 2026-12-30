// The address a page stands under.
import Foundation
import WebKit

extension BrowserTab {
    /// WebKit gives out the address a load goes to before anything came of it. A page's script can choose one that
    /// never answers, and would stand under that site's name for as long. So where the page goes by itself shows once
    /// it is there, or while nothing of the page before is in sight.
    var whereItIs: URL? { asked.going != nil || failed != nil || !hasDrawn ? web.url : committed }

    /// The address of the document that is there: nothing's, for a window that another page wrote in.
    /// Limit: it isn't public. Without it a page can stand under the address it goes to, as before.
    var committed: URL? {
        guard web.responds(to: Selector(("_committedURL"))) else { return web.url }
        return web.value(forKey: "_committedURL") as? URL ?? URL(string: "about:blank")
    }

    /// The page goes somewhere by itself, though the user had begun to.
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard asked.going != nil, navigation !== asked.going else { return }
        asked.going = nil
        showPage()
    }
}
