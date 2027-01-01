import AppKit
import Core
import CoreUsage
import DesignKit
import Foundation
import KelpKit

/// One chat of the overview's day, with what its row shows.
struct OverviewCard: Identifiable {
    var session: Session
    var project: String
    /// The chat's git folder (`AppModel.gitKey`, or its own worktree's `branchKey`).
    var folder: String
    var branch: String?
    var pr: GitHub.PullRequest?
    var turn: SessionTurn.Turn?
    /// The files of its last turn not committed yet.
    var uncommitted: Set<String>
    /// Whether its agent worked today.
    var worked: Bool
    var id: String { session.id }
    /// When it finished, or its status changed last.
    var since: Date { max(session.since, session.landed ?? .distantPast) }
    var added: Int { turn?.files.reduce(0) { $0 + $1.added } ?? 0 }
    var removed: Int { turn?.files.reduce(0) { $0 + $1.removed } ?? 0 }
}

/// What the Agents Overview reads: the chats of today, each one's stage and figures, and what the last days' work cost.
/// The live parts (statuses, git, pull requests) come from what the app already keeps; the history of statuses and
/// each chat's last turn are read while the tab is shown.
@MainActor @Observable
final class OverviewModel {
    let app: AppModel
    /// Status changes by session, since `since`.
    var history: [String: [SessionHistory.Change]] = [:]
    private(set) var since = Calendar.current.startOfDay(for: Date())
    /// Where "today" begins; midnight unless a picture of a made-up day sets it.
    var dayStart: Date?
    var today: Date { dayStart ?? Calendar.current.startOfDay(for: Date()) }

    var turns: [String: SessionTurn.Turn] = [:]
    private(set) var failed: String?
    /// What Kelp sees in the projects by itself, for the page's first time.
    var facts: [OverviewFact] = []
    /// What the last days' work cost (`UsageTasks`), nil until it is first read, and why the last read failed.
    var work: UsageTasks.Result?
    private(set) var workFailed: String?
    /// Each chat's status changes in those days, which say how long it was at work.
    var trails: [String: [SessionHistory.Change]] = [:]
    /// Each project's pull requests merged in those days, by project id, and when they were read.
    var merged: [String: [GitHub.PullRequest]] = [:]
    @ObservationIgnored private var mergedRead: [String: Date] = [:]
    @ObservationIgnored private var costsReading: Task<Void, Never>?
    @ObservationIgnored private var costsAsked = false
    @ObservationIgnored private var costsRead = Date.distantPast
    private var watchedPRs: Set<String> = []
    @ObservationIgnored private var watched: Set<String> = []

    init(app: AppModel) { self.app = app }

    /// The chats a day covers: one at work or asking now, or one whose status changed since `start`. Terminals, plain
    /// commands and the agents another agent started (their parent's card stands for them) are left out.
    func chats(since start: Date) -> [Session] {
        app.sessions.filter { session in
            session.isChat && session.isAgent && session.parent == nil && session.role != .overview
                && ([.working, .waiting, .error].contains(session.status)
                    || (session.since) >= start || session.landed ?? .distantPast >= start
                    || history[session.id]?.contains { $0.at >= start } == true)
        }
    }

    /// Today's chats, the longest in their status first.
    var cards: [OverviewCard] {
        chats(since: today).map(card).sorted { $0.session.since < $1.session.since }
    }

    /// The project a chat is in. The app lists no archived workspaces once it is started again, so a finished chat's is
    /// its task's.
    private func repoId(of s: Session) -> String? {
        if let place = app.worktree(s.worktreeId) { return place.repoId }
        guard s.landed != nil else { return nil }
        return app.trees.lazy.compactMap { tree in
            tree.tasks.first { $0.worktreeId == s.worktreeId }.map(tree.project)
        }.first
    }

    func card(_ s: Session) -> OverviewCard {
        let folder = s.branchFolder != nil ? s.branchKey : app.gitKey(s.worktreeId)
        let git = app.latest(GitEvent.self, folder), pr = app.latest(PREvent.self, folder)?.pr
        let turn = turns[s.id], dirty = Set((git?.changes ?? []).map(\.path))
        let files = turn?.files.map(\.path) ?? []
        let project = app.repo(repoId(of: s))?.name ?? String(localized: "Chats")
        return OverviewCard(
            session: s, project: project, folder: folder, branch: git?.branches?.current, pr: pr, turn: turn,
            uncommitted: Set(files).intersection(dirty),
            worked: history[s.id]?.contains { $0.status == .working } == true)
    }

    /// The project of a session.
    func project(of id: String) -> String? {
        guard let session = app.session(id), session.isChat, session.isAgent, session.role != .overview
        else { return nil }
        return app.repo(app.worktree(session.worktreeId)?.repoId)?.name ?? String(localized: "Chats")
    }

    /// Changes whenever a chat's status does, and only then: terminals and plain commands come and go without the
    /// page reading again.
    var stamp: String {
        app.sessions.filter { $0.isChat && $0.isAgent }.map { "\($0.id)\($0.status.rawValue)" }.joined()
    }

    /// Reads the history from `start` on, and each live chat's last turn. A read cancelled by the next one changes
    /// nothing: the next one brings what it would have.
    func load(since start: Date) async {
        begin(since: start)
        do {
            let entries = try await app.get(SessionHistory(since: start))
            history = Dictionary(entries.map { ($0.session, $0.changes) }, uniquingKeysWith: { a, _ in a })
            failed = nil
        } catch is CancellationError {
            return
        } catch {
            failed = error.localizedDescription
        }
        await loadTurns()
    }

    /// Starts a read from `start`. Another day (past midnight) is read anew: until it is in, the last
    /// day's history isn't shown under its labels.
    func begin(since start: Date) {
        guard start != since else { return }
        since = start
        history = [:]
    }

    /// Reads the last turn of each chat that has run today (only a running session keeps one).
    func loadTurns() async {
        var read: [String: SessionTurn.Turn] = [:]
        for session in chats(since: today) where session.status != .exited {
            if let info = await app.quiet(SessionTurn(id: session.id)), let turn = info?.turn {
                read[session.id] = turn
            }
        }
        guard !Task.isCancelled else { return }   // its calls were cut short, so `read` lacks turns that are there
        turns = read
    }

    /// Watches what the rows show while the tab is up: each chat's folder, its git and its pull request. It follows the
    /// chats as they come and go.
    func follow(_ cards: [OverviewCard]) {
        let now = Set(cards.flatMap { ["git|\($0.folder)", "pr|\($0.folder)"] })
        for key in now.subtracting(watched) { toggle(key, on: true) }
        for key in watched.subtracting(now) { toggle(key, on: false) }
        watched = now
    }

    func stop() {
        follow([])
        followPRs([])
    }

    private func toggle(_ key: String, on: Bool) {
        let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2, let topic = WatchTopic(rawValue: parts[0]) else { return }
        if on { app.watch(topic, parts[1]) } else { app.unwatch(topic, parts[1], forgetting: false) }
    }

    // MARK: What the work cost

    /// The last 7 days as the daemon writes them ("yyyy-MM-dd"), oldest first.
    static func week(_ now: Date = Date()) -> [String] {
        (0..<7).reversed().compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: now) }.map(day)
    }
    static func day(_ date: Date) -> String {
        Date.ISO8601FormatStyle(timeZone: .current).year().month().day().format(date)
    }

    /// What the costs were made from. Their rows are drawn again only with new costs, and nothing tells them that a day
    /// is over, that a plan's reading got old or that the text is larger now: the minute and the font do.
    private struct Sources: Equatable {
        var work: UsageTasks.Result, known: OverviewCosts.Known, minute: Int, font: NSFont
    }
    @ObservationIgnored private var made: (from: Sources, costs: OverviewCosts)?

    /// The last days' work with its cost, as the chats, pull requests and plans are now; nil until it is read. The page
    /// has its `cards` already. It asks at every step of a chat, up to 20 times a second, and gets the same costs until
    /// something they are made from changes. All of that is read each time, because the page doesn't hear of what it
    /// didn't read.
    func costs(with cards: [OverviewCard], now: Date = Date()) -> OverviewCosts? {
        guard let work else { return nil }
        let sources = Sources(
            work: work, known: known(of: work, cards), minute: Int(now.timeIntervalSinceReferenceDate / 60),
            font: .ui(TextSize.body))
        if made?.from != sources { made = (sources, OverviewCosts(work, days: Self.week(now), known: sources.known)) }
        return made?.costs
    }

    /// What the app knows of `work` now, with what lies uncommitted in the chats of `cards`.
    private func known(of work: UsageTasks.Result, _ cards: [OverviewCard]) -> OverviewCosts.Known {
        var known = OverviewCosts.Known(merged: merged, plans: plans, trails: trails)
        for repo in Set(work.parts.compactMap(\.repo)) {
            known.open[repo] = app.latest(PRsEvent.self, repo)?.prs
            known.projects[repo] = app.repo(repo)?.name
        }
        for agent in Set(work.parts.map(\.agent)) { known.agents[agent] = app.catalog.name(agent) }
        for id in Set(work.parts.compactMap(\.session)) {
            known.chats[id] = app.session(id).map { .init(title: $0.displayTitle, status: $0.shownStatus) }
        }
        for card in cards where !card.uncommitted.isEmpty { known.chats[card.id]?.uncommitted = true }
        return known
    }

    /// The agents' plans, by the week limit each one reads.
    /// Limit: a plan counted only by the month or by 5 hours has no share for a task, because what the agents' logs
    /// say of the last days doesn't cover the one and is more than the other.
    private var plans: [String: OverviewPlan] {
        Dictionary(
            UsageView.rows(app).compactMap { row in
                guard let line = UsageReportView.week(row), let reset = line.resetAt, let window = line.window
                else { return nil }
                return (row.id, OverviewPlan(used: line.used, since: Self.day(reset.addingTimeInterval(-window))))
            }, uniquingKeysWith: { a, _ in a })
    }

    /// Reads the costs again, unless they were read in the last `gap` seconds. A read under way is not cut short, as
    /// the first one takes a while: another follows it.
    func readCosts(after gap: TimeInterval = 0) {
        guard Date().timeIntervalSince(costsRead) >= gap else { return }
        costsAsked = true
        guard costsReading == nil else { return }
        costsReading = Task {
            while costsAsked {
                costsAsked = false
                await loadCosts()
                costsRead = Date()
            }
            costsReading = nil
        }
    }

    /// The projects' open pull requests. One that is gone was merged or closed, so the merged ones are read again.
    var openPRs: [String: [Int]] {
        watchedPRs.reduce(into: [:]) { $0[$1] = app.latest(PRsEvent.self, $1)?.prs?.map(\.number) }
    }
    /// The projects a pull request is gone from. One not read yet says nothing.
    static func closed(from old: [String: [Int]], to now: [String: [Int]]) -> [String] {
        old.filter { repo, prs in now[repo].map { !Set(prs).isSubset(of: $0) } ?? false }.keys.sorted()
    }
    func openPRsChanged(from old: [String: [Int]]) {
        let left = Self.closed(from: old, to: openPRs)
        guard !left.isEmpty else { return }
        for repo in left { mergedRead[repo] = nil }
        readCosts()
    }

    /// Reads what the work cost and how long it took, then each project's merged pull requests.
    func loadCosts() async {
        do {
            work = try await app.get(UsageTasks())
            workFailed = nil
        } catch is CancellationError {
            return
        } catch {
            workFailed = error.localizedDescription
        }
        let since = Calendar.current.startOfDay(for: Date()).addingTimeInterval(-7 * 86400)
        if let entries = await app.quiet(SessionHistory(since: since)) {
            trails = Dictionary(entries.map { ($0.session, $0.changes) }, uniquingKeysWith: { a, _ in a })
        }
        let repos = Set((work?.parts ?? []).filter { $0.branch != nil }.compactMap(\.repo))
        followPRs(repos)
        for repo in repos.sorted() where Date().timeIntervalSince(mergedRead[repo] ?? .distantPast) > 240 {
            // A project with no GitHub has none; its work is done once it is committed.
            guard let prs = await app.quiet(GitHubPRs(repoId: repo, mergedSince: since)) else { continue }
            merged[repo] = prs
            mergedRead[repo] = Date()
        }
    }

    private func followPRs(_ repos: Set<String>) {
        for repo in repos.subtracting(watchedPRs) { app.watch(.prs, repo) }
        for repo in watchedPRs.subtracting(repos) { app.unwatch(.prs, repo, forgetting: false) }
        watchedPRs = repos
    }
}
