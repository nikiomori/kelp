import Core
import DesignKit
import KelpKit
import WebKit
import os

// What a page says, for a message to an agent that names it.
extension BrowserPlace {
    /// Those that are loaded, the one used last first. None of a private space, nor of one that is locked.
    var named: [(title: String, address: String)] {
        var known: Set<String> = []
        return openPages.filter { live[$0.id] != nil && $0.address.hasPrefix("http") }
            .sorted { lastUse($0.id) > lastUse($1.id) }
            .map { ($0.called, BrowserTab.shared(URL(string: $0.address))) }
            .filter { !$0.1.isEmpty && known.insert($0.1).inserted }
    }

    func preview(_ url: URL, size: NSSize, ground: NSColor) -> NSView { PagePreview(url, size: size, ground: ground) }

    func read(_ address: String) async -> PageText? {
        let open = openPages.first { BrowserTab.shared(URL(string: $0.address)) == address.withoutWords }
        if let open, let tab = live[open.id] {
            let text = await tab.said().text
            guard text.contains(where: { !$0.isWhitespace }) else { return nil }
            return .init(
                title: open.called, note: "The text of \(address), as I have it open.\n\(BrowserTab.sitesWords)",
                text: text)
        }
        guard let url = URL(string: address), let said = await PageVisit().read(url) else { return nil }
        return .init(
            title: said.title,
            note: "The text of \(address), as a visitor sees it who is signed in nowhere.\n\(BrowserTab.sitesWords)",
            text: said.text)
    }
}

/// Reads a page that isn't open, shown nowhere: as a visitor who is signed in nowhere and leaves nothing behind.
@MainActor
final class PageVisit: NSObject, WKNavigationDelegate {
    private let web: WKWebView
    private var arrival: CheckedContinuation<Bool, Never>?

    /// Such a visitor's browser.
    static func setup() -> WKWebViewConfiguration {
        let setup = WKWebViewConfiguration.pooled()
        setup.websiteDataStore = .nonPersistent()
        setup.applicationNameForUserAgent = BrowserTab.safariName
        setup.mediaTypesRequiringUserActionForPlayback = .all
        return setup
    }

    override init() {
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 800), configuration: Self.setup())
        super.init()
        web.navigationDelegate = self
    }

    /// nil for a page that isn't there, has no words, or asks to sign in.
    func read(_ url: URL) async -> (title: String, text: String)? {
        guard ["http", "https"].contains(url.scheme?.lowercased()) else { return nil }
        let came = await withCheckedContinuation { arrival in
            self.arrival = arrival
            web.load(URLRequest(url: url, timeoutInterval: 15))
        }
        guard came else { return nil }
        do {
            let said = try await web.callAsyncJavaScript(Self.script, contentWorld: .defaultClient) as? [String] ?? []
            guard said.count == 2, said[1].contains(where: { !$0.isWhitespace }) else { return nil }
            return (said[0], said[1])
        } catch {
            Logger.kelp("browser").debug("a page wasn't read for a chat: \(error)")
            return nil
        }
    }

    private func arrived(_ came: Bool) {
        arrival?.resume(returning: came)
        arrival = nil
    }
    func webView(_: WKWebView, didCommit _: WKNavigation!) { arrived(true) }
    func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError _: Error) { arrived(false) }
    func webViewWebContentProcessDidTerminate(_: WKWebView) { arrived(false) }
    func webView(_: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard response.isForMainFrame else { return .allow }
        let status = (response.response as? HTTPURLResponse)?.statusCode ?? 200
        return status < 400 && response.canShowMIMEType ? .allow : .cancel
    }

    /// Many pages write themselves once they are loaded: it is read when nothing was added for a moment.
    private static let script = """
        await new Promise(done => {
          const end = setTimeout(done, 12000);
          let quiet;
          const again = () => { clearTimeout(quiet); quiet = setTimeout(() => { clearTimeout(end); done() }, 700) };
          const start = () => {
            new MutationObserver(again).observe(document, { childList: true, subtree: true, characterData: true });
            again();
          };
          document.readyState === 'complete' ? start() : addEventListener('load', start);
        });
        const asked = [...document.querySelectorAll('input[type=password]')].some(e => e.checkVisibility());
        return asked ? ['', ''] : [document.title, document.body ? document.body.innerText : ''];
        """
}
