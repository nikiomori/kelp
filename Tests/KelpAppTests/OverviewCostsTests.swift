import Core
import DesignKit
import Foundation
import Observation
import Testing

@testable import BuiltinAgents
@testable import KelpKit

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

private func pull(
    _ number: Int, _ branch: String, state: String = "OPEN", merged: String? = nil, merge: String = "CLEAN"
)
    -> GitHub.PullRequest
{
    var pr = GitHub.PullRequest(
        number: number, title: "PR \(number)", url: "", author: "ada", headRefName: branch, isDraft: false,
        state: state,
        checks: .init(passed: 6))
    pr.mergedAt = merged
    pr.mergeState = merge
    return pr
}

private func costs(
    _ parts: [UsageTasks.Part], committed: [String: Date] = [:], _ known: OverviewCosts.Known = .init()
) -> OverviewCosts {
    OverviewCosts(.init(parts: parts, committed: committed), days: week, known: known)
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
    #expect(emails.title == "PR 128" && emails.state == .ready && emails.chats.map(\.id) == ["a", "b"])
    #expect(emails.spent(\.all).dollars == 10 && emails.spent(\.week).dollars == 9)
    #expect(emails.spent(\.today).dollars == 7)
    #expect(made.tasks.first { $0.pr == nil }?.spent(\.all).dollars == 0.5)
    #expect(made.days.map(\.cost) == [0, 0, 0, 0, 2, 0, 7.5] && made.spentToday == 7.5)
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
    known.merged["shop"] = merged.map { pull($0, "x", state: "MERGED", merged: $1) }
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
    #expect(made.groups.map(\.pay) == [.api, .plan("codex"), .unknown("kimi")])
    #expect(made.groups[0].total == 5 && abs(made.groups[1].total - 0.3) < 1e-9)
    #expect(made.groups[1].rows.map { OverviewSpent.percent($0.amount.share) } == ["10 %", "20 %"])
    #expect(made.groups[1].rows.map { made.groups[1].pay.words($0.amount.price) } == ["≈ $102.00", "≈ $4.00"])
    let shared = try #require(made.tasks.first { $0.chats.count == 2 })
    #expect(shared.spent(\.all).words == "$5.00 · ≈ $102.00" && shared.spent(\.today).words == "$5.00 · ≈ $1.00")
    #expect(shared.spent(\.today).ofWeeks { $0 } == "5.00 % of your codex week")
    let kimi = try #require(made.tasks.first { $0.chats[0].agent == "kimi" }).spent(\.all)
    #expect(kimi.words == "≈ $9.00" && kimi.ofWeeks { $0 } == nil)
    #expect(made.spentToday == 5)
}

/// A piece of work is done once it is merged, or committed with nothing left over and no pull request.
@MainActor @Test func workIsDoneOnceMergedOrCommitted() {
    let at = midnight.addingTimeInterval(3600)
    func state(
        pr: GitHub.PullRequest? = nil, status: AgentStatus = .idle, committed: Bool = false, left: Bool = false
    ) -> OverviewTask.State? {
        var known = OverviewCosts.Known()
        if let pr {
            known.open["shop"] = pr.mergedAt == nil ? [pr] : []
            known.merged["shop"] = [pr]
        }
        known.chats["a"] = .init(title: "t", status: status, uncommitted: left ? .init(added: 3, removed: 1) : nil)
        return costs(
            [part("a", branch: pr?.headRefName, on: ["2026-12-22": 1])], committed: committed ? ["a": at] : [:], known
        ).tasks.first?.state
    }
    let merged = pull(1, "x", state: "MERGED", merged: at.formatted(.iso8601))
    #expect(state(pr: merged) == .done(at) && state(pr: merged, status: .working) == .done(at))
    #expect(state(pr: pull(1, "x")) == .ready)
    #expect(state(pr: pull(1, "x", merge: "BLOCKED")) == .open)
    #expect(state(status: .waiting) == .asks && state(status: .working, committed: true) == .working)
    #expect(state(committed: true) == .done(at) && state(committed: true, left: true) == .open)
    #expect(state() == .open)
}

/// Today shows a project for what got done, for what waits there, or for what it spent, the busiest first; what was
/// done before today isn't today's.
@MainActor @Test func todayIsByProject() {
    var known = OverviewCosts.Known()
    let at = midnight.addingTimeInterval(3600)
    known.merged["shop"] = [
        pull(1, "a", state: "MERGED", merged: at.formatted(.iso8601)),
        pull(2, "b", state: "MERGED", merged: midnight.addingTimeInterval(-3600).formatted(.iso8601))
    ]
    known.open["docs"] = [pull(3, "c")]
    let made = costs(
        [
            part("a", branch: "a", on: ["2026-12-22": 1]), part("b", branch: "b", on: ["2026-12-21": 1]),
            part("c", branch: "c", project: "docs", on: ["2026-12-20": 1]),
            part("d", project: "site", on: ["2026-12-22": 2]),
            part("e", project: "quiet", on: ["2026-12-20": 1])
        ], known)
    let projects = made.projects(since: midnight)
    #expect(projects.map(\.id) == ["shop", "site", "docs"])
    #expect(
        projects.map { "\($0.done.count) \($0.open.count) \($0.spent.words ?? "-")" } == [
            "1 0 $1.00", "0 0 $2.00", "0 1 -"
        ])
    // Asked for another day, the page isn't given this one's.
    #expect(made.projects(since: midnight.addingTimeInterval(-86400)).first?.done.count == 2)
    #expect(made.projects(since: midnight).first?.done.count == 1)
    #expect(OverviewToday.facts(made, since: midnight) == "1 done · 1 ready to merge")
    #expect(OverviewWeek.facts(made) == "2 done · $6.00 this week")
}

/// Two small tasks don't read the same in their tooltips.
@Test(arguments: [(0.00004, "<0.01 %"), (0.0012, "0.12 %"), (0.034, "3.40 %"), (0.23, "23 %")])
func aSmallShareKeepsItsDigits(share: Double, says: String) { #expect(OverviewSpent.exactly(share) == says) }

/// The day's work in no pull request is told apart, unless the lists have it: committed, or lying uncommitted.
@MainActor @Test func workInNoPullRequestIsItsOwnSum() throws {
    var known = OverviewCosts.Known()
    known.open["shop"] = [pull(3, "c")]
    known.chats["left"] = .init(title: "t", status: .idle, uncommitted: .init(added: 3, removed: 1))
    let made = costs(
        [
            part("pr", branch: "c", on: ["2026-12-22": 1]), part("left", on: ["2026-12-22": 2]),
            part("committed", on: ["2026-12-22": 4]), part("review", on: ["2026-12-22": 8]),
            part("question", on: ["2026-12-22": 16]), part("yesterday", on: ["2026-12-21": 32])
        ], committed: ["committed": midnight.addingTimeInterval(3600)], known)
    let shop = try #require(made.projects(since: midnight).first)
    #expect(Set(shop.other.flatMap(\.chats).map(\.id)) == ["review", "question"])
    #expect(shop.spent.dollars == 31)
}

/// What got done last is first, so the few that stay unfolded are the latest.
@MainActor @Test func theLatestDoneTaskIsFirst() {
    var known = OverviewCosts.Known()
    known.merged["shop"] = [9, 15, 11].map {
        pull($0, "b\($0)", state: "MERGED", merged: midnight.addingTimeInterval(Double($0) * 3600).formatted(.iso8601))
    }
    let made = costs([9, 15, 11].map { part("c\($0)", branch: "b\($0)", on: ["2026-12-22": 1]) }, known)
    #expect(made.projects(since: midnight).first?.done.map(\.pr?.number) == [15, 11, 9])
}

/// A list folds only when that hides more than the line it folds behind.
@Test(arguments: [(0, 0), (5, 5), (6, 6), (7, 5), (40, 5)])
@MainActor func aFoldedListShowsItsFirstRows(count: Int, shown: Int) {
    #expect(FoldLine.shown(count, most: 5) == shown)
}

/// A plan that won't last says so in orange, with how long before its reset.
@MainActor
@Test(arguments: [
    (PlanOutlook.atReset(80), "lasts until its reset on Fri"),
    (
        .fullBefore(day("2026-12-23").addingTimeInterval(43200)),
        "runs out on Wed, 2 days before its reset"
    ),
    (
        .fullBefore(day("2026-12-24").addingTimeInterval(43200)),
        "runs out on Thu, a day before its reset"
    ),
    (
        .fullBefore(day("2026-12-25").addingTimeInterval(3600)),
        "runs out on Fri, just before its reset"
    ),
    (.usedUp(back: nil), "used up until Fri"), (.unknown, "resets on Fri")
])
func aPlansWeekInWords(outlook: PlanOutlook, says: String) {
    let reset = day("2026-12-25").addingTimeInterval(64800)
    #expect(PlanWeek(outlook, reset: reset)?.text == says)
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

/// What the rows say of the work: "Emails · Shop · working · +3 −1 · ≈ $4.00".
private func says(_ costs: OverviewCosts) -> String {
    costs.tasks.map { task in
        let left = task.uncommitted.map { "+\($0.added) −\($0.removed)" }, spent = task.spent(\.all)
        return [task.title, task.project, task.waits ?? "done", left, spent.words, spent.ofWeeks { $0 }]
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
        let rows: [(name: String, says: String?, change: (OverviewModel) -> Void)] = [
            ("a step", nil, { $0.app.sessions[0].summary = "Editing a.swift" }),
            ("a terminal at work", nil, { ($0.app.sessions[1].title, $0.app.sessions[1].status) = ("make", .working) }),
            ("a file its turn didn't touch", nil, { $0.app.land(changed("a.swift", "b.swift")) }),
            ("a commit", "Emails · Shop · working · ≈ $4.00", { $0.app.land(changed()) }),
            ("more lines", "Emails · Shop · working · +9 −1 · ≈ $4.00", { $0.turns["a"] = turn(added: 9) }),
            ("a question", "Emails · Shop · asks you · +3 −1 · ≈ $4.00", { $0.app.sessions[0].status = .waiting }),
            ("a chat's name", "Mails · Shop · working · +3 −1 · ≈ $4.00", { $0.app.sessions[0].title = "Mails" }),
            ("a project's name", "Emails · Store · working · +3 −1 · ≈ $4.00", { $0.app.repos[0].name = "Store" }),
            ("more used", "Emails · Shop · working · +3 −1 · ≈ $6.00", { $0.work = used(6) }),
            (
                "a pull request", "PR 5 · Shop · ready to merge · +3 −1 · ≈ $4.00",
                { $0.app.land(PRsEvent(repo: "shop", prs: [pull(5, "emails")])) }
            ),
            (
                "its merge", "PR 5 · Shop · done · +3 −1 · ≈ $4.00",
                { $0.merged["shop"] = [pull(5, "emails", state: "MERGED", merged: "2026-12-22T09:00:00Z")] }
            ),
            (
                "a plan's week", "Emails · Shop · working · +3 −1 · ≈ $4.00 · 40 % of your claude week",
                { $0.app.land(plan) }
            )
        ]
        let now = Date()
        for row in rows {
            let model = chatAtWork(), first = try #require(model.costs(with: model.cards, now: now))
            #expect(says(first) == "Emails · Shop · working · +3 −1 · ≈ $4.00")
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
            #expect(says(next) == row.says ?? says(first), "\(row.name)")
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
        #expect(next.days.map(\.day) == OverviewModel.week(tomorrow))
        defer { TextSize.apply(nil) }
        TextSize.apply("larger")
        let larger = try #require(costs(tomorrow))
        #expect(larger !== next)
        model.app.agents.removeAll { $0.id == "claude" }   // its file is gone, and with it the name in it
        #expect(costs(tomorrow) !== larger)
    }
}
