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
        if loadsAgain() { return }
        logins.closeList()
        if home != nil {
            linkLine.show("")
            translation.left()
            reader.left()
            words.left()
            pageWatch.left()
            errors.left()
            wearLook()
        }
        drive?.nameDocument += 1
        drive?.names.removeAll()
        finding.left()
        if strayed != nil { giving.strays += 1 }
        asked.unsaid = nil
        if navigation == nil || navigation !== asked.errorPage {   // Kelp's own page about a failure keeps it
            loadError = nil
            failed = nil
            show(nil)
            asked.typed = nil
            takeBackNews()
            asked.window = nil
            placeBar.blocked.isHidden = true
            serving.key = nil
            readNext()
            holds = PageHolds(posted: sendsForm)
            if sendsForm { asked.sentForm = true }
            noteSoon()
        }
        if navigation === asked.going { asked.going = nil }
        if !ports.isHidden || !meter.cover.plate.isHidden { hideUndrawn(answered: true) }
        slowDown()   // another site's document comes in a process of its own
        showPage()
        if drive != nil, let pageURL = webView.url?.absoluteString, pageURL != "about:blank",
            pageURL != Self.errorAddress
        {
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
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finished() }
    func finished() {
        showDrawn()
        showPage()
        logins.arrived()
        pageWatch.loaded()
        awake = nil   // it was the last document's
        stayAwake()
        key.read()
        remember()
        if home != nil {
            Task { await translation.arrived() }
            Task { await reader.arrived() }
        }
        if designOn { web.evaluateJavaScript(Self.designJS(accent: .themeAccent)) }
        if drive != nil { web.evaluateJavaScript(Self.watchJS) }   // a load begun before watch(): watch it from now
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if navigation === asked.going { asked.going = nil }
        cameInPart(error as NSError)
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if navigation === asked.going { asked.going = nil }
        showError(error)
    }
    /// Reloads the page when WebKit's page process quits (a crash, memory pressure), because the pane stays white until
    /// something loads again. Not before WebKit is done here: it also says so in the middle of a load whose process
    /// macOS wouldn't start, and a load begun there failed inside the one before, and so on, until the app went down.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        asked.leaving.answer(true)
        asked.hangs = false
        guard signInCover == nil else { return }   // Kelp ended it
        if asked.saysError {   // not even Kelp's own page gets a process: Reload tries again
            asked.saysError = false
            return
        }
        // WebKit also ends the page out of sight longest once 400 are open: opened again now, it would end the next.
        guard onScreen || awaited else { return asked.quit = true }
        let now = Date()
        asked.crashes = asked.crashes.filter { now.timeIntervalSince($0) < 60 } + [now]
        guard asked.crashes.count < 3 else { return stopCrashing() }
        if drive != nil { noteLog("[page] the page’s process ended; loaded again") }
        hideUndrawn()
        Task { [weak self] in
            if self?.asked.crashes.last == now { self?.comeBack() }   // or else it quit again meanwhile
        }
    }
    /// Loading it once more would go on so for as long as the tab is open, at the Mac's cost.
    private func stopCrashing() {
        failed = web.url ?? URL(string: uri)
        loadError = PageTrouble.crashes.title
        show(.crashes)
        asked.unsaid = Self.page(about: .crashes)
        sayAgain()
    }
    func showError(_ error: Error) {
        let ns = error as NSError
        // A navigation cancelled by the next one (a click or Back while loading) and a download handed off aren't
        // failures. Showing the error page for them cancelled the navigation the user had just started.
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled
            || ns.domain == "WebKitErrorDomain" && ns.code == 102
        {
            uncoverIfNothingCame()
            return
        }
        failed = ns.userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? failed
        if let next = meant(ns) { return load(next, byItself: true) }
        if let failed, Self.isLocal(failed) { serving.key = app.workbench.workspaceId }
        loadError =
            ns.localizedDescription
            + ((ns.userInfo[NSURLErrorFailingURLStringErrorKey] as? String).map { " (\($0))" } ?? "")
        let trouble = PageTrouble.of(ns, at: failed, isCut: conditions.offline)
        show(trouble)
        say(Self.page(about: trouble))
        if trouble.kind == .site, !conditions.offline, drive == nil { openOnceOnline() }
    }
    /// Where what was typed leads once the address Kelp made of it failed: to the same site without https, which it may
    /// not have, or to a search for a name that is no site's. Never past a certificate that can't be checked.
    func meant(_ error: NSError) -> String? {
        guard let typed = asked.typed, error.domain == NSURLErrorDomain else { return nil }
        asked.typed = nil
        let made = BrowserWords.address(typed)
        // Another host's failure is of the one it was sent on to.
        guard made.hasPrefix("https://"), failed?.host?.lowercased() == URL(string: made)?.host?.lowercased() else {
            return nil
        }
        switch error.code {
        case NSURLErrorSecureConnectionFailed, NSURLErrorCannotConnectToHost: return "http://" + typed
        case NSURLErrorCannotFindHost where BrowserHistory.mayBeWords(typed):
            return Self.search(typed, with: app.settings[SettingKeys.search])
        default: return nil
        }
    }

    /// The words under what stands over the page, for who reads its document.
    private static func page(about trouble: PageTrouble) -> String {
        EmptyStateView.html(trouble.title, text: trouble.text)
    }
    /// Kelp's own page in place of one that failed. It has an address no site shares: a page at about:blank belongs to
    /// the one that opened its window, which could write in it and press what it offers.
    static let errorAddress = "kelp-error:page"
    /// The document's address, for what an agent hears: Kelp's own page is no site.
    var documentURL: URL? { web.url?.absoluteString == Self.errorAddress ? URL(string: "about:blank") : web.url }
    /// A load that was refused also ends the one under way: another site's click into this window would leave it empty.
    func sayAgain() {
        guard let html = asked.unsaid else { return }
        Task { [weak self] in self?.say(html) }   // after WebKit is done with what brought it here
    }
    private func say(_ html: String) {
        asked.saysError = true
        asked.unsaid = html
        asked.errorPage = web.loadHTMLString(html, baseURL: URL(string: Self.errorAddress))
    }

    /// Completes the address as it's typed from the pages visited (`BrowserHistory`), with the completed part selected,
    /// as Safari does. Only one more letter is typing: an address that was pasted is whole, and what a deletion took
    /// away doesn't come back. A word that an input method still composes would be lost.
    func controlTextDidChange(_ notification: Notification) {
        home?.suggest(under: self)
        guard let editor = address.currentEditor() as? NSTextView, !editor.hasMarkedText() else { return }
        let typed = address.stringValue, end = (typed as NSString).length
        let isTyped = typedLast.contains(String(typed.dropLast()))
        typedLast = [typed]
        guard isTyped, editor.selectedRange == NSRange(location: end, length: 0),
            let rest = BrowserHistory.completion(typed)
        else { return }
        address.stringValue = typed + rest
        editor.selectedRange = NSRange(location: end, length: (rest as NSString).length)
        typedLast = [typed, typed + rest]
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if let home, selector == #selector(NSResponder.cancelOperation(_:)) {   // as it was, and back to the page
            home.closeSuggestions()
            address.abortEditing()
            showPage()
            if !words.takeKeys() { view.window?.makeFirstResponder(web) }
            return true
        }
        return home?.suggestions?.take(selector) == true
    }
}

extension BrowserTab {
    /// Loads an address as typed: a URL, a host, a local server, or words to search for. One that Kelp tries by itself
    /// leaves the bar to the user who types in it.
    func load(_ raw: String, byItself: Bool = false) {
        guard !awaitsHostNetwork, signInCover == nil else { return }
        if let previewFile, raw == start { return loadPreview(previewFile) }
        let typed = BrowserHistory.oneLine(raw)
        guard !typed.isEmpty, typed != "https:", !typed.hasPrefix("about:blank") else {
            guard home != nil, web.url != nil else { return showStart(true) }
            address.abortEditing()   // no address: the page stays, and so does its own
            return showPage()
        }
        guard
            let url = URL(
                string: BrowserHistory.isAddress(typed)
                    ? BrowserWords.address(typed) : Self.search(typed, with: app.settings[SettingKeys.search]))
        else {
            NSSound.beep()
            return
        }
        if needsNewPage(for: url) { return home?.renew(self, at: url.absoluteString) ?? () }
        asked.typed = agent || agentAnswers || typed.contains("://") ? nil : typed
        if raw == start, web.url == nil { hideUndrawn() }   // opened by a link: the start page never was there
        asked.link = url
        if !leaveHanging(for: url) { asked.going = web.load(URLRequest(url: url)) }
        showPage()
        if !byItself || address.currentEditor() == nil { address.stringValue = url.absoluteString }
    }

    nonisolated static func search(_ words: String, with engine: SearchEngine = .duckduckgo) -> String {
        query(words, at: engine.address)
    }
    nonisolated static func query(_ words: String, at address: String) -> String {
        let allowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=#/?"))
        return address + (words.addingPercentEncoding(withAllowedCharacters: allowed) ?? words)
    }

    /// Shows the page's address and title in the bar and the tab. The bar keeps what the user is typing in it.
    func showPage() {
        let at = whereItIs, blank = ["about:blank", Self.errorAddress].contains(at?.absoluteString)
        guard let whole = blank ? failed ?? at : at else { return }
        let url = whole.withoutWords
        page = (url, blank ? nil : web.title)
        reader.moved()
        zoomAsKept()
        if address.currentEditor() == nil, previewFile == nil { showAddress(url) }
        showIcon()
        showDriven()
    }

    /// In the browser it is the site and the page's name until it is clicked. Beside an agent it is the whole address.
    func showAddress(_ url: URL) {
        if !address.isPlain {
            address.stringValue = url.absoluteString
        } else {
            address.attributedStringValue = PlaceBar.words(
                url.absoluteString, title: plate?.hold == nil ? page.title : nil)
            address.whole = { [weak self] in
                self?.page.url.map { $0.absoluteString.hasPrefix(PlaceTabs.blank) ? "" : $0.absoluteString }
            }
            plate?.fit()
        }
    }

    /// The icon of its site, on the plate of the browser's own bar and on a chat's, which lends it (`PlaceBar.fill`).
    func followIcon() {
        if home != nil { plate = placeBar.plate }
        track(owner: self) { [weak self, app] in
            let address = self?.page.url?.absoluteString
            return Values(address, address.flatMap { SiteIcons.of(app).icon($0) })
        } changed: { [weak self] _ in
            self?.showIcon()
        }
    }
    /// A page without encryption shows an open lock in its place. A click opens the site's card.
    func showIcon() {
        let icon = way == .open ? .symbol("lock.open") : SiteIcons.of(app).shown(page.url?.absoluteString ?? "")
        plate?.show(icon: icon, warns: way == .open, opens: way == nil ? nil : { [weak self] in self?.showSiteCard() })
    }

    /// Left without Return, the field shows the page's address again. Return's own action comes after this call.
    func controlTextDidEndEditing(_ notification: Notification) {
        typedLast = []
        guard address.isPlain else { return }
        Task { [weak self] in self?.showPage() }
    }

    @objc func go() {
        if giving.grant != nil { userTakes() }   // they go somewhere themselves, as with a click in the page
        asked.refused = []
        let to = BrowserHistory.address(for: BrowserHistory.oneLine(address.stringValue))
        if let home { return home.go(to, in: self) }
        load(to)
        view.window?.makeFirstResponder(web)
    }

    func copyAddress() {
        guard let url = page.url, !url.absoluteString.hasPrefix(PlaceTabs.blank) else { return NSSound.beep() }
        Self.copy(url.absoluteString)
        Banner.show(String(localized: "Address copied"))
    }

    /// Reloads the page, or on the error page tries the failed address again (a dev server may have started since). A
    /// link that was stopped before anything came of it is gone to again.
    func reloadPage(fromOrigin: Bool = false) {
        guard signInCover == nil else { return }
        asked.refused = []
        if leaveHanging(for: nil, fromOrigin: fromOrigin) { return }
        if let failed {
            web.load(URLRequest(url: failed))
        } else if web.url == nil, web.backForwardList.currentItem == nil,   // a page that quit has no address either
            let link = asked.link ?? URL(string: start), link.host != nil
        {
            hideUndrawn()
            asked.going = web.load(URLRequest(url: link))
        } else if fromOrigin {
            web.reloadFromOrigin()
        } else {
            web.reload()
        }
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

extension BrowserTab {
    /// Whether the local address that failed is served now, because its dev server started in this screen.
    var failedServed: Bool {
        guard let failed, let port = failed.port, Self.isLocal(failed), let wid = serving.key else { return false }
        // A remote project's port is served here once forwarded (`here`).
        return app.latest(PortsEvent.self, wid)?.ports.contains { ($0.host == nil ? $0.port : $0.here) == port } == true
    }

    nonisolated static func isLocal(_ url: URL) -> Bool { BrowserWords.isLoopback(host: url.host) }

    var ownTitle: String {
        previewFile.map { ($0 as NSString).lastPathComponent } ?? page.title.flatMap { $0.isEmpty ? nil : $0 } ?? page
            .url?.host
            ?? String(localized: "New Page")
    }
    var icon: NSImage? { .symbol(previewFile == nil ? "safari" : "eye") }
    var toolTip: String? {
        page.url.map {
            agent
                ? String(localized: "\($0.absoluteString)\nAn agent’s page: cookies and storage of its own")
                : $0.absoluteString
        }
    }

    /// An empty page waits for its address.
    func focus() {
        if words.takeKeys() { return }
        if emptyLine != nil {
            ports.focusLine()
        } else if web.url == nil {
            view.window?.makeFirstResponder(address)
        } else {
            view.window?.makeFirstResponder(web)
        }
    }
}
