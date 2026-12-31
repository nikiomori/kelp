import AppKit
import Core
import DesignKit
import KelpKit
import Markdown
import WebKit
import WorkbenchKit

/// "pr:<project>/<n>", "issue:<project>/<n>": a pull request or an issue in a tab of its own, with the room its
/// description and conversation need. Its bar holds the one thing to do next, and the rest goes under ⋯.
@MainActor @Observable
final class ForgeItemTab: KelpKit.TabContent {   // not SwiftUI's
    enum Kind: String { case pr, issue }

    @ObservationIgnored let uri: String
    @ObservationIgnored let view: NSView
    private(set) var title: String
    @ObservationIgnored let kind: Kind
    @ObservationIgnored let repoId: String
    @ObservationIgnored let number: Int
    @ObservationIgnored let app: AppModel
    @ObservationIgnored private let web = WKWebView(frame: .zero, configuration: .pooled())
    @ObservationIgnored private let links: PreviewLinks
    @ObservationIgnored private let barSlot = NSView()
    @ObservationIgnored private let empty = EmptyStateView()
    @ObservationIgnored private let loading = LoadingView()
    @ObservationIgnored private lazy var failureBar = FailureBar { [weak self] in self?.reload() }
    @ObservationIgnored var prView: GitHub.PRView?
    @ObservationIgnored var issueView: GitHub.IssueView?
    @ObservationIgnored var viewer: String?

    var icon: NSImage? { .symbol(kind == .pr ? "arrow.triangle.pull" : "smallcircle.filled.circle") }

    static func uri(_ kind: Kind, repoId: String, number: Int) -> String {
        kind == .pr ? TabURI.pullRequest(repo: repoId, number: number) : "issue:\(repoId)/\(number)"
    }
    static func parse(_ uri: String) -> (kind: Kind, repoId: String, number: Int)? {
        guard let colon = uri.firstIndex(of: ":"), let kind = Kind(rawValue: String(uri[..<colon])) else { return nil }
        let rest = uri[uri.index(after: colon)...]
        guard let slash = rest.lastIndex(of: "/"), let number = Int(rest[rest.index(after: slash)...]) else {
            return nil
        }
        return (kind, String(rest[..<slash]), number)
    }
    /// The title, "#49", until the item is read.
    static func title(_ uri: String) -> String { parse(uri).map { "#\($0.number)" } ?? uri }

    init?(uri: String, app: AppModel) {
        guard let (kind, repoId, number) = Self.parse(uri) else { return nil }
        self.uri = uri
        self.kind = kind
        self.repoId = repoId
        self.number = number
        self.app = app
        title = Self.title(uri)
        links = PreviewLinks(app: app)
        web.navigationDelegate = links
        web.setValue(false, forKey: "drawsBackground")
        let top = NSView()
        view = stacked(top, web)
        top.pin(failureBar.under(barSlot))   // once self is whole, because the bar's Try Again reads it
        empty.place(in: view, under: barSlot)
        loading.place(in: view, under: barSlot)
        NewItems.of(app).opened(number, in: .init(repo: repoId, kind: kind))
        reload()
        if kind == .pr { followChats() }
    }

    func focus() { view.window?.makeFirstResponder(web) }

    /// Reads the item again: on opening, after an action, and from ⋯.
    func reload() {
        // An item not shown yet is read from its forge, which takes more than a moment: its wait shows at once. Read
        // again over its page, it says nothing for the first second.
        let wait = String(localized: "Reading #\(String(number))…")
        var slow: Task<Void, Never>?
        if prView == nil, issueView == nil {
            loading.show(wait)
        } else {
            slow = whileSlow { [weak self] in self?.loading.show(wait) }
        }
        Task { [weak self] in
            guard let self else { return }
            viewer = await Viewer.get(app)
            switch kind {
            case .pr:
                let read = await app.tryCall(GitHubPRView(repoId: repoId, pr: number))
                slow?.cancel()
                await loading.settled()
                guard let view = read.value else { return failed(read.error) }
                prView = view
                title = "#\(number) \(view.pr.title)"
                let maker = PRMaker.html(view.pr.agent, app)
                show(ForgePage.pr(view, checks: nil, block: PRWork.mergeBlock(view.pr), maker: maker))
                // When the checks can't be read, the page says none were read.
                let checks = await app.quiet(GitHubChecks(repoId: repoId, pr: number))
                show(ForgePage.pr(view, checks: checks ?? [], block: PRWork.mergeBlock(view.pr), maker: maker))
            case .issue:
                let read = await app.tryCall(GitHubIssueView(repoId: repoId, issue: number))
                slow?.cancel()
                await loading.settled()
                guard let view = read.value else { return failed(read.error) }
                issueView = view
                title = "#\(number) \(view.issue.title)"
                show(ForgePage.issue(view, working: issueFolder?.branch))
            }
        }
    }

    private func show(_ body: String) {
        loading.show(nil)
        empty.show(nil)
        failureBar.show(nil)
        web.isHidden = false
        // Not pinned dark: the page follows `prefers-color-scheme`, which WebKit takes from the view, so it turns with
        // the Mac's light and dark.
        links.load(
            MarkdownHTML.page(body: body, baseURL: nil, dark: false), baseURL: nil, scripts: [MarkdownHTML.cleanCopy],
            in: web)
        showBar()
    }

    /// A failed read again keeps the page on screen, and says so over it; with no page yet, the error takes its place.
    private func failed(_ error: String?) {
        loading.show(nil)
        if prView != nil || issueView != nil { return failureBar.show(error ?? "") }
        web.isHidden = true
        let open = ClosureButton(title: String(localized: "Open in Browser")) { [weak self] in self?.openInBrowser() }
        let again = ClosureButton(title: String(localized: "Try Again")) { [weak self] in self?.reload() }
        empty.showError(
            String(localized: "Couldn’t Read #\(String(number))"), text: error ?? "", buttons: [again, open])
        showBar()
    }

    /// The agents on the PR: the bar's first button follows what they do, as their rows in the sidebar do.
    private func followChats() {
        track(owner: self, now: false) { [weak self] () -> [String] in
            guard let self else { return [] }
            _ = app.sessions   // followed before the PR is read too
            guard let pr = prView?.pr else { return [] }
            return PRChats.look(PRChats.on(PRWork(app: app, repoId: repoId, pr: pr).worktree, app), app)
        } changed: { [weak self] _ in
            self?.showBar()
        }
    }

    private func showBar() {
        barSlot.subviews.forEach { $0.removeFromSuperview() }
        barSlot.pin(kind == .pr ? prBar() : issueBar())
    }

    /// Opens the forge's page of the item in the default browser.
    func openInBrowser() {
        if let url = prView?.pr.url ?? issueView?.issue.url { Forge.open(url) }
    }
    var webURL: String? { prView?.pr.url ?? issueView?.issue.url }

    /// The group already working on this issue (started from it, on its own branch).
    var issueFolder: Worktree? {
        app.worktrees.first { $0.repoId == repoId && $0.issue == "#\(number)" && !$0.archived }
    }
}
