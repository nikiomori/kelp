// The Plans section of the Usage tab: every limit now, on one chart through its window, with when each runs out at the
// pace it is filling.
import Core
import CoreUsage
import DesignKit
import KelpKit
import SwiftUI

/// Where a limit is heading at its pace: used up (and back at its reset), full before it resets, or the percent it
/// reaches at the reset.
enum PlanOutlook: Equatable {
    case usedUp(back: Date?)
    case fullBefore(Date)
    case atReset(Double)   // percent
    case unknown

    static func of(
        _ line: UsageView.Line, agent: String, stale: Bool, forecast: LimitForecast, now: Date = Date()
    ) -> PlanOutlook {
        if line.used >= 1 { return .usedUp(back: line.resetAt.flatMap { $0 > now ? $0 : nil }) }
        guard !stale else { return .unknown }   // an old reading's pace says nothing about now
        let key = LimitForecast.key(agent, line.kind)
        if let eta = forecast.untilFull(key, resetAt: line.resetAt, window: line.window, now: now), eta > 0 {
            let full = now.addingTimeInterval(eta)
            if line.resetAt.map({ full < $0 }) ?? true { return .fullBefore(full) }
        }
        return forecast.atReset(key, resetAt: line.resetAt, window: line.window, now: now).map {
            .atReset(min(100, $0))
        }
            ?? .unknown
    }

    var color: Color {
        switch self {
        case .usedUp: .textRed
        case .fullBefore: .textOrange
        default: .secondary
        }
    }

    /// How soon the limit needs attention: used up first, then full before its reset, then the rest.
    var urgency: Int {
        switch self {
        case .usedUp: 2
        case .fullBefore: 1
        default: 0
        }
    }
}

/// The plans now: every limit on one chart through its window (`PlansChart`), and under it their key, a row each,
/// the one most in need first (`PlanKey`). Under them, a line names the agents that report no limits, and one each
/// profile that runs an agent on an account of its own, whose limits aren't read.
struct PlansSection: View {
    let app: AppModel
    /// The agents used in the span that report no limits.
    let unplanned: [String]
    /// Each limit's readings over its window, by `UsageLimitHistory.key`.
    @State private var history: [String: [UsageLimitHistory.Point]] = [:]
    /// The moment the pointer is on in the chart, and the key's row under it. They are only handed down here: reading
    /// one would work every limit out again as the pointer moves.
    @State private var pointed: Date?
    @State private var lit: String?

    var body: some View {
        // Redraws every minute, because the forecasts and "read … ago" age even while nothing else changes.
        TimelineView(.periodic(from: .now, by: 60)) { _ in
            // The present, not the timeline's date, which stands still between its minutes: a new one each time draws
            // the chart again with the section, and so in a new text size (as `UsageChart.now` does).
            let now = Date(), rows = UsageView.rows(app)
            let limits = Self.series(rows, forecast: LimitWatch.of(app).forecast, history: history, now: now)
            if !limits.isEmpty {
                let colors = Self.colors(limits.map(\.id))
                VStack(alignment: .leading, spacing: Metrics.inset) {
                    HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                        Text("Plans").font(.ui(TextSize.body, weight: .semibold))
                        Text(Self.note(rows, charted: limits.contains { $0.start != nil }, now: now))
                            .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                    }
                    if limits.contains(where: { $0.start != nil }) {
                        PlansChart(series: limits, colors: colors, now: now, pointed: $pointed, lit: $lit)
                    }
                    PlanKey(
                        app: app, rows: rows, limits: limits, colors: colors, now: now, pointed: $pointed, lit: $lit)
                    ForEach(Self.footnotes(app, unplanned: unplanned), id: \.self) { line in
                        Text(line).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                    }
                }
            }
        }
        // Read again when a limit reads differently, because the daemon keeps a reading as it lands.
        .task(id: Self.readings(app)) {
            if let read = await app.quiet(UsageLimitHistory()), !Task.isCancelled { history = read.limits }
        }
    }

    /// What the limits read now, in one string that changes when any of them does.
    static func readings(_ app: AppModel) -> String {
        (app.latest(LimitsEvent.self)?.usage.fresh() ?? []).map {
            "\($0.agent)|\($0.limit.kind)|\($0.limit.percent)|\($0.readAt?.timeIntervalSince1970 ?? 0)"
        }
        .joined(separator: ",")
    }

    /// "read 1 min ago", from the newest reading, and on a chart what its lines are.
    private static func note(_ rows: [UsageView.Row], charted: Bool, now: Date) -> String {
        let read = rows.filter { !$0.stale }.compactMap(\.readAt).max().map { at in
            at.timeIntervalSince(now) > -60
                ? String(localized: "read just now") : String(localized: "read \(shortAgo(at, now: now)) ago")
        }
        let key =
            charted ? String(localized: "solid = readings, dotted = this pace, a line drops to 0 at its reset") : nil
        return [read, key].compactMap { $0 }.joined(separator: " · ")
    }

    /// The lines under the key: the agents that report no limits, and the profiles that run an agent on an account of
    /// their own.
    private static func footnotes(_ app: AppModel, unplanned: [String]) -> [String] {
        let profiles = Profile.list(stored: app.settings[SettingKeys.kelpProfiles])
        return
            (unplanned.isEmpty
            ? [] : [String(localized: "\(unplanned.formatted(.list(type: .and))) report no plan limits.")])
            + ownAccounts(profiles, name: app.catalog.name)
    }

    /// A line for each profile that runs an agent on an account of its own: the limits read are each agent's own
    /// login's, so that account's aren't among them.
    /// Limit: an account profile's limits aren't read (the probes run each agent on its own login).
    nonisolated static func ownAccounts(_ profiles: [Profile], name: (String) -> String) -> [String] {
        profiles.compactMap { profile in
            guard let accounts = profile.accounts, !accounts.isEmpty else { return nil }
            let agents = accounts.keys.sorted().map(name).formatted(.list(type: .and))
            return String(localized: "\(profile.name) runs \(agents) on an account of its own: its limits aren’t read.")
        }
    }

    /// Every limit, the cards' order kept (the agent most in need first, then its fullest limit first), each as its
    /// line on the chart.
    static func series(
        _ rows: [UsageView.Row], forecast: LimitForecast, history: [String: [UsageLimitHistory.Point]], now: Date
    ) -> [LimitSeries] {
        let rows = rows.map { row -> (row: UsageView.Row, outlooks: [PlanOutlook]) in
            var row = row
            row.lines.sort { $0.used > $1.used }
            return (
                row, row.lines.map { PlanOutlook.of($0, agent: row.id, stale: row.stale, forecast: forecast, now: now) }
            )
        }
        return ordered(rows).flatMap { row, outlooks in
            zip(row.lines, outlooks).map { line, outlook in
                LimitSeries.of(
                    row, line: line, outlook: outlook, history: history[UsageLimitHistory.key(row.id, line.kind)] ?? [],
                    now: now)
            }
        }
    }

    /// The agents in order of need: fresh readings first, then the most urgent outlook, then the fullest.
    nonisolated static func ordered(
        _ rows: [(row: UsageView.Row, outlooks: [PlanOutlook])]
    ) -> [(row: UsageView.Row, outlooks: [PlanOutlook])] {
        rows.sorted { left, right in
            let rank = { (card: (row: UsageView.Row, outlooks: [PlanOutlook])) in
                (card.row.stale ? 0 : 1, card.outlooks.map(\.urgency).max() ?? 0, card.row.main?.used ?? 0)
            }
            return rank(left) > rank(right)
        }
    }

    /// The limits' colours, in their order. None is orange, yellow or red: on this page those say a plan runs out.
    static let palette: [Color] = [.blue, .cyan, .purple, .brown, .indigo, .teal, .mint, .pink, .green]
    static func colors(_ ids: [String]) -> [String: Color] {
        Dictionary(ids.enumerated().map { ($1, palette[$0 % palette.count]) }, uniquingKeysWith: { a, _ in a })
    }
}

/// The key under the Plans chart, as the system's table: a row a limit, with its colour, what it reads now, what it
/// reads at the moment the pointer is on in the chart (a column there only then), where its pace ends, and when it
/// resets. The row under the pointer lights its line. An old reading's row is dimmed and says how old it is.
private struct PlanKey: View {
    let app: AppModel
    /// The agents the limits are of, which say how old each reading is.
    let rows: [UsageView.Row]
    let limits: [LimitSeries]
    let colors: [String: Color]
    let now: Date
    @Binding var pointed: Date?
    @Binding var lit: String?

    var body: some View {
        let cells = Dictionary(limits.map { ($0.id, cells($0)) }, uniquingKeysWith: { a, _ in a })
        let stamp = limits.map { "\($0.id):\($0.line.used):\($0.outlook)" }.joined(separator: ",")
        UsageGroupTable(
            ids: limits.map(\.id), cells: cells, stamp: "\(stamp) \(Int(now.timeIntervalSince1970 / 60))",
            nameTitle: String(localized: "Limit"), autosave: "UsagePlans",
            order: .constant(.init(by: .cost, ascending: false)),
            columns: [.name, .now, .pointed, .outlook, .resets],
            titles: [.pointed: pointed.map { PlansChart.moment($0) } ?? ""],
            hidden: pointed == nil ? [.pointed] : [], hovered: $lit, sorts: false)
    }

    private func cells(_ limit: LimitSeries) -> [AnyView] {
        let row = rows.first { $0.id == limit.agent }
        let stale = row?.stale == true, dim = stale ? Metrics.unavailable : 1
        let name = HStack(spacing: Metrics.gap) {
            Circle().fill(colors[limit.id] ?? .secondary).frame(width: Metrics.legendDot, height: Metrics.legendDot)
            Text(app.catalog.name(limit.agent)).lineLimit(1)
            Text(limit.line.label).foregroundStyle(.secondary).lineLimit(1)
            if stale, let at = row?.readAt {
                Text("read \(shortAgo(at, now: now)) ago").foregroundStyle(.secondary).lineLimit(1)
            }
        }
        let pointedWords = pointed.map { limit.words(at: $0) }
        let resets = limit.line.resetAt.map {
            $0.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
        }
        return [
            cell(name, dim), cell(Text(UsageView.percent(limit.line.used)).monospacedDigit(), dim, trailing: true),
            cell(
                Text(pointedWords?.text ?? "").monospacedDigit().foregroundStyle(pointedWords?.color ?? .secondary),
                dim,
                trailing: true),
            cell(Text(limit.outlook.pace(now: now)).foregroundStyle(limit.outlook.color).lineLimit(1), dim),
            cell(Text(resets ?? limit.line.resets ?? "—").foregroundStyle(.secondary).lineLimit(1), dim)
        ]
    }

    private func cell(_ view: some View, _ opacity: Double, trailing: Bool = false) -> AnyView {
        AnyView(
            view.font(.ui(TextSize.row)).opacity(opacity)
                .frame(maxWidth: .infinity, alignment: trailing ? .trailing : .leading))
    }
}
