import Core
import Foundation
import KelpKit

/// How work is paid for: by use at the API's price, or from an agent's plan. `unknown` is an agent whose plan Kelp
/// can't read, so what its work took isn't said.
enum OverviewPay: Hashable { case api, plan(String), unknown(String) }

/// What some work took: its price at the API's rates, and its share (0 to 1) of its plan's week, 0 without a plan.
struct OverviewAmount: Equatable { var price = 0.0, share = 0.0 }

/// A sum: dollars for what the API was paid; what the work on plans would have cost there, which nobody paid; and
/// that work's shares (0 to 1) of each plan's week, by agent. The three never add up.
struct OverviewSpent: Equatable {
    var dollars = 0.0, worth = 0.0, shares: [String: Double] = [:]
    static func + (a: OverviewSpent, b: OverviewSpent) -> OverviewSpent {
        var sum = OverviewSpent()
        (sum.dollars, sum.worth) = (a.dollars + b.dollars, a.worth + b.worth)
        sum.shares = a.shares.merging(b.shares, uniquingKeysWith: +)
        return sum
    }
    init() {}
    init(_ pay: OverviewPay, _ amount: OverviewAmount) {
        switch pay {
        case .api: dollars = amount.price
        case .plan(let agent): (worth, shares) = (amount.price, [agent: amount.share])
        case .unknown: worth = amount.price
        }
    }

    /// "$3.10", "≈ $5.32" for work a plan covered, or both; nil when it was nothing.
    var words: String? {
        let parts = (dollars > 0 ? [Self.money(dollars)] : []) + (worth > 0 ? [Self.about(worth)] : [])
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    /// "0.34 % of your Claude Code week" for each plan, nil without one. `name` gives an agent's, `figure` writes a
    /// share.
    func ofWeeks(_ name: (String) -> String, figure: (Double) -> String = Self.exactly) -> String? {
        let parts = shares.filter { $0.value > 0 }.sorted { $0.key < $1.key }.map { agent, share in
            String(localized: "\(figure(share)) of your \(name(agent)) week")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    /// All of it at the API's price, paid or not.
    var price: Double { dollars + worth }
    static func about(_ dollars: Double) -> String { "≈ " + money(dollars) }
    /// A small share told apart from the next one, which `percent` doesn't do.
    static func exactly(_ share: Double) -> String {
        share >= 0.1 ? percent(share) : share < 0.0001 ? "<0.01 %" : String(format: "%.2f %%", share * 100)
    }
    static func money(_ dollars: Double) -> String {
        dollars.formatted(.currency(code: "USD").precision(.fractionLength(2)))
    }
    static func percent(_ share: Double) -> String { share < 0.005 ? "<1 %" : "\(Int((share * 100).rounded())) %" }
}

/// An agent's plan as its week stands: how much of it is used (0 to 1), and the day it began ("yyyy-MM-dd").
struct OverviewPlan: Equatable { var used: Double, since: String }

/// One piece of work: a pull request (or its branch before there is one) with every chat that worked on it, or a chat
/// on the project's main branch.
struct OverviewTask: Identifiable {
    /// `ready` is a pull request GitHub lets in; `open` is any other work not done.
    enum State: Equatable { case done(Date), ready, asks, working, open }
    struct Lines: Equatable { var added = 0, removed = 0 }
    struct Chat: Identifiable {
        var id: String, agent: String, title: String, model: String, turns: Int
        /// The Kelp chat, when it is one.
        var session: String?
        var pay: OverviewPay
        /// What it took today, in the last 7 days, and in all.
        var today: OverviewAmount, week: OverviewAmount, all: OverviewAmount
    }
    var id: String, title: String
    /// The project's name, and its id when it is one of Kelp's.
    var project: String, repo: String?
    var state: State
    var pr: GitHub.PullRequest?
    /// The lines changed and not committed yet.
    var uncommitted: Lines?
    var chats: [Chat]
    /// The last day it was worked on.
    var last: String

    var doneAt: Date? { if case .done(let at) = state { at } else { nil } }
    func spent(_ span: KeyPath<Chat, OverviewAmount>) -> OverviewSpent {
        chats.reduce(OverviewSpent()) { $0 + OverviewSpent($1.pay, $1[keyPath: span]) }
    }
}

/// The last days' work and what it cost, put together from the agents' logs (`UsageTasks`), the projects' pull requests
/// and what the chats do now. An object, so a page that is given the same one again isn't drawn again, and what only
/// one page shows (`groups`, `projects`) is made once, when that page asks for it.
final class OverviewCosts {
    /// What the app knows of the work besides its cost: values, so that a change in any of them can be told.
    struct Known: Equatable {
        struct Chat: Equatable {
            var title: String, status: AgentStatus
            /// The lines its last turn changed that aren't committed.
            var uncommitted: OverviewTask.Lines?
        }
        var open: [String: [GitHub.PullRequest]] = [:], merged: [String: [GitHub.PullRequest]] = [:]   // by project id
        var plans: [String: OverviewPlan] = [:]
        var chats: [String: Chat] = [:]   // by session
        /// The names of Kelp's projects and of the agents, by id.
        var projects: [String: String] = [:], agents: [String: String] = [:]
    }
    let tasks: [OverviewTask]
    /// The last 7 days, oldest first, with what the API was paid on each.
    let days: [UsageTasks.Day]
    var today: String { days.last?.day ?? "" }
    var spentToday: Double { days.last?.cost ?? 0 }

    /// `days` are the last 7, oldest first.
    init(_ read: UsageTasks.Result, days: [String], known: Known) {
        func pay(_ part: UsageTasks.Part) -> OverviewPay {
            if part.api == true { return .api }
            if known.plans[part.agent] != nil { return .plan(part.agent) }
            return .unknown(part.agent)
        }
        let first = days.first ?? "", today = days.last ?? ""
        func sum(_ part: UsageTasks.Part, from: String) -> Double {
            part.days.reduce(0) { $0 + ($1.day >= from ? $1.cost : 0) }
        }
        // A plan's percent is shared out by what each chat's work would cost at the API's price.
        var planned: [String: Double] = [:]
        for part in read.parts {
            if case .plan(let agent) = pay(part), let plan = known.plans[agent] {
                planned[agent, default: 0] += sum(part, from: plan.since)
            }
        }
        func amount(_ part: UsageTasks.Part, from: String) -> OverviewAmount {
            var amount = OverviewAmount(price: sum(part, from: from))
            if case .plan(let agent) = pay(part), let plan = known.plans[agent], let all = planned[agent], all > 0 {
                amount.share = sum(part, from: max(from, plan.since)) / all * plan.used
            }
            return amount
        }
        func chat(_ part: UsageTasks.Part) -> OverviewTask.Chat {
            OverviewTask.Chat(
                id: part.chat, agent: part.agent,
                title: part.session.flatMap { known.chats[$0]?.title } ?? part.title ?? known.agents[part.agent]
                    ?? part.agent,
                model: part.model, turns: part.turns, session: part.session, pay: pay(part),
                today: amount(part, from: today), week: amount(part, from: first), all: amount(part, from: ""))
        }
        let prs = Self.byBranch(known.open).merging(Self.byBranch(known.merged)) { open, _ in open }
        let byTask = Dictionary(grouping: read.parts) { part in
            part.branch.map { "\(part.repo ?? part.project)|\($0)" } ?? part.chat
        }
        tasks = byTask.map { id, parts in
            let chats = parts.map(chat).sorted { ($0.all.price, $0.id) > ($1.all.price, $1.id) }
            let part = parts[0], sessions = chats.compactMap(\.session)   // a group is never empty
            let now = sessions.compactMap { known.chats[$0] }, left = now.compactMap(\.uncommitted)
            let project =
                part.repo.flatMap { known.projects[$0] }
                ?? (part.session == nil ? part.project : String(localized: "Chats"))
            var task = OverviewTask(
                id: id, title: prs[id]?.title ?? chats[0].title, project: project, repo: part.repo, state: .open,
                pr: prs[id], chats: chats, last: parts.flatMap(\.days).map(\.day).max() ?? "")
            if !left.isEmpty {
                task.uncommitted = .init(
                    added: left.reduce(0) { $0 + $1.added }, removed: left.reduce(0) { $0 + $1.removed })
            }
            let committed = part.branch == nil ? sessions.compactMap { read.committed[$0] }.max() : nil
            task.state = Self.state(task, now.map(\.status), committed: committed)
            return task
        }
        self.days = days.map { day in
            UsageTasks.Day(
                day: day,
                cost: read.parts.filter { pay($0) == .api }
                    .reduce(0) { $0 + $1.days.reduce(0) { $0 + ($1.day == day ? $1.cost : 0) } })
        }
    }

    /// The pull requests by the id of the task on their branch. Of several on one branch it is the one merged last, or
    /// the first in the list when none is merged.
    private static func byBranch(_ prs: [String: [GitHub.PullRequest]]) -> [String: GitHub.PullRequest] {
        Dictionary(prs.flatMap { repo, prs in prs.map { ("\(repo)|\($0.headRefName)", $0) } }) { first, next in
            (first.mergedAt ?? "") < (next.mergedAt ?? "") ? next : first
        }
    }

    /// Done is merged, or committed where there is no pull request, with nothing left to commit.
    private static func state(_ task: OverviewTask, _ chats: [AgentStatus], committed: Date?) -> OverviewTask.State {
        if let merged = task.pr?.mergedAt, let at = CIRuns.date(merged) { return .done(at) }
        if task.pr?.isReady == true { return .ready }
        if chats.contains(where: { [.waiting, .error].contains($0) }) { return .asks }
        if chats.contains(.working) { return .working }
        if let committed, task.uncommitted == nil { return .done(committed) }
        return .open
    }

    // MARK: What the pages show

    func done(since: Date) -> Int { tasks.count { ($0.doneAt ?? .distantPast) >= since } }
    var ready: Int { tasks.count { $0.state == .ready } }

    /// What a chat at work has cost so far, when the API is paid for it.
    func dollars(of session: String) -> Double { paid[session] ?? 0 }
    private lazy var paid: [String: Double] = tasks.flatMap(\.chats).reduce(into: [:]) { sums, chat in
        if let session = chat.session, chat.pay == .api { sums[session, default: 0] += chat.all.price }
    }

    /// Today in one project: what got done, the latest first, what waits for the user or lies uncommitted, and what it
    /// spent. `other` is today's work in no pull request and not in those lists, such as a review or a question.
    struct Project: Identifiable {
        var name: String, repo: String?, done: [OverviewTask], open: [OverviewTask], spent: OverviewSpent
        var other: [OverviewTask] = []
        var id: String { repo ?? name }
    }

    /// The projects worked on today and those where something waits, the busiest first.
    func projects(since: Date) -> [Project] {
        if let today = madeToday, today.since == since { return today.projects }
        let projects = Dictionary(grouping: tasks) { $0.repo ?? $0.project }.values.compactMap { tasks -> Project? in
            let done = tasks.filter { ($0.doneAt ?? .distantPast) >= since }
            let open = tasks.filter { task in
                task.doneAt == nil && (task.pr != nil || (task.state == .open && task.uncommitted != nil))
            }
            let spent = tasks.reduce(OverviewSpent()) { $0 + $1.spent(\.today) }
            let listed = Set((done + open).map(\.id))
            let other = tasks.filter { $0.pr == nil && !listed.contains($0.id) && $0.spent(\.today).words != nil }
            guard !done.isEmpty || !open.isEmpty || spent.words != nil else { return nil }
            return Project(
                name: tasks[0].project, repo: tasks[0].repo,
                done: done.sorted { ($0.doneAt ?? since) > ($1.doneAt ?? since) },
                open: open.sorted { ($0.state == .ready ? 0 : 1, $0.title) < ($1.state == .ready ? 0 : 1, $1.title) },
                spent: spent, other: other)
        }
        .sorted { ($1.done.count, $1.spent.price, $0.name) < ($0.done.count, $0.spent.price, $1.name) }
        madeToday = (since, projects)
        return projects
    }
    private var madeToday: (since: Date, projects: [Project])?

    /// The week's work paid for one way, each piece with that part of its cost only, the dearest first.
    struct Group: Identifiable {
        struct Row: Identifiable {
            var task: OverviewTask, amount: OverviewAmount
            var id: String { task.id }
        }
        /// `total` is dollars, or for a plan its share.
        var pay: OverviewPay, rows: [Row], total: Double
        var id: OverviewPay { pay }
        /// The agents that did it, by id.
        var agents: [String] { Set(rows.flatMap(\.task.chats).map(\.agent)).sorted() }
    }

    /// The API first, then the plans, the most used first, then the agents whose plan can't be read.
    private(set) lazy var groups: [Group] = {
        let pays = Set(tasks.flatMap(\.chats).map(\.pay))
        return pays.compactMap { pay -> Group? in
            let rows = tasks.compactMap { task -> Group.Row? in
                var part = task
                part.chats = task.chats.filter { $0.pay == pay && $0.week.price > 0 }.sorted {
                    $0.week.price > $1.week.price
                }
                guard !part.chats.isEmpty else { return nil }
                let amount = part.chats.reduce(into: OverviewAmount()) {
                    ($0.price, $0.share) = ($0.price + $1.week.price, $0.share + $1.week.share)
                }
                return Group.Row(task: part, amount: amount)
            }
            guard !rows.isEmpty else { return nil }
            return Group(
                pay: pay, rows: rows.sorted { ($0.amount.price, $0.id) > ($1.amount.price, $1.id) },
                total: rows.reduce(0) { $0 + (pay.isPlan ? $1.amount.share : $1.amount.price) })
        }
        .sorted { ($0.pay.rank, $1.total, "\($0.pay)") < ($1.pay.rank, $0.total, "\($1.pay)") }
    }()
}

extension OverviewPay {
    fileprivate var isPlan: Bool { if case .plan = self { true } else { false } }
    fileprivate var rank: Int {
        switch self {
        case .api: 0
        case .plan: 1
        case .unknown: 2
        }
    }
}
