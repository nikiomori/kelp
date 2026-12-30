// A page that hangs: a script of its own that never ends keeps its process, and with it every key and the next page.
import DesignKit
import Foundation
import KelpKit
import WebKit

extension BrowserTab {
    /// WebKit says so once the page hasn't answered a click or a key for three seconds, and again when it does. Where
    /// the user went meanwhile waits for it too.
    /// Limit: these aren't public. Without them such a page keeps the keys, and Reload waits for it.
    @objc(_webViewWebProcessDidBecomeUnresponsive:)
    func webViewHangs(_ webView: WKWebView) {
        asked.hangs = true
        if asked.going != nil, let url = web.url { _ = leaveHanging(for: url) }
    }
    @objc(_webViewWebProcessDidBecomeResponsive:)
    func webViewAnswers(_ webView: WKWebView) { asked.hangs = false }

    /// Ends the process of a page that hangs, and goes to `url` in another, or loads the page again there. What was
    /// typed on it goes with it, so the user is asked first, as they are when its tab closes. Returns whether it hung.
    func leaveHanging(for url: URL?, fromOrigin: Bool = false) -> Bool {
        guard asked.hangs, let pid = webProcess else { return false }
        Task {
            // The windows that a page opens share its process.
            let others = home?.live.values.filter { $0 !== self && $0.webProcess == pid } ?? []
            for page in [self] + others where !agentAnswers && !page.holds.typed.isEmpty {
                guard await page.mayLeave() else { return showPage() }
            }
            guard asked.hangs, webProcess == pid else {   // it answered meanwhile
                guard let url else { return reloadPage(fromOrigin: fromOrigin) }
                return asked.going = web.load(URLRequest(url: url))
            }
            // It didn't crash: this isn't one of those after which Kelp gives up.
            (asked.hangs, asked.next, asked.fromOrigin, asked.crashes) = (false, url, fromOrigin, [])
            kill(pid, SIGKILL)   // `webViewWebContentProcessDidTerminate` goes on
        }
        return true
    }

    /// Opens the page again after its process quit.
    func comeBack() {
        asked.quit = false
        let kept = reopening, next = asked.next, fromOrigin = asked.fromOrigin
        (reopening, asked.next, asked.fromOrigin) = (nil, nil, false)
        // As it was, a page that answers a form would send the form once more: a second order, a second payment.
        if let url = next ?? (holds.posted ? page.url : nil) {
            asked.going = web.load(URLRequest(url: url))
        } else if let kept {
            web.interactionState = kept
        } else {
            reloadPage(fromOrigin: fromOrigin)
            // WebKit loads a page whose process ended from its cache whatever it is asked. Asked once more, it has one.
            if fromOrigin { web.reloadFromOrigin() }
        }
    }

    /// Esc, when the page has no use for it.
    func stopsLoading() -> Bool {
        guard web.isLoading else { return false }
        web.stopLoading()
        return true
    }
}
