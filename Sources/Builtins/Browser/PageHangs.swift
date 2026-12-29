// A page that hangs: a script of its own that never ends keeps its process, and with it every key and the next page.
import DesignKit
import Foundation
import KelpKit
import WebKit

extension BrowserTab {
    /// WebKit says so once the page hasn't answered a click or a key for three seconds, and again when it does.
    /// Limit: these aren't public. Without them such a page keeps the keys, and Reload waits for it.
    @objc(_webViewWebProcessDidBecomeUnresponsive:)
    func webViewHangs(_ webView: WKWebView) { asked.hangs = true }
    @objc(_webViewWebProcessDidBecomeResponsive:)
    func webViewAnswers(_ webView: WKWebView) { asked.hangs = false }

    /// Ends the process of a page that hangs and goes to `url` in another. Returns whether it hung.
    func leaveHanging(for url: URL) -> Bool {
        guard asked.hangs, let pid = webProcess else { return false }
        (asked.hangs, asked.next) = (false, url)
        kill(pid, SIGKILL)   // `webViewWebContentProcessDidTerminate` goes on
        return true
    }

    /// Opens the page again after its process quit.
    func comeBack() {
        asked.quit = false
        let kept = reopening, next = asked.next
        (reopening, asked.next) = (nil, nil)
        // As it was, a page that answers a form would send the form once more: a second order, a second payment.
        if let url = next ?? (holds.posted ? page.url : nil) {
            asked.going = web.load(URLRequest(url: url))
        } else if let kept {
            web.interactionState = kept
        } else {
            reloadPage()
        }
    }

    /// Esc, when the page has no use for it. In a quick look it closes the card.
    func stopsLoading() -> Bool {
        guard web.isLoading, home?.glance?.page !== self else { return false }
        web.stopLoading()
        return true
    }
}
