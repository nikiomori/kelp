import AppKit
import Core
import DesignKit
import KelpKit
import WebKit
import WorkbenchKit

/// Handles what the page's loads tell the tab, and the address bar's completion of what's typed. A commit or a finish
/// shows the page, a failure shows why in the page's place, and an agent driving the page hears its address and status.
extension BrowserTab {
    /// Shows a local page and loads it again when a file beside it, or in a folder under it, changes. Git's own files
    /// don't count (a fetch, the index), and a tab off screen loads once when it shows, not on every change.
    func loadPreview(_ file: String) {
        let fileURL = URL(fileURLWithPath: file), dir = fileURL.deletingLastPathComponent()
        web.loadFileURL(fileURL, allowingReadAccessTo: dir)
        address.stringValue = fileURL.absoluteString
        watchPreview(file)
    }

    func watchPreview(_ file: String) {
        let dir = URL(fileURLWithPath: file).deletingLastPathComponent()
        watcher = FileWatcher(root: dir.path) { [weak self] paths in
            MainActor.assumeIsolated { self?.previewChanged(paths) }   // FileWatcher delivers on the main thread
        }
    }

    func previewChanged(_ paths: [String]) {
        guard paths.contains(where: { !Self.inGit($0) }) else { return }
        whenShown.run { [weak self] in _ = self?.web.reload() }
    }

    nonisolated static func inGit(_ path: String) -> Bool { path.hasSuffix("/.git") || path.contains("/.git/") }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        logins.closeList()
        drive?.nameDocument += 1
        drive?.names.removeAll()
        if strayed != nil { giving.strays += 1 }
        if webView.url?.absoluteString != "about:blank" {   // the error page (about:blank) keeps the failure
            loadError = nil
            failed = nil
            serving.key = nil
            readNext()
            holds = PageHolds(posted: sendsForm)
        }
        ports.isHidden = true
        slowDown()   // another site's document comes in a process of its own
        showPage()
        if drive != nil, let pageURL = webView.url?.absoluteString, pageURL != "about:blank" {
            noteLog("[page] \(pageURL)")
        }
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async
        -> WKNavigationResponsePolicy
    {
        if drive != nil, navigationResponse.isForMainFrame,
            let httpResponse = navigationResponse.response as? HTTPURLResponse, let url = httpResponse.url
        {
            noteRequest("\(httpResponse.statusCode) \(url.absoluteString) (page)")
        }
        return Self.downloads(navigationResponse) ? .download : .allow
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        showPage()
        logins.arrived()
        key.read()
        if !agent, let url = webView.url { BrowserHistory.visited(url) }
        if designOn { webView.evaluateJavaScript(Self.designJS(accent: .themeAccent)) }
        if drive != nil { webView.evaluateJavaScript(Self.watchJS) }   // a load begun before watch(): watch it from now
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { showError(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        showError(error)
    }
    /// Reloads the page when WebKit's page process quits (a crash, memory pressure), because the pane stays white until
    /// something loads again.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard signInCover == nil else { return }   // Kelp ended it
        if drive != nil { noteLog("[page] the page’s process ended; loaded again") }
        if let reopening {
            web.interactionState = reopening
            self.reopening = nil
        } else {
            reloadPage()
        }
    }
    func showError(_ error: Error) {
        let ns = error as NSError
        // A navigation cancelled by the next one (a click or Back while loading) and a download handed off aren't
        // failures. Showing the error page for them cancelled the navigation the user had just started.
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled
            || ns.domain == "WebKitErrorDomain" && ns.code == 102
        {
            return
        }
        failed = ns.userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? failed
        if let failed, Self.isLocal(failed) { serving.key = app.workbench.workspaceId }
        loadError =
            ns.localizedDescription
            + ((ns.userInfo[NSURLErrorFailingURLStringErrorKey] as? String).map { " (\($0))" } ?? "")
        let said = ns.localizedDescription, stop = said.hasSuffix(".") ? " " : ". "
        let local = failed.map(Self.isLocal) == true
        let text =
            conditions.offline
            ? String(localized: "This tab is set to Offline.")
            : said + stop
                + (local
                    ? String(localized: "Is the dev server running? The page opens once it starts here; ⌘R tries now.")
                    : String(localized: "Reload (⌘R) tries again."))
        web.loadHTMLString(EmptyStateView.html(String(localized: "Can’t Open This Page"), text: text), baseURL: nil)
    }

    /// Completes the address as it's typed from the pages visited (`BrowserHistory`), with the completed part selected,
    /// as Safari does.
    func controlTextDidChange(_ notification: Notification) {
        guard let editor = address.currentEditor() as? NSTextView, !deleting else { return }
        let typed = address.stringValue, end = (typed as NSString).length
        guard editor.selectedRange == NSRange(location: end, length: 0), let rest = BrowserHistory.completion(typed)
        else { return }
        address.stringValue = typed + rest
        editor.selectedRange = NSRange(location: end, length: (rest as NSString).length)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        deleting = [
            #selector(NSText.delete(_:)), #selector(NSTextView.deleteBackward(_:)),
            #selector(NSTextView.deleteForward(_:)), #selector(NSTextView.deleteWordBackward(_:))
        ].contains(selector)
        return false
    }
}

extension BrowserTab {
    /// Loads an address as typed: a URL, a host, a local server, or words to search for.
    func load(_ raw: String) {
        guard !awaitsHostNetwork, signInCover == nil else { return }
        if let previewFile, raw == start { return loadPreview(previewFile) }
        let typed = raw.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty, typed != "https:", !typed.hasPrefix("about:blank") else {
            ports.isHidden = false
            return
        }
        let text =
            typed.contains("://")
            ? typed
            : (typed.hasPrefix("localhost") || typed.first?.isNumber == true
                ? "http://" + typed
                : typed.contains(".") && !typed.contains(" ")
                    ? "https://" + typed
                    : "https://duckduckgo.com/?q="
                        + (typed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? typed))
        guard let url = URL(string: text) else {
            NSSound.beep()
            return
        }
        web.load(URLRequest(url: url))
        address.stringValue = url.absoluteString
    }

    /// What Safari adds to WebKit's user agent. Without it sites take the page for an unknown browser and serve it
    /// their fallback layout (old Google, "browser not supported").
    static let safariName: String = {
        let safari = Bundle(path: "/Applications/Safari.app")?.infoDictionary?["CFBundleShortVersionString"] as? String
        return "Version/\(safari ?? "26.0") Safari/605.1.15"
    }()

    /// Where the user's pages in `profile`'s projects keep their logins and cookies: its own store while its switch
    /// is on, else the one every profile shares.
    static func store(_ profile: Profile) -> WKWebsiteDataStore {
        profile.ownBrowser ? WKWebsiteDataStore(forIdentifier: profile.browserStore) : .default()
    }
}
