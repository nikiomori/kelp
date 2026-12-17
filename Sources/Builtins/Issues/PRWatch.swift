import Core
import DesignKit
import Foundation
import KelpKit
import WorkbenchKit

/// What the pull requests and issues ask of you while you're elsewhere. It watches the open ones of the project on
/// screen (the daemon reads them every two minutes), counts the new ones (`NewItems`) and those that wait for your
/// review (the number on the panel's icon), and tracks which PRs changed since you last opened them.
@MainActor @Observable
final class PRWatch {
    private let app: AppModel
    @ObservationIgnored private let watched: [Watched]
    /// Who gh is signed in as, which says whose review is asked for.
    private(set) var viewer: String?

    init(app: AppModel) {
        self.app = app
        watched = [Watched(.prs, in: app), Watched(.issues, in: app)]
        track(owner: self) { [app] in
            app.worktree(app.workbench.workspaceId)?.repoId
        } changed: { [weak self] in
            for watch in self?.watched ?? [] { watch.key = $0 }
        }
        follow(.pr) { app.latest(PRsEvent.self, $0)?.prs?.map(\.number) }
        follow(.issue) { app.latest(IssuesEvent.self, $0)?.issues?.map(\.number) }
        Task { [weak self] in
            guard let self else { return }
            viewer = await Viewer.get(app)
        }
    }

    /// Tells `NewItems` the numbers of the project's open items each time they're read.
    private func follow(_ kind: ForgeItemTab.Kind, _ open: @escaping @MainActor (String) -> [Int]?) {
        track(owner: self) { [app] () -> Reading? in
            guard let repo = app.worktree(app.workbench.workspaceId)?.repoId, let numbers = open(repo) else {
                return nil
            }
            return Reading(repo: repo, numbers: numbers)
        } changed: { [app] read in
            if let read { NewItems.of(app).read(read.numbers, of: .init(repo: read.repo, kind: kind)) }
        }
    }
    private struct Reading: Equatable { let repo: String, numbers: [Int] }

    /// The project's open PRs as last read; nil until then, or when they couldn't be read.
    func prs(_ repo: String?) -> [GitHub.PullRequest]? { app.latest(PRsEvent.self, repo ?? "")?.prs }

    /// The rows for ⌘P's "#123" or "#login": the open PRs of the project on screen, as watched (no gh runs for a
    /// keystroke). Each opens in its own tab, as the panel opens it. When the PRs couldn't be read, the rows say why.
    func quickRows(_ term: String) -> [QuickItem] {
        guard let repo = app.worktree(app.workbench.workspaceId)?.repoId, let read = app.latest(PRsEvent.self, repo)
        else { return [] }
        if let error = read.error {
            return [QuickItem(error, detail: "", icon: "exclamationmark.triangle", open: {})]
        }
        let app = app, term = term.lowercased()
        return (read.prs ?? []).filter { pr in
            term.isEmpty || "\(pr.number)".hasPrefix(term) || pr.title.lowercased().contains(term)
        }.map { pr in
            QuickItem(
                "#\(pr.number) \(pr.title)", detail: "\(pr.author) · \(pr.headRefName)", icon: "arrow.triangle.pull",
                open: { app.workbench.open(TabURI.pullRequest(repo: repo, number: pr.number)) })
        }
    }

    var badge: PanelBadge? {
        guard let repo = app.worktree(app.workbench.workspaceId)?.repoId else { return nil }
        let waiting = viewer.map { me in (prs(repo) ?? []).filter { $0.reviewRequests?.contains(me) == true } } ?? []
        let new = NewItems.of(app)
        return Self.badge(
            prs: new.unseen(.init(repo: repo, kind: .pr)), issues: new.unseen(.init(repo: repo, kind: .issue)),
            waiting: Set(waiting.map(\.number)))
    }

    /// One number for what is new and what waits for your review; a new PR that waits for you counts once, as waiting.
    static func badge(prs: Set<Int>, issues: Set<Int>, waiting: Set<Int>) -> PanelBadge? {
        let new = prs.subtracting(waiting).count
        var words: [String] = []
        if new > 0 { words.append(String(localized: "\(new) new pull requests")) }
        if !issues.isEmpty { words.append(String(localized: "\(issues.count) new issues")) }
        if !waiting.isEmpty { words.append(String(localized: "\(waiting.count) waiting for your review")) }
        guard !words.isEmpty else { return nil }
        return PanelBadge(count: new + issues.count + waiting.count, words: words.joined(separator: ", "))
    }

    // MARK: changed since you looked

    private static let key = "issues.seenPRs"
    /// Each PR's page, with when it last changed as you saw it. The first time the list shows a PR counts as a look, so
    /// only what changes after that is news.
    private static var seen: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue.count > 500 ? [:] : newValue, forKey: key) }
    }

    /// Takes note of the PRs not seen before, and returns the numbers of those that changed since they were last
    /// opened.
    static func unseen(_ prs: [GitHub.PullRequest]) -> Set<Int> {
        var known = seen, news: Set<Int> = []
        for pr in prs {
            guard let updated = pr.updatedAt else { continue }
            if let last = known[pr.url] {
                if updated > last { news.insert(pr.number) }
            } else {
                known[pr.url] = updated
            }
        }
        if known.count != seen.count { seen = known }
        return news
    }

    /// Called when a PR is opened, so what it says now counts as seen.
    static func saw(_ pr: GitHub.PullRequest) {
        guard let updated = pr.updatedAt else { return }
        seen[pr.url] = updated
    }
}
