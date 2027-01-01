import AppKit
import Charts
import Core
import CoreUsage
import DesignKit
import KelpKit
import SwiftUI

/// The "usage:" tab, opened with Window › Usage (⌥⌘U). It first shows the agents' plans now: every limit on one chart
/// through its window, with when each runs out at its pace (`PlansSection`). Under them is the History: what the agents
/// used over a span, read from their own logs on this Mac, as one chart and one table split by agent, model, project or
/// chat. The chart's bars and the table's rows share their colours; a row under the pointer lights its part of the
/// bars, and a click on a row narrows the page to it.
struct UsageReportView: View {
    static let chartHeight: CGFloat = 200   // the days' chart
    static let keyNarrowest: CGFloat = 180   // the chart's key
    static let listed = 8   // the table's rows before Show All
    let app: AppModel
    init(app: AppModel) { self.app = app }
    @State var range = 30
    enum AgentSort: String { case agent, tokens, cost, week }
    struct AgentOrder: Equatable { var by: AgentSort, ascending: Bool }
    /// Each split's table order: the most expensive first until its header is clicked (the chats: their week).
    @State var orders: [UsageSplit: AgentOrder] = [
        .agent: .init(by: .cost, ascending: false), .model: .init(by: .cost, ascending: false),
        .project: .init(by: .cost, ascending: false), .chat: .init(by: .week, ascending: false)
    ]
    @State var split = UsageSplit.agent
    @State var showsAll = false
    @State var byCost = true
    /// What the page is narrowed to: an agent's id, a model's or a project's name.
    @State var selected: String?
    @State var model: String?
    @State var project: String?
    /// The chart's bar under the pointer (its date), and the table's row under it. The page only hands them down and
    /// never reads them: reading one here would work the page out again as the pointer moves.
    @State var day: Date?
    @State var lit: String?
    @State var usage: UsageAgents.Result?
    @State private var loading = true
    /// The read has gone on for a second: only then does its wait show (a spinner beside figures already shown).
    @State var slow = false
    @State private var failed: String?
    /// The agents used in the span that report no plan limits, from the last read of all of them.
    @State private var unplanned: [String] = []

    /// The colours of a split's rows, the biggest first. None is orange, yellow or red: on this page those say a plan
    /// is near its limit or used up.
    static let palette: [Color] = [.blue, .purple, .brown, .mint, .cyan, .teal, .green, .pink, .indigo]
    /// The spans the picker offers, in days; the last is the year, by month.
    private static let spans = [7, 30, 90, 365]
    var months: Bool { range == 365 }

    var body: some View {
        // The bar stays put over the page. The page is as wide as the pane, and at least 700. A narrower pane
        // scrolls sideways, starting from the left.
        VStack(spacing: 0) {
            bar
            GeometryReader { pane in
                ScrollView([.vertical, .horizontal]) {
                    page.padding(.horizontal, Metrics.pageInset).padding(.vertical, Metrics.pageTop).frame(
                        width: max(pane.size.width, 700), alignment: .leading)
                }
                .defaultScrollAnchor(.topLeading)
            }
        }
        .watchingPlans(app)
        .task(id: "\(range)|\(project ?? "")|\(model ?? "")|\(selected ?? "")|\(weekKey)") { await load() }
        .onChange(of: split) {
            showsAll = false
            lit = nil
        }
        .onChange(of: narrowing.only, initial: true) {
            switch narrowing.only {
            case .project(let name): (selected, model, project) = (nil, nil, name)
            // Split by project: what used an agent's plan up is asked of one agent, and by agent it would be one row.
            case .agent(let id): (selected, model, project, split) = (id, nil, nil, .project)
            case nil: return
            }
            narrowing.only = nil
        }
    }

    private var narrowing: UsageNarrowing { app.part(UsageNarrowing.init) }

    private var page: some View {
        VStack(alignment: .leading, spacing: Metrics.blockGap) {
            // The plans come first, because they say whether work can go on now. They don't depend on the span.
            PlansSection(app: app, unplanned: unplanned)
            history
        }
        // What arrives later comes in with `appear`, never at once.
        .animation(.easeOut(duration: Motion.duration(Motion.appear)), value: usage != nil)
        .animation(.easeOut(duration: Motion.duration(Motion.fast)), value: failed)   // the failure line fades
    }

    /// The tab's bar, as every page has one: its name and where the figures come from. Banners start under it.
    private var bar: some View {
        ContentBar(inset: Metrics.pageInset) {
            Text("Usage").font(.ui(TextSize.body, weight: .semibold))
            Text("From each agent’s own logs and /usage on this Mac").font(.ui(TextSize.caption))
                .foregroundStyle(.secondary).lineLimit(1)
            Spacer()
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: Metrics.inset) {
            title
            // A read that fails over figures already shown leaves them there, with one line saying so.
            if let failed, usage != nil { FailureLine(failed) { Task { await load() } } }
            if let usage, !usage.days.isEmpty {
                // Read once and handed on: each read takes every limit's text apart again. In here and not in `body`,
                // because reading it is also what draws the page again with the settings (a new text size).
                let plans = UsageView.rows(app), figures = figures(usage, plans)
                kpis(usage).transition(.opacity)
                splitBar(figures)
                UsageChart(
                    figures: figures, byCost: byCost, months: months, since: usage.since, now: Date(),
                    weekStart: weekStart(plans), amount: amount, day: $day, lit: $lit
                )
                .padding(.top, Metrics.gapWide)   // the week lines' names stand over it
                table(usage, figures)
                foot(figures)
            } else if let failed, usage == nil {
                // With no figures yet, the failure is the block's state: the block every tab shows, with a way on.
                EmptyState(
                    String(localized: "Couldn’t Read the Usage"), symbol: "exclamationmark.triangle", lifted: false
                ) {
                    Text(failed)
                } actions: {
                    Button(String(localized: "Try Again")) { Task { await load() } }
                }
            } else if !loading, failed == nil {
                EmptyState(String(localized: "No Conversations in This Time"), symbol: "chart.bar", lifted: false)
            } else if slow {
                SpinnerView()
            }
        }
    }

    /// What the History shows of `usage` for what is chosen on the page now.
    private func figures(_ usage: UsageAgents.Result, _ plans: [UsageView.Row]) -> UsageFigures {
        UsageFigures(
            usage, split: split, order: orders[split] ?? .init(by: .cost, ascending: false), byCost: byCost,
            months: months, days: range, showsAll: showsAll,
            shares: split == .chat ? Self.chatShares(usage, plans) : [:], name: name)
    }

    /// The block's title, the span and what the page is narrowed to, and the span's picker at the right. A read over
    /// figures already shown has a spinner beside them.
    private var title: some View {
        HStack(alignment: .center, spacing: Metrics.gapWide) {
            Text("History").font(.ui(TextSize.body, weight: .semibold))
            if let usage {
                Text(
                    (Date(timeIntervalSince1970: usage.since)..<Date()).formatted(
                        months ? .interval.month(.abbreviated).year() : .interval.month(.abbreviated).day())
                )
                .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
            }
            let only = [selected.map { app.catalog.name($0) }, model.map(Self.model), project].compactMap { $0 }
            if !only.isEmpty {
                Text("Only \(only.joined(separator: " · "))").font(.ui(TextSize.caption))
                Button("Show All") {
                    selected = nil
                    model = nil
                    project = nil
                }
                .controlSize(.small).font(.ui(TextSize.row))
            }
            if slow, usage != nil { SpinnerView() }
            Spacer()
            Segments(
                labels: [
                    String(localized: "7 Days"), String(localized: "30 Days"), String(localized: "90 Days"),
                    String(localized: "12 Months")
                ],
                name: String(localized: "Period"),
                selection: Binding {
                    Self.spans.firstIndex(of: range) ?? 1
                } set: {
                    range = Self.spans[$0]
                }
            )
            .controlSize(.small).fixedSize()
        }
    }

    /// "Per day by [Agent | Model | Project | Chat]", and Cost or Tokens at the right.
    private func splitBar(_ figures: UsageFigures) -> some View {
        HStack(alignment: .center, spacing: Metrics.gapWide) {
            Text(months ? "Per month" : "Per day").font(.ui(TextSize.body, weight: .semibold))
            Text("by").font(.ui(TextSize.caption)).foregroundStyle(.secondary)
            Segments(
                labels: [
                    String(localized: "Agent"), String(localized: "Model"), String(localized: "Project"),
                    String(localized: "Chat")
                ],
                name: String(localized: "Split by"),
                selection: Binding {
                    split.rawValue
                } set: {
                    split = UsageSplit(rawValue: $0) ?? .agent
                }
            )
            .controlSize(.small).fixedSize()
            Spacer()
            averageKey(figures.average)
            Segments(
                labels: [String(localized: "Cost"), String(localized: "Tokens")],
                name: String(localized: "Measure"),
                selection: Binding {
                    byCost ? 0 : 1
                } set: {
                    byCost = $0 == 0
                }
            )
            .controlSize(.small).fixedSize()
        }
    }

    /// Show All under a long table, and the footnote. The ⓘ beside it says which agents are read and what is left out.
    private func foot(_ figures: UsageFigures) -> some View {
        HStack(spacing: Metrics.gapWide) {
            let count = figures.rows.count
            if count > Self.listed {
                Button(showsAll ? String(localized: "Show Fewer") : String(localized: "Show All \(count)")) {
                    showsAll.toggle()
                }
                .controlSize(.small).font(.ui(TextSize.row))
            }
            HStack(spacing: Metrics.gap) {
                Text("Prices are API list prices: a plan bills differently.")
                HelpMark(text: Self.sources)
            }
            .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
        }
    }

    /// Whose logs are read, and what the figures leave out.
    static let sources = String(
        localized: """
            Read from each agent’s own logs on this Mac: Claude Code (every account profile), Codex, Grok, Antigravity, Kimi Code, \
            Copilot, OpenCode, Kilo Code, pi, oh-my-pi, Qwen Code and Gemini CLI. Cursor, Amp and fx keep no token counts on \
            disk; Droid, Goose, Hermes and Kiro keep only a session’s. Tokens include reads from the cache, which cost far \
            less than fresh input. Prices are list prices (Grok’s, pi’s and OpenCode’s as they report them); a subscription bills \
            differently, and "—" is a model without one.
            """)

    /// The weeks, to the hour, so a read isn't repeated each time a reset's minutes are read again.
    private var weekKey: String { "\(Self.weeks(UsageView.rows(app)).values.map { Int($0 / 3600) }.sorted())" }

    private func load() async {
        loading = true
        let narrowed = selected != nil || model != nil || project != nil
        let weeks = Self.weeks(UsageView.rows(app))
        let read = await whileSlow {
            withAnimation(.easeOut(duration: Motion.duration(Motion.fast))) { slow = true }
        } during: {
            await app.tryCall(
                UsageAgents(days: range, project: project, weeks: weeks, model: model, agent: selected))
        }
        // Cancelled: the page asks something else now, and what it shows is that newer read's to say.
        guard !Task.isCancelled else { return }
        slow = false
        failed = read.error
        if let fresh = read.value {
            usage = fresh
            if !narrowed {
                unplanned = Self.unplanned(fresh, planned: UsageView.rows(app).map(\.id), name: app.catalog.name)
            }
        }
        loading = false
    }

    /// The agents used in the span that report no plan limits, by name.
    nonisolated static func unplanned(
        _ usage: UsageAgents.Result, planned: [String], name: (String) -> String
    ) -> [String] {
        usage.agents.filter { $0.tokens > 0 && !planned.contains($0.id) }.map { name($0.id) }
    }

    // MARK: Formats

    /// Returns a model's name as Claude Code shows it, such as "claude-opus-5-5" → "Opus 5.5" and
    /// "claude-haiku-4-5-20251001" → "Haiku 4.5". Other agents' models stay as those agents write them.
    static func model(_ id: String) -> String {
        guard id.hasPrefix("claude-") else { return id }
        var words: [String] = []
        for part in id.dropFirst(7).split(separator: "-").map(String.init) where !(part.count == 8 && Int(part) != nil)
        {   // not a snapshot's date
            if Int(part) != nil, let prev = words.last, prev.last?.isNumber == true {
                words[words.count - 1] += "." + part
            } else {
                words.append(part.prefix(1).uppercased() + part.dropFirst())
            }
        }
        return words.joined(separator: " ")
    }

    /// Parses a day as the daemon writes it ("2026-10-29", local time) into the start of that day.
    static func date(_ day: String) -> Date { dayFormat.date(from: day) ?? Date() }
    private static let dayFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
    /// Formats dollars, with cents for amounts under ten.
    nonisolated static func dollars(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(value < 10 ? 2 : 0)))
    }
    /// Formats dollars, or "—" for tokens with no price (a model without a list price).
    func money(_ value: Double, _ tokens: Int) -> String { value == 0 && tokens > 0 ? "—" : Self.dollars(value) }
    /// Formats a chart's figure in dollars or tokens, whichever the chart shows.
    func amount(_ value: Double) -> String { byCost ? Self.dollars(value) : count(Int(value)) }
    func count(_ number: Int) -> String { number.formatted(.number.notation(.compactName)) }
    func percent(_ part: Int, of whole: Int) -> String {
        UsageView.percent(Double(part) / Double(max(1, whole)))
    }
}
