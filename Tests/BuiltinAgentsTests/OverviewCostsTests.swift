import Core
import CoreUsage
import DesignKit
import Foundation
import Observation
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

private let week = (16...22).map { "2026-12-\($0)" }
private func day(_ name: String) -> Date {
    (try? Date.ISO8601FormatStyle(timeZone: .current).year().month().day().parse(name)) ?? .distantPast
}
private let midnight = day("2026-12-22")

private func part(
    _ chat: String, _ agent: String = "claude", branch: String? = nil, project: String = "shop", api: Bool? = true,
    on days: [String: Double]
) -> UsageTasks.Part {
    UsageTasks.Part(
        chat: chat, agent: agent, session: chat, title: "Title of \(chat)", project: project, repo: project,
        branch: branch, model: "claude-opus-5-6", turns: 3, api: api,
        days: days.sorted { $0.key < $1.key }.map { .init(day: $0.key, cost: $0.value) })
}

private func pull(_ number: Int, _ branch: String, merged: String? = nil) -> GitHub.PullRequest {
    var pr = GitHub.PullRequest(
        number: number, title: "PR \(number)", url: "", author: "ada", headRefName: branch, isDraft: false,
        state: merged == nil ? "OPEN" : "MERGED", checks: .init(passed: 6))
    pr.mergedAt = merged
    return pr
}

private func costs(
    _ parts: [UsageTasks.Part], committed: [String: Date] = [:], _ known: OverviewCosts.Known = .init()
) -> OverviewCosts {
    var known = known
    for repo in parts.compactMap(\.repo) where known.projects[repo] == nil { known.projects[repo] = repo }
    return OverviewCosts(.init(parts: parts, committed: committed), days: week, known: known)
}

/// Everything done on a branch is one piece of work, whichever chat and agent did it, and it costs all that. A chat on
/// two branches costs each its own part, and its work on the main branch is its own.
@MainActor @Test func aPullRequestCostsAllTheWorkOnItsBranch() throws {
    var known = OverviewCosts.Known()
    known.open["shop"] = [pull(128, "emails")]
    let made = costs(
        [
            part("a", branch: "emails", on: ["2026-12-01": 1, "2026-12-20": 2, "2026-12-22": 3]),
            part("b", "opencode", branch: "emails", on: ["2026-12-22": 4]),
            part("a", on: ["2026-12-22": 0.5])
        ], known)
    let emails = try #require(made.tasks.first { $0.pr?.number == 128 })
    #expect(emails.title == "PR 128" && emails.isOpen && emails.chats.map(\.id) == ["a", "b"])
    #expect(emails.spent(\.all).dollars == 10 && emails.spent(\.week).dollars == 9)
    #expect(emails.spent(\.today).dollars == 7)
    #expect(made.tasks.first { $0.pr == nil }?.spent(\.all).dollars == 0.5)
    #expect(made.dollars(of: "a") == 6.5)
}

/// The same branch in two projects is two pieces of work.
@MainActor @Test func aBranchIsItsProjectsOwn() {
    let made = costs([
        part("a", branch: "fix", on: ["2026-12-22": 1]),
        part("b", branch: "fix", project: "docs", on: ["2026-12-22": 1])
    ])
    #expect(made.tasks.count == 2)
}

/// A branch's work shows its open pull request, the first of two, or else the one of it merged last, wherever that one
/// is listed; a pull request on another project's branch of the same name isn't it.
@MainActor
@Test(
    arguments: [
        ([5, 6], [(9, "2026-12-22T09:00:00Z")], 5),
        ([], [(7, "2026-12-20T09:00:00Z"), (9, "2026-12-22T09:00:00Z"), (8, "2026-12-21T09:00:00Z")], 9),
        ([], [(7, nil), (8, "2026-12-21T09:00:00Z")], 8), ([], [], nil)
    ] as [([Int], [(Int, String?)], Int?)])
func aBranchShowsItsOpenPullRequestOrTheLastMerged(open: [Int], merged: [(Int, String?)], shown: Int?) {
    var known = OverviewCosts.Known()
    known.open = ["shop": [pull(1, "y")] + open.map { pull($0, "x") }, "docs": [pull(2, "x")]]
    known.merged["shop"] = merged.map { pull($0, "x", merged: $1) }
    #expect(costs([part("a", branch: "x", on: ["2026-12-22": 1])], known).tasks.map(\.pr?.number) == [shown])
}

/// Work goes by its chat's name in Kelp, else by the title its agent keeps, else by the agent's name. Its project goes
/// by its name in Kelp; a chat in none of Kelp's projects is one of the Chats, and work done outside Kelp goes by its
/// folder.
@MainActor @Test func workGoesByTheNamesKelpHas() {
    var known = OverviewCosts.Known()
    known.chats["chat"] = .init(title: "Emails", status: .idle)
    known.projects["shop"] = "The Shop"
    known.agents["claude"] = "Claude Code"
    func names(session: String?, title: String? = nil, repo: String? = nil) -> String? {
        var work = part("a", project: "folder", on: ["2026-12-22": 1])
        (work.session, work.title, work.repo) = (session, title, repo)
        return costs([work], known).tasks.first.map { "\($0.title), \($0.project)" }
    }
    #expect(names(session: "chat", title: "mail", repo: "shop") == "Emails, The Shop")
    #expect(names(session: "gone", title: "mail") == "mail, Chats")
    #expect(names(session: nil) == "Claude Code, folder")
}

/// Dollars paid and a plan's work never add up: that says what the API would have asked, after a "≈". The percent used
/// is shared out by the same prices since the week began, and an agent whose plan can't be read has no share.
@MainActor @Test func aPlansWorkIsAShareOfItsWeek() throws {
    var known = OverviewCosts.Known()
    known.plans["codex"] = OverviewPlan(used: 0.3, since: "2026-12-18")
    let made = costs(
        [
            part("a", branch: "x", on: ["2026-12-22": 5]),
            part("b", "codex", branch: "x", api: false, on: ["2026-12-17": 100, "2026-12-19": 1, "2026-12-22": 1]),
            part("c", "codex", api: false, on: ["2026-12-20": 4]), part("d", "kimi", api: nil, on: ["2026-12-22": 9]),
            part("e", "kimi", api: false, on: ["2026-12-22": 9])
        ], known)
    let codex = try #require(made.tasks.first { $0.id == "c" }).spent(\.week)
    #expect(codex.words == "≈ $4.00" && codex.ofWeeks { $0 } == "20 % of your codex week")
    let shared = try #require(made.tasks.first { $0.chats.count == 2 })
    #expect(shared.spent(\.all).words == "$5.00 · ≈ $102.00" && shared.spent(\.today).words == "$5.00 · ≈ $1.00")
    #expect(shared.spent(\.today).ofWeeks { $0 } == "5.00 % of your codex week")
    let kimi = try #require(made.tasks.first { $0.id == "e" }).spent(\.all)
    #expect(kimi.words == "≈ $9.00" && kimi.ofWeeks { $0 } == nil)
    // What was paid and what wasn't stand side by side for the whole week too.
    #expect(made.facts(since: midnight, \.today, inProjects: true) == "Nothing merged yet, $5.00 · ≈ $19.00.")
}

/// A piece of work is done once it is merged, or committed with nothing left over, nobody at it and no pull request.
@MainActor @Test func workIsDoneOnceMergedOrCommitted() {
    let at = midnight.addingTimeInterval(3600)
    func task(
        pr: GitHub.PullRequest? = nil, status: AgentStatus = .idle, committed: Bool = false, left: Bool = false
    ) -> OverviewTask? {
        var known = OverviewCosts.Known()
        if let pr {
            known.open["shop"] = pr.mergedAt == nil ? [pr] : []
            known.merged["shop"] = [pr]
        }
        known.chats["a"] = .init(title: "t", status: status, uncommitted: left)
        return costs(
            [part("a", branch: pr?.headRefName, on: ["2026-12-22": 1])], committed: committed ? ["a": at] : [:], known
        ).tasks.first
    }
    let merged = task(pr: pull(1, "x", merged: at.formatted(.iso8601)), status: .working)
    #expect(merged?.mergedAt == at && merged?.isOpen == false && merged?.committedAt == nil)
    #expect(task(pr: pull(1, "x"))?.isOpen == true)
    #expect(task()?.isOpen == false && task()?.committedAt == nil)
    #expect(task(committed: true)?.committedAt == at)
    #expect(task(committed: true, left: true)?.committedAt == nil)
    #expect(task(status: .working, committed: true)?.committedAt == nil)
}

/// Today has a line for each project where something was merged or committed, or that took time or money, the dearest
/// first. What was done before today isn't today's, and a project nobody was at isn't there.
@MainActor @Test func todayIsByProject() {
    var known = OverviewCosts.Known()
    let at = midnight.addingTimeInterval(3600)
    known.merged["shop"] = [
        pull(1, "a", merged: at.formatted(.iso8601)),
        pull(2, "b", merged: midnight.addingTimeInterval(-3600).formatted(.iso8601))
    ]
    known.open = ["shop": [pull(4, "f")], "docs": [pull(3, "c")]]
    known.trails["g"] = [.init(at: at, status: .working), .init(at: at.addingTimeInterval(600), status: .done)]
    let made = costs(
        [
            part("a", branch: "a", on: ["2026-12-22": 1]), part("b", branch: "b", on: ["2026-12-21": 4]),
            part("f", branch: "f", on: ["2026-12-22": 0.5]),
            part("c", branch: "c", project: "docs", on: ["2026-12-20": 1]),
            part("d", project: "site", on: ["2026-12-22": 2]), part("e", project: "notes", on: ["2026-12-20": 8]),
            part("g", project: "wiki", on: ["2026-12-20": 1])
        ], committed: ["e": at], known)
    let lines = made.today(since: midnight, now: at)
    #expect(
        lines.map { "\($0.name): \($0.words), \($0.spent.words ?? "-")" } == [
            "site: Nothing merged yet, $2.00", "shop: 1 merged, 1 open, $1.50", "wiki: Nothing merged yet, -",
            "notes: 1 committed, -"
        ])
    #expect(lines.allSatisfy { $0.goal == nil && $0.task == nil })
}

/// The week has a line for each goal with all that was done for it, and one for every other piece of work, the dearest
/// first. A click shows the goal, or the piece itself. A test has no catalog, so it reads "1 chats" for "1 chat".
@MainActor @Test func theWeekIsByGoalAndPiece() {
    let start = midnight.addingTimeInterval(-6 * 86400)
    let made = costs([
        part("a", branch: "a", on: ["2026-12-15": 50, "2026-12-20": 1]), part("b", branch: "b", on: ["2026-12-21": 3]),
        part("b2", branch: "b", on: ["2026-12-21": 1]), part("c", branch: "c", on: ["2026-12-22": 2]),
        part("old", branch: "old", on: ["2026-12-15": 9])
    ])
    let goal = OverviewCosts.Goal(id: "goal", name: "Day and night", project: "shop", chats: ["a", "b"])
    let lines = made.week(since: start, goals: [goal], now: midnight)
    #expect(
        lines.map { "\($0.name): \($0.words), \($0.spent.words ?? "-")" } == [
            "Day and night: shop, 3 chats, $5.00", "Title of c: shop, 1 chats, $2.00"
        ])
    #expect(lines.map(\.goal) == ["goal", nil] && lines.map(\.task?.id) == [nil, "shop|c"])
}

/// The line under the title counts what was merged in the span, with the projects on the day's page only.
@MainActor
@Test(
    arguments: [
        ([Double](), true, "Nothing merged yet, $3.00."), ([1], true, "1 pull requests merged in 1 projects, $3.00."),
        ([1, 2, -30], true, "2 pull requests merged in 1 projects, $3.00."),
        ([1, 2, -30], false, "3 pull requests merged, $3.00."), ([1, -900], false, "1 pull requests merged, $3.00.")
    ] as [([Double], Bool, String)])
func theDayInOneLine(hours: [Double], inProjects: Bool, says: String) {
    var known = OverviewCosts.Known()
    known.merged["shop"] = hours.enumerated().map { at, hour in
        pull(at, "b\(at)", merged: midnight.addingTimeInterval(hour * 3600).formatted(.iso8601))
    }
    let branches = hours.indices.map { part("c\($0)", branch: "b\($0)", on: [:]) }
    let made = costs(branches + [part("d", on: ["2026-12-22": 3])], known)
    let start = inProjects ? midnight : midnight.addingTimeInterval(-6 * 86400)
    #expect(made.facts(since: start, inProjects ? \.today : \.week, inProjects: inProjects) == says)
}

/// The time at work is what lies between a turn's start and its end, in the span only. One still going lasts until
/// now, and waiting for an answer is no work.
@Test(
    arguments: [
        ([(AgentStatus, Double)](), 0.0), ([(.working, 10), (.done, 40)], 30),
        ([(.working, -60), (.done, 20)], 20), ([(.working, -60), (.done, -20)], 0),
        ([(.working, 10), (.waiting, 20), (.working, 50), (.done, 55)], 15), ([(.done, 5), (.working, 90)], 30)
    ] as [([(AgentStatus, Double)], Double)])
@MainActor func timeAtWork(changes: [(AgentStatus, Double)], minutes: Double) {
    let trail = changes.map { SessionHistory.Change(at: midnight.addingTimeInterval($1 * 60), status: $0) }
    let end = midnight.addingTimeInterval(120 * 60)
    #expect(OverviewCosts.worked(trail, since: midnight, until: end) == minutes * 60)
}

/// A chat's time counts once in a project, however many branches it was on, and one whose trail ends at work counts no
/// longer than that once nobody works there.
@MainActor @Test(arguments: [(AgentStatus.working, 60.0), (.paused, 0)])
func aChatsTimeCountsOnce(status: AgentStatus, minutes: Double) {
    var known = OverviewCosts.Known()
    known.trails["a"] = [.init(at: midnight, status: .working)]
    known.chats["a"] = .init(title: "t", status: status)
    let made = costs(
        [part("a", branch: "x", on: ["2026-12-22": 1]), part("a", branch: "y", on: ["2026-12-22": 1])], known)
    #expect(made.today(since: midnight, now: midnight.addingTimeInterval(3600)).map(\.worked) == [minutes * 60])
}

/// Two small tasks don't read the same in their tooltips.
@Test(arguments: [(0.00004, "<0.01 %"), (0.0012, "0.12 %"), (0.034, "3.40 %"), (0.23, "23 %")])
func aSmallShareKeepsItsDigits(share: Double, says: String) { #expect(OverviewSpent.exactly(share) == says) }

/// A list folds only when that hides more than the line it folds behind.
@Test(arguments: [(0, 0), (5, 5), (6, 6), (7, 5), (40, 5)])
@MainActor func aFoldedListShowsItsFirstRows(count: Int, shown: Int) {
    #expect(FoldLine.shown(count, most: 5) == shown)
}

/// The merged pull requests are read again once an open one is gone, not when one opens or a project isn't read yet.
@MainActor @Test func aClosedPullRequestIsNoticed() {
    func closed(_ old: [String: [Int]], _ now: [String: [Int]]) -> [String] {
        OverviewModel.closed(from: old, to: now)
    }
    #expect(closed(["a": [1, 2], "b": [3]], ["a": [2], "b": [3]]) == ["a"])
    #expect(closed(["a": [1]], ["a": []]) == ["a"])
    #expect(closed(["a": [1]], ["a": [1, 2]]) == [])
    #expect(closed(["a": [1]], [:]) == [])
    #expect(closed([:], ["a": [1]]) == [])
}

// MARK: Costs that are kept

/// A chat at work on the shop's branch "emails", with the one file of its last turn not committed, beside a terminal.
@MainActor private func chatAtWork() -> OverviewModel {
    let app = AppModel(builtins: []), folder = "/tmp/ov/shop-emails"
    app.repos = [Repo(id: "shop", name: "Shop", path: "/tmp/ov/shop")]
    app.worktrees = [Worktree(id: "w", repoId: "shop", branch: "emails", path: folder)]
    app.sessions = [
        Session(
            id: "a", worktreeId: "w", cwd: folder, command: "claude", agent: "claude", status: .working, title: "Emails"
        ),
        Session(id: "t", worktreeId: "w", cwd: folder, command: "zsh", agent: "shell", status: .idle, title: "zsh")
    ]
    app.land(changed("a.swift"))
    let model = OverviewModel(app: app)
    model.turns["a"] = turn(added: 3)
    model.work = used(4)
    return model
}
private func changed(_ files: String...) -> GitEvent {
    GitEvent(worktree: "w", changes: files.map { FileChange(path: $0, index: " ", worktree: "M") })
}
private func turn(added: Int) -> SessionTurn.Turn {
    .init(files: [.init(path: "a.swift", added: added, removed: 1)], seconds: 60)
}
@MainActor private func used(_ cost: Double) -> UsageTasks.Result {
    .init(parts: [part("a", branch: "emails", api: false, on: [OverviewModel.day(Date()): cost])], committed: [:])
}

/// What the rows say of the work: "Emails · Shop · ≈ $4.00 · 20 min".
private func says(_ costs: OverviewCosts, _ now: Date) -> String {
    let worked = costs.today(since: now.addingTimeInterval(-7200), now: now).reduce(0) { $0 + $1.worked }
    return costs.tasks.map { task in
        let state = task.mergedAt != nil ? "merged" : task.isOpen ? "open" : task.committedAt.map { _ in "committed" }
        let spent = task.spent(\.all)
        return [
            task.title, task.project, state, spent.words, spent.ofWeeks { $0 },
            worked > 0 ? "\(Int(worked / 60)) min" : nil
        ]
        .compactMap { $0 }.joined(separator: " · ")
    }
    .joined(separator: "\n")
}

extension OneAtATime {
    /// The page asks for the costs at every step of a chat. It gets the same ones until something they say changed, and
    /// it hears of that change though it was given the same ones the time before.
    @Test func theCostsAreMadeAgainOnlyForWhatTheySay() throws {
        let kept = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(kept, forName: UserDefaults.argumentDomain) }
        UserDefaults.standard.setVolatileDomain(   // a plan counts for an agent that is installed
            kept.merging(["agents.available": ["claude"]]) { $1 }, forName: UserDefaults.argumentDomain)
        let plan = LimitsEvent(
            usage: .init(claude: [], codex: [], plans: ["claude": [.init(kind: "week", percent: 40, resets: "in 3d")]]))
        let now = Date()
        let rows: [(name: String, says: String?, change: (OverviewModel) -> Void)] = [
            ("a step", nil, { $0.app.sessions[0].summary = "Editing a.swift" }),
            ("a terminal at work", nil, { ($0.app.sessions[1].title, $0.app.sessions[1].status) = ("make", .working) }),
            ("a file its turn didn't touch", nil, { $0.app.land(changed("a.swift", "b.swift")) }),
            ("more lines in it", nil, { $0.turns["a"] = turn(added: 9) }),
            // These two say the same until the work is in a commit.
            ("a commit", "Emails · Shop · ≈ $4.00", { $0.app.land(changed()) }),
            ("a question", "Emails · Shop · ≈ $4.00", { $0.app.sessions[0].status = .waiting }),
            ("a chat's name", "Mails · Shop · ≈ $4.00", { $0.app.sessions[0].title = "Mails" }),
            ("a project's name", "Emails · Store · ≈ $4.00", { $0.app.repos[0].name = "Store" }),
            ("more used", "Emails · Shop · ≈ $6.00", { $0.work = used(6) }),
            (
                "time at work", "Emails · Shop · ≈ $4.00 · 20 min",
                {
                    $0.trails["a"] = [
                        .init(at: now.addingTimeInterval(-1800), status: .working),
                        .init(at: now.addingTimeInterval(-600), status: .done)
                    ]
                }
            ),
            (
                "a pull request", "PR 5 · Shop · open · ≈ $4.00",
                { $0.app.land(PRsEvent(repo: "shop", prs: [pull(5, "emails")])) }
            ),
            (
                "its merge", "PR 5 · Shop · merged · ≈ $4.00",
                { $0.merged["shop"] = [pull(5, "emails", merged: "2026-12-22T09:00:00Z")] }
            ),
            ("a plan's week", "Emails · Shop · ≈ $4.00 · 40 % of your claude week", { $0.app.land(plan) })
        ]
        for row in rows {
            let model = chatAtWork(), first = try #require(model.costs(with: model.cards, now: now))
            #expect(says(first, now) == "Emails · Shop · ≈ $4.00")
            nonisolated(unsafe) var heard = false   // set on main, where the change is made
            withObservationTracking {
                #expect(model.costs(with: model.cards, now: now) === first, "\(row.name)")
            } onChange: {
                heard = true
            }
            row.change(model)
            let next = try #require(model.costs(with: model.cards, now: now))
            #expect(heard, "\(row.name)")
            #expect((next === first) == (row.says == nil), "\(row.name)")
            #expect(says(next, now) == row.says ?? says(first, now), "\(row.name)")
        }
    }

    /// Nobody tells the page that a day is over, that a plan's reading got old, that the text is larger now or that an
    /// agent has another name. Its rows are drawn again only with new costs, so all of these make them again.
    @Test func theCostsFollowTheClockAndTheTextSize() throws {
        let model = chatAtWork(), minute = Calendar.current.dateInterval(of: .minute, for: Date())
        let start = try #require(minute?.start)
        let tomorrow = try #require(Calendar.current.date(byAdding: .day, value: 1, to: start))
        func costs(_ now: Date) -> OverviewCosts? { model.costs(with: model.cards, now: now) }
        let first = try #require(costs(start))
        #expect(costs(start.addingTimeInterval(59)) === first)
        #expect(costs(start.addingTimeInterval(60)) !== first)
        let next = try #require(costs(tomorrow))
        #expect(first.tasks.first?.spent(\.today).worth == 4 && next.tasks.first?.spent(\.today).worth == 0)
        defer { TextSize.apply(nil) }
        TextSize.apply("larger")
        let larger = try #require(costs(tomorrow))
        #expect(larger !== next)
        model.app.agents.removeAll { $0.id == "claude" }   // its file is gone, and with it the name in it
        #expect(costs(tomorrow) !== larger)
    }
}
