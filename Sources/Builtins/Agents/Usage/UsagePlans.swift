// The Plans section of the Usage tab. It shows each agent's limits now, with a bar for each, and when each limit runs
// out at the pace it is filling.
import Core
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

    /// Returns the line under the bar, which says when the limit runs out or resets.
    func text(_ line: UsageView.Line, now: Date = Date()) -> String {
        let resets = line.resets.map { String(localized: " · resets \($0)") } ?? ""
        switch self {
        case .usedUp(let back?):
            let at = ResetTime.shown(back, now: now), left = LimitForecast.duration(back.timeIntervalSince(now))
            return String(localized: "Used up · back \(at), in \(left)")
        case .usedUp: return String(localized: "Used up")
        case .fullBefore(let at):
            return String(localized: "Full around \(ResetTime.shown(at, now: now)) at this pace") + resets
        case .atReset(let percent):
            return String(localized: "About \(Int(percent.rounded()))% at reset") + resets
        case .unknown: return line.resets.map { String(localized: "Resets \($0)") } ?? ""
        }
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

/// A card for each agent that reports plan limits, with the one that needs attention first. Under the cards, a line
/// names the agents that report none. With two profiles or more the cards are grouped under the profile that uses each
/// login (`byProfile`).
struct PlanCards: View {
    let app: AppModel
    /// The agents used in the span that report no limits.
    let unplanned: [String]
    /// Each limit's readings over its window, by `UsageLimitHistory.key`.
    @State private var history: [String: [UsageLimitHistory.Point]] = [:]

    var body: some View {
        // Redraws every minute, because the forecasts and "read … ago" age even while nothing else changes.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let cards = Self.cards(app, now: context.date), pace = app.settings[SettingKeys.usagePace]
            if !cards.isEmpty {
                VStack(alignment: .leading, spacing: Metrics.gapWide) {
                    HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                        Text("Plans").font(.ui(TextSize.body, weight: .semibold))
                        (pace ? Text("now · the tick is where an even pace would be") : Text("now"))
                            .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                    }
                    if let groups = Self.byProfile(cards, Profile.list(stored: app.settings[SettingKeys.kelpProfiles]))
                    {
                        ForEach(groups.indices, id: \.self) { index in
                            let group = groups[index]
                            HStack(spacing: Metrics.gap) {
                                Image(nsImage: group.profile.avatar).resizable().frame(
                                    width: Metrics.appIcon, height: Metrics.appIcon)
                                Text(group.profile.title).font(.ui(TextSize.row, weight: .semibold))
                            }
                            .padding(.top, Metrics.gap)
                            grid(group.cards, pace: pace, now: context.date)
                        }
                    } else {
                        grid(cards, pace: pace, now: context.date)
                    }
                    if !unplanned.isEmpty {
                        Text("\(unplanned.joined(separator: ", ")) report no plan limits.")
                            .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                    }
                }
            }
        }
        // Read again when a limit reads differently, because the daemon keeps a reading as it lands.
        .task(id: Self.readings(app)) {
            if let read = await app.quiet(UsageLimitHistory()) { history = read.limits }
        }
    }

    private func grid(_ cards: [Card], pace: Bool, now: Date) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 260), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12
        ) {
            ForEach(cards, id: \.row.id) { card in
                PlanCard(app: app, row: card.row, outlooks: card.outlooks, pace: pace, now: now, history: history)
            }
        }
    }

    typealias Card = (row: UsageView.Row, outlooks: [PlanOutlook])

    /// What the limits read now, in one string that changes when any of them does.
    static func readings(_ app: AppModel) -> String {
        (app.latest(LimitsEvent.self)?.usage.fresh() ?? []).map {
            "\($0.agent)|\($0.limit.kind)|\($0.limit.percent)|\($0.readAt?.timeIntervalSince1970 ?? 0)"
        }
        .joined(separator: ",")
    }

    /// The cards under each of `profiles` that uses their login, in Settings order, or nil with one profile, when the
    /// cards stand together as before. The limits read are of each agent's own login, so a profile has the cards of
    /// the agents it runs on their own login, and a login several profiles use is under each. A profile that runs
    /// every agent on another account has none, and isn't listed.
    /// Limit: an account profile's limits aren't read (the probes run each agent on its own login).
    nonisolated static func byProfile(_ cards: [Card], _ profiles: [Profile]) -> [(profile: Profile, cards: [Card])]? {
        guard profiles.count > 1 else { return nil }
        return profiles.compactMap { profile -> (profile: Profile, cards: [Card])? in
            let own = cards.filter { card in profile.accounts?[card.row.id] == nil }
            return own.isEmpty ? nil : (profile: profile, cards: own)
        }
    }

    /// Returns each agent's limits, the fullest first, with their outlooks. The cards are in order of need, with old
    /// readings last.
    static func cards(_ app: AppModel, now: Date) -> [Card] {
        let forecast = LimitWatch.of(app).forecast
        let cards = UsageView.rows(app).map { row -> Card in
            var row = row
            row.lines.sort { $0.used > $1.used }
            return (
                row, row.lines.map { PlanOutlook.of($0, agent: row.id, stale: row.stale, forecast: forecast, now: now) }
            )
        }
        return ordered(cards)
    }

    nonisolated static func ordered(_ cards: [Card]) -> [Card] {
        cards.sorted { left, right in
            let rank = { (card: Card) in
                (card.row.stale ? 0 : 1, card.outlooks.map(\.urgency).max() ?? 0, card.row.main?.used ?? 0)
            }
            return rank(left) > rank(right)
        }
    }
}

private struct PlanCard: View {
    let app: AppModel
    let row: UsageView.Row
    let outlooks: [PlanOutlook]
    let pace: Bool
    let now: Date
    var history: [String: [UsageLimitHistory.Point]] = [:]

    private var usedUp: Bool { outlooks.contains { $0.urgency == 2 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: Metrics.gapWide) {
                if let icon = app.catalog.icon(row.id) {
                    Image(nsImage: icon).frame(width: Metrics.iconSlot, height: Metrics.iconSlot)
                }
                Text(row.fullName).font(.ui(TextSize.body, weight: .semibold)).lineLimit(1)
                Spacer(minLength: Metrics.gap)
                if let at = row.readAt {
                    Text(
                        at.timeIntervalSince(now) > -60
                            ? String(localized: "read just now")
                            : String(localized: "read \(shortAgo(at, now: now)) ago")
                    )
                    .font(.ui(TextSize.caption)).foregroundStyle(.secondary)   // the card is dimmed and "~" already
                    .lineLimit(1)
                }
            }
            ForEach(Array(zip(row.lines, outlooks).enumerated()), id: \.offset) { _, pair in
                limit(pair.0, pair.1)
            }
            if row.id == Session.claudeAgent, let spent = Self.claudeSpent(app) {
                Divider()
                Text(spent).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.ui(TextSize.row))
        .padding(Metrics.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // A limit used up tints its card red, so the agent that can't go on stands out among them. The card is a fill
        // with no stroke, so the state colours the fill itself.
        .background(
            RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous).fill(
                Color(nsColor: usedUp ? .fillTint(.systemRed) : .fillRest))
        )
        .opacity(row.stale ? 0.55 : 1)
        .accessibilityElement(children: .combine)
    }

    /// A limit's name and percent, then its line through the window (`LimitChart`) when its readings make one, or
    /// else its bar and when it runs out.
    private func limit(_ line: UsageView.Line, _ outlook: PlanOutlook) -> some View {
        let plot = LimitPlot.of(
            line, history: history[UsageLimitHistory.key(row.id, line.kind)] ?? [], outlook: outlook,
            readAt: row.readAt, now: now)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                Text(line.label)
                Spacer()
                Text(UsageView.percent(line.used)).monospacedDigit().foregroundStyle(
                    line.used >= 0.9 ? Color.textRed : line.used >= 0.7 ? .textOrange : .primary)
                if let plot, let points = LimitPlot.pace(line, now: now) {
                    Text(" · " + LimitPlot.paceText(points)).monospacedDigit()
                        .foregroundStyle(plot.fullBefore ? Color.textOrange : .secondary)
                }
            }
            if let plot {
                LimitChart(plot: plot, words: outlook.chartText(line, now: now))
            } else {
                UsageView.Bar(used: line.used, pace: pace ? line.pace(now: now) : nil, height: 4)
                let text = outlook.text(line, now: now)
                if !text.isEmpty {
                    Text(text).font(.ui(TextSize.caption)).foregroundStyle(outlook.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// What Claude Code's recent work cost at list prices, which ties the percentages to the work that used them.
    static func claudeSpent(_ app: AppModel) -> String? {
        guard let claude = app.latest(LimitsEvent.self)?.usage.claude.first else { return nil }
        let week = UsageReportView.dollars(claude.week.cost), today = UsageReportView.dollars(claude.today.cost)
        guard let block = claude.block else {
            return String(localized: "Last 7 days \(week) · today \(today), at API prices")
        }
        let inBlock = UsageReportView.dollars(block.cost)
        return String(localized: "Last 7 days \(week) · today \(today) · this 5-hour block \(inBlock), at API prices")
    }
}
