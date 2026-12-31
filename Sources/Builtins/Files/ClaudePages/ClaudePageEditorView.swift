import AppKit
import Core
import KelpKit
import WebKit

/// One view of a page in the page editor: its web view, whose bar is dressed as Kelp's (`ClaudePageScript`).
@MainActor
final class ClaudePageEditorView: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    /// What the page says: Kelp's script runs in its bar, a frame of it has loaded, the bar and the page are in place,
    /// or one of Kelp's buttons in the bar was pressed.
    enum Said: String, CaseIterable { case here, frame, ready, chat, more, newer, send }
    private static let world = WKContentWorld.world(name: "kelp")
    private static let quiet = Duration.milliseconds(300)

    let id: String, web: WKWebView
    private let height: CGFloat, heard: (Said) -> Void
    private var shown = ""
    /// Waits for the frames that load after the page is up (a canvas's boards, white until then), before it is shown.
    private var settling: Task<Void, any Error>?
    private var isUp = false, waits = 0
    /// Opens a link of the page's outside Kelp.
    var openLink: @MainActor (URL) -> Void = PreviewLinks.openOutside

    init(_ page: PageEditorOpen.Result, height: CGFloat, heard: @escaping (Said) -> Void) {
        id = page.view
        self.height = height
        self.heard = heard
        let setup = WKWebViewConfiguration.pooled()
        setup.websiteDataStore = .nonPersistent()   // what the user's browser tabs keep isn't the page's to see
        setup.userContentController.addUserScript(
            WKUserScript(
                source: ClaudePageScript.source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Self.world))
        setup.userContentController.addUserScript(
            WKUserScript(
                source: ClaudePageScript.frames, injectionTime: .atDocumentStart, forMainFrameOnly: false,
                in: Self.world))
        web = WKWebView(frame: .zero, configuration: setup)
        super.init()
        setup.userContentController.add(WeakHandler(self), contentWorld: Self.world, name: ClaudePageScript.handler)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.underPageBackgroundColor = .clear
        if let address = URL(string: page.address) { web.load(URLRequest(url: address)) }
    }

    func close(_ app: AppModel) {
        web.removeFromSuperview()
        web.stopLoading()
        settling?.cancel()
        let id = id
        app.notify { PageEditorClose(view: id) }
    }

    func show(_ facts: ClaudePageFacts, icon: NSImage?, in view: NSView) {
        let script = ClaudePageScript.show(facts, icon: icon, in: view, height: height)
        guard script != shown else { return }
        shown = script
        run()
    }
    private func run() { web.evaluateJavaScript(shown, in: nil, in: Self.world) }

    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let said = (message.body as? String).flatMap(Said.init) else { return }
        switch said {
        case .here: run()   // the web view says the page has loaded before the script is in it
        case .ready:
            isUp = true
            settle()
        case .frame:
            waits += 1
            if isUp, settling != nil, waits < 40 { settle() }   // a page that goes on loading is shown all the same
        case .chat, .more, .newer, .send: heard(said)
        }
    }

    /// Tells that the page can be shown once no frame of it has loaded for a moment.
    private func settle() {
        settling?.cancel()
        settling = Task { [weak self] in
            try await Task.sleep(for: Self.quiet)
            guard let self else { return }
            settling = nil
            heard(.ready)
        }
    }

    /// The view stays on its page. A link in the page opens as one in any page Kelp shows does, once the user clicks
    /// it: the page's own code runs here, and opens nothing by itself.
    func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, action.targetFrame?.isMainFrame != false else { return .allow }
        if let here = web.url ?? action.request.url, url.host == here.host, url.port == here.port { return .allow }
        if action.isUsers { openLink(url) }
        return .cancel
    }
    func webView(
        _: WKWebView, createWebViewWith _: WKWebViewConfiguration, for action: WKNavigationAction,
        windowFeatures _: WKWindowFeatures
    ) -> WKWebView? {
        if let url = action.request.url, action.isUsers { openLink(url) }
        return nil
    }
}

/// The open claude.ai pages, which hear of the editor's download together and each of its own comments.
@MainActor
final class ClaudePageTabs {
    private var tabs: [ObjectIdentifier: ClaudePageTab] = [:]

    static func of(_ app: AppModel) -> ClaudePageTabs { app.part { ClaudePageTabs() } }

    func add(_ tab: ClaudePageTab) { tabs[ObjectIdentifier(tab)] = tab }
    func remove(_ tab: ClaudePageTab) { tabs[ObjectIdentifier(tab)] = nil }

    /// Takes what kelpd says of the editor. False for any other event.
    func took(_ event: any RPCEvent) -> Bool {
        switch event {
        case let now as PageEditorProgress: all(.coming(done: now.done, total: now.total))
        case let now as PageEditorEvent: hear(now)
        default: return false
        }
        return true
    }
    func arrived() { all(.here) }
    func failed(_ why: String) { all(.failed(why)) }
    /// Takes the editor off this Mac. The open pages go back to being read, and offer it again.
    func removeEditor(_ app: AppModel) async {
        tabs.values.forEach { $0.leaveEditor() }
        _ = await app.call(PageEditorRemove())
        for tab in tabs.values { await tab.look() }
    }
    private func all(_ now: ClaudePageFacts.Editor) { tabs.values.forEach { $0.hear(now) } }

    /// One tab takes what happened on a page: a page open twice would send its comment twice.
    private func hear(_ event: PageEditorEvent) {
        let shown = tabs.values.filter { $0.folder == event.folder }
        if event.kind == .comment { shown.first?.hear(event) } else { shown.forEach { $0.hear(event) } }
    }
}
