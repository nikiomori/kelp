import Core
import CoreUsage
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
    /// "0.34 % of your Claude Code week" for each plan, nil without one. `name` gives an agent's.
    func ofWeeks(_ name: (String) -> String) -> String? {
        let parts = shares.filter { $0.value > 0 }.sorted { $0.key < $1.key }.map { agent, share in
            String(localized: "\(Self.exactly(share)) of your \(name(agent)) week")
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
    struct Chat: Identifiable {
        var id: String, title: String
        /// The Kelp chat, when it is one.
        var session: String?
        var pay: OverviewPay
        /// What it took today, in the last 7 days, and in all.
        var today: OverviewAmount, week: OverviewAmount, all: OverviewAmount
    }
    var id: String, title: String
    /// The project's name, and its id when it is one of Kelp's.
    var project: String, repo: String?
    var pr: GitHub.PullRequest?
    /// When its pull request was merged, or when it was committed on the main branch with nothing left over.
    var mergedAt: Date?, committedAt: Date?
    var chats: [Chat]

    var isOpen: Bool { pr != nil && mergedAt == nil }
    func spent(_ span: KeyPath<Chat, OverviewAmount>) -> OverviewSpent {
        chats.reduce(OverviewSpent()) { $0 + OverviewSpent($1.pay, $1[keyPath: span]) }
    }
}

/// A line of the day or the week: a project, a goal or another piece of work, with how long its agents were at it and
/// what that cost.
struct OverviewLine: Identifiable {
    var id: String, name: String, words: String
    var worked: TimeInterval, spent: OverviewSpent
    /// What a click shows: a goal, by its id, or another piece of work. A project's line only tells.
    var goal: String?, task: OverviewTask?

    /// Whether anyone was at it, or it cost something.
    var isWork: Bool { worked > 0 || spent.price > 0 }
}

/// The last days' work and what it cost, put together from the agents' logs (`UsageTasks`), the projects' pull requests
/// and what the chats do now. An object, so a page that is given the same one again isn't drawn again.
final class OverviewCosts {
    /// What the app knows of the work besides its cost: values, so that a change in any of them can be told.
    struct Known: Equatable {
        struct Chat: Equatable {
            var title: String, status: AgentStatus
            /// Whether its last turn left files that aren't committed.
            var uncommitted = false
        }
        var open: [String: [GitHub.PullRequest]] = [:], merged: [String: [GitHub.PullRequest]] = [:]   // by project id
        var plans: [String: OverviewPlan] = [:]
        var chats: [String: Chat] = [:]   // by session
        /// The names of Kelp's projects and of the agents, by id.
        var projects: [String: String] = [:], agents: [String: String] = [:]
        /// Each chat's status changes in these days, oldest first.
        var trails: [String: [SessionHistory.Change]] = [:]
    }
    /// A goal with every chat that was at its tasks.
    struct Goal: Equatable { var id: String, name: String, project: String, chats: Set<String> }

    let tasks: [OverviewTask]
    private let known: Known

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
                id: part.chat,
                title: part.session.flatMap { known.chats[$0]?.title } ?? part.title ?? known.agents[part.agent]
                    ?? part.agent,
                session: part.session, pay: pay(part),
                today: amount(part, from: today), week: amount(part, from: first), all: amount(part, from: ""))
        }
        let byTask = Dictionary(grouping: read.parts) { part in
            part.branch.map { "\(part.repo ?? part.project)|\($0)" } ?? part.chat
        }
        let prs = Self.byBranch(known.open).merging(Self.byBranch(known.merged)) { open, _ in open }
        tasks = byTask.map { id, parts in
            let chats = parts.map(chat).sorted { ($0.all.price, $0.id) > ($1.all.price, $1.id) }
            let part = parts[0], sessions = chats.compactMap(\.session)   // a group is never empty
            let pr = prs[id]
            // Work on the main branch isn't done while its chat goes on, or while some of it isn't committed.
            let goesOn = sessions.compactMap { known.chats[$0] }.contains {
                $0.uncommitted || [.working, .waiting, .error].contains($0.status)
            }
            let project =
                part.repo.flatMap { known.projects[$0] }
                ?? (part.session == nil ? part.project : String(localized: "Chats"))
            return OverviewTask(
                id: id, title: pr?.title ?? chats[0].title, project: project, repo: part.repo, pr: pr,
                mergedAt: pr?.mergedAt.flatMap(CIRuns.date),
                committedAt: part.branch == nil && !goesOn ? sessions.compactMap { read.committed[$0] }.max() : nil,
                chats: chats)
        }
        self.known = known
    }

    /// The pull requests by the id of the task on their branch. Of several on one branch it is the one merged last, or
    /// the first in the list when none is merged.
    private static func byBranch(_ prs: [String: [GitHub.PullRequest]]) -> [String: GitHub.PullRequest] {
        Dictionary(prs.flatMap { repo, prs in prs.map { ("\(repo)|\($0.headRefName)", $0) } }) { first, next in
            (first.mergedAt ?? "") < (next.mergedAt ?? "") ? next : first
        }
    }

    // MARK: What the pages show

    /// What a chat at work has cost so far, when the API is paid for it.
    func dollars(of session: String) -> Double { paid[session] ?? 0 }
    private lazy var paid: [String: Double] = tasks.flatMap(\.chats).reduce(into: [:]) { sums, chat in
        if let session = chat.session, chat.pay == .api { sums[session, default: 0] += chat.all.price }
    }

    /// The projects worked on since the day began, the dearest first.
    func today(since start: Date, now: Date = Date()) -> [OverviewLine] {
        let lines = Dictionary(grouping: tasks) { $0.repo ?? $0.project }.compactMap { id, tasks -> OverviewLine? in
            let merged = tasks.count { ($0.mergedAt ?? .distantPast) >= start }
            let committed = tasks.count { ($0.committedAt ?? .distantPast) >= start }
            let open = tasks.count(where: \.isOpen)
            let words = [
                merged > 0 ? String(localized: "\(merged) merged") : nil,
                committed > 0 ? String(localized: "\(committed) committed") : nil,
                open > 0 ? String(localized: "\(open) open") : nil
            ].compactMap { $0 }.joined(separator: ", ")
            let line = OverviewLine(
                id: id, name: tasks[0].project, words: words.isEmpty ? Self.nothing : words,
                worked: worked(tasks, since: start, now: now),
                spent: tasks.reduce(OverviewSpent()) { $0 + $1.spent(\.today) })
            return merged + committed > 0 || line.isWork ? line : nil
        }
        return Self.dearestFirst(lines)
    }

    /// The week's work, the dearest first: a goal with all that was done for it, and every other piece by itself.
    func week(since start: Date, goals: [Goal] = [], now: Date = Date()) -> [OverviewLine] {
        let owners = Dictionary(
            goals.flatMap { goal in goal.chats.map { ($0, goal) } }, uniquingKeysWith: { a, _ in a })
        func owner(_ task: OverviewTask) -> Goal? {
            task.chats.lazy.compactMap(\.session).compactMap { owners[$0] }.first
        }
        let lines = Dictionary(grouping: tasks) { owner($0)?.id ?? $0.id }.compactMap { id, tasks -> OverviewLine? in
            let goal = owner(tasks[0]), chats = Set(tasks.flatMap(\.chats).map(\.id)).count
            let line = OverviewLine(
                id: id, name: goal?.name ?? tasks[0].title,
                words: (goal?.project ?? tasks[0].project) + ", " + String(localized: "\(chats) chats"),
                worked: worked(tasks, since: start, now: now),
                spent: tasks.reduce(OverviewSpent()) { $0 + $1.spent(\.week) },
                goal: goal?.id, task: goal == nil ? tasks[0] : nil)
            let isDone = tasks.contains { ($0.mergedAt ?? $0.committedAt ?? .distantPast) >= start }
            return isDone || line.isWork ? line : nil
        }
        return Self.dearestFirst(lines)
    }

    private static func dearestFirst(_ lines: [OverviewLine]) -> [OverviewLine] {
        lines.sorted { ($1.spent.price, $1.worked, $0.id) < ($0.spent.price, $0.worked, $1.id) }
    }
    private static var nothing: String { String(localized: "Nothing merged yet") }

    /// "9 pull requests merged in 3 projects, $31.40.", with the projects only where `inProjects`.
    func facts(since start: Date, _ span: KeyPath<OverviewTask.Chat, OverviewAmount>, inProjects: Bool) -> String {
        let merged = tasks.filter { ($0.mergedAt ?? .distantPast) >= start }
        let projects = Set(merged.map { $0.repo ?? $0.project }).count
        let words =
            merged.isEmpty
            ? Self.nothing
            : inProjects
                ? String(localized: "\(merged.count) pull requests merged in \(projects) projects")
                : String(localized: "\(merged.count) pull requests merged")
        let spent = tasks.reduce(OverviewSpent()) { $0 + $1.spent(span) }
        return words + (spent.words.map { ", " + $0 } ?? "") + "."
    }

    /// How long the chats of `tasks` were at work since `start`, together.
    /// Limit: a chat that worked on two branches counts its whole time for each, and one deleted since has none.
    private func worked(_ tasks: [OverviewTask], since start: Date, now: Date) -> TimeInterval {
        Set(tasks.flatMap(\.chats).compactMap(\.session)).reduce(0) { sum, id in
            // A trail that ends at work, of a chat that isn't, was cut off: nobody knows how long that lasted.
            let end = known.chats[id]?.status == .working ? now : .distantPast
            return sum + Self.worked(known.trails[id] ?? [], since: start, until: end)
        }
    }
    /// The time spent at work from `start` on in status changes that are oldest first. The last one lasts until `end`.
    static func worked(_ changes: [SessionHistory.Change], since start: Date, until end: Date) -> TimeInterval {
        zip(changes, changes.dropFirst().map(\.at) + [end]).reduce(0) { sum, step in
            guard step.0.status == .working else { return sum }
            return sum + max(0, step.1.timeIntervalSince(max(step.0.at, start)))
        }
    }
}
