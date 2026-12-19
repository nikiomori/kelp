// An agent's line in the limits foot, and the grey line the agents with nothing used share.
import Core
import DesignKit
import KelpKit
import SwiftUI

extension UsageView {
    /// An agent's row, on one line: its icon and name, the window of its fullest limit, a bar for each of `bars`
    /// stacked in a column as wide in every row, so the bars line up, and the fullest one's percent. The name gives
    /// way first in a narrow sidebar. A row of spend (OpenCode) has its money in the percent's place and no bar.
    func agentRow(_ row: Row, bars: [Line], age: Bool, resets: Bool, pace: Bool) -> some View {
        let top = bars.max { $0.used < $1.used }
        return HStack(spacing: Metrics.gap) {
            // The agent's icon beside the name, in colour, as in the sidebar's rows above, and spaced as there.
            if let icon = app.catalog.icon(row.id) {
                Image(nsImage: icon).frame(width: Metrics.appIcon, height: Metrics.appIcon)
            }
            Text(row.name).lineLimit(1)
            Spacer(minLength: 0)
            if let time = Self.time(row, bars, age: age, resets: resets) {
                Text(time).fixedSize().monospacedDigit().foregroundStyle(.secondary)
            }
            Text(LimitBars.tag(top?.kind ?? "month")).font(.ui(TextSize.micro)).fixedSize().foregroundStyle(.secondary)
            // The shortest window's bar on top, as in the card.
            VStack(spacing: Metrics.lineGap) {
                ForEach(bars, id: \.kind) {
                    Bar(used: $0.used, pace: pace ? $0.pace() : nil, height: Metrics.meterThin, shade: true)
                }
            }
            .frame(width: Bar.barNarrowest)
            figure(top.map { (row.stale ? "~" : "") + Self.percent($0.used) } ?? row.spend.map { Self.money($0.month) })
                .foregroundStyle(top.map { Self.textTint($0.used) } ?? .primary)
                .contentTransition(.numericText(value: top?.used ?? 0))   // rolls as the counts do
                .animation(Motion.reduced ? nil : .easeOut(duration: Motion.base), value: top?.used)
        }
    }

    /// The figure at a row's end, as wide as "100%" at least, so the bars end in one column.
    private func figure(_ text: String?) -> some View {
        ZStack(alignment: .trailing) {
            Text(verbatim: "100%").hidden()
            Text(text ?? "").monospacedDigit()
        }
        .fixedSize()
    }

    /// An agent with nothing used, in the foot's shared grey line: "OpenCode $0", "OpenRouter 0/50".
    func idleItem(_ row: Row) -> some View {
        HStack(spacing: Metrics.gapTight) {
            if let icon = app.catalog.icon(row.id) {
                Image(nsImage: icon).frame(width: Metrics.appIcon, height: Metrics.appIcon)
            }
            Text(verbatim: "\(row.name) \(Self.nothing(row))").lineLimit(1)
        }
        .font(.ui(TextSize.micro))
        .foregroundStyle(.secondary)
    }

    /// What an agent with nothing used says beside its name: "$0", or its count against the day, "0/50".
    nonisolated static func nothing(_ row: Row) -> String {
        row.lines.isEmpty
            ? 0.formatted(.currency(code: "USD").precision(.fractionLength(0))) : row.free ?? percent(0)
    }

    /// Whether the agent has nothing used: no money spent this month, or none of a limit it still shows (OpenRouter's
    /// free day at 0). Such agents share the foot's last line, and the first request or cent gives one its row again.
    nonisolated static func idle(_ row: Row) -> Bool {
        if row.lines.isEmpty { return row.spend?.month == 0 }
        return row.lines.allSatisfy { $0.used == 0 }
    }

    /// The time beside the window: how old an old reading is, which it says in place of a reset it can no longer
    /// vouch for (the row is dimmed and its share marked "~"), or else when the first of `bars` resets within 12 hours.
    static func time(_ row: Row, _ bars: [Line], age: Bool, resets: Bool, now: Date = Date()) -> String? {
        if age, row.stale, let read = row.readAt { return String(localized: "\(shortAgo(read)) ago") }
        return resets ? bars.lazy.compactMap { $0.soon(now: now) }.first : nil
    }
}
