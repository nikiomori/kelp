// A plan limit's bar and the details popover under the usage foot.
import AppKit
import Core
import CoreUsage
import DesignKit
import KelpKit
import SwiftUI

extension UsageView {
    /// A bar for how full a limit is, which can't be mistaken for the "working" spinner. It turns orange from 70 % and
    /// red from 90 %. `pace` is how much of the window has gone. In the card it is a tick where an even pace would have
    /// the bar now, which sticks out of the bar on both sides, so it shows on the fill as well as on the track. In the
    /// foot (`shade`) the track is a shade lighter that far, and what is used past it is orange, so a limit running
    /// ahead of its time shows as a colour.
    struct Bar: View {
        static let barNarrowest: CGFloat = 48   // a bar, not a dot, when the text beside it is long
        let used: Double
        var pace: Double?
        var height: CGFloat = 3
        var shade = false
        var body: some View {
            GeometryReader { geometry in
                let width = geometry.size.width
                if shade { shaded(width) } else { ticked(width) }
            }
            .frame(minWidth: Self.barNarrowest, maxWidth: .infinity)
            .frame(height: height)
        }

        private func ticked(_ width: CGFloat) -> some View {
            MeterBar(share: used, tint: MeterBar.tint(used), height: height)
                // The tick is an overlay, so the taller tick doesn't make the bar thicker than one without it.
                // It sits on whole points, so it's one sharp line. Flattening the bar to cut a gap round the tick
                // lost the popover's vibrancy (the track went black).
                .overlay(alignment: .leading) {
                    if let pace {
                        Rectangle().fill(.primary).frame(width: 1, height: height + 4).offset(
                            x: (width * pace).rounded())
                    }
                }
        }

        /// The track, the time gone over it, and the fill, which turns orange where it runs past the time gone (red
        /// from 90 %, as the whole bar is then). One shape with a hard stop, because the grey fill is see-through.
        private func shaded(_ width: CGFloat) -> some View {
            let fill = max(height, width * min(1, max(0, used))), tint = MeterBar.tint(used)
            let past = Self.past(used: used, pace: pace, width: width, height: height)
            let over = MeterBar.tint(max(used, 0.7))
            return ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                if let pace { Capsule().fill(.tertiary).frame(width: max(height, width * min(1, pace))) }
                Capsule()
                    .fill(
                        LinearGradient(
                            stops: [.init(color: tint, location: past), .init(color: over, location: past)],
                            startPoint: .leading, endPoint: .trailing)
                    )
                    .frame(width: fill)
            }
            .animation(Motion.reduced ? nil : .easeOut(duration: Motion.base), value: used)
        }

        /// Returns where along the fill (0 to 1) it turns orange: at the time gone, when more than that is used, or 1,
        /// its end, when it isn't. The fill is never shorter than the bar is thick.
        nonisolated static func past(used: Double, pace: Double?, width: CGFloat, height: CGFloat) -> Double {
            guard let pace, used > pace, width > 0 else { return 1 }
            return width * pace / max(height, width * min(1, used))
        }
    }

    /// The card's last line, which does what a click on the row does and says its key.
    struct OpenUsage: View {
        let key: String?
        let open: () -> Void
        var body: some View {
            Button(action: open) {
                HStack(spacing: Metrics.gapWide) {
                    Text("Open Usage")
                    Spacer()
                    if let key { Text(key).font(.ui(TextSize.caption)).foregroundStyle(.secondary) }
                }
            }
            .buttonStyle(PointerButtonStyle(flush: true))
            .font(.ui(TextSize.row))
            .padding(.horizontal, Metrics.inset).padding(.vertical, Metrics.gap)
        }
    }

    struct Details: View {
        let row: Row
        let forecast: LimitForecast
        let pace: Bool
        /// The kinds of the limits that have a bar in the sidebar's foot.
        let bars: [String]
        /// Whether another agent stays in the foot if this one leaves it: then the eye on its last bar hides the agent.
        let others: Bool
        /// Shows or hides a limit's bar in the foot, or the agent on its last bar.
        let toggle: (Line) -> Void
        /// Each limit gets its own bar, so the one that's running out shows at a glance. The percentages are the one
        /// thing at size; the agent's name and when the numbers were read are a caption over them, and what every
        /// limit shares (when they reset, what the tick means) is one grey line under them.
        var body: some View {
            VStack(alignment: .leading, spacing: Metrics.gapWide + Metrics.lineGap * 2) {
                HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                    Text(row.fullName).font(.ui(TextSize.body, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: Metrics.gapWide)
                    if let read = Self.read(row) {
                        // Grey even when old: the dimmed row and its "~" say that already.
                        Text(read).font(.ui(TextSize.row)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                let shared = Self.sharedReset(row.lines)
                ForEach(row.lines, id: \.label) { line in limit(line, shared: shared != nil) }
                if let foot = Self.foot(row.lines, pace: pace) {
                    Text(foot).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if let spend = row.spend { spent(spend) }
                ForEach(Array(row.notes.enumerated()), id: \.offset) { index, note in
                    Text(note).foregroundStyle(index == 0 ? .primary : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.ui(TextSize.row))
            .frame(width: Metrics.popoverWidth - 2 * Metrics.inset, alignment: .leading)
            .padding(Metrics.inset)
        }

        /// What an agent without a limit spent: this month and today, each with its requests, then which free models
        /// took them.
        private func spent(_ spend: UsageGet.Spend) -> some View {
            VStack(alignment: .leading, spacing: Metrics.gap) {
                spentLine(String(localized: "This month"), spend.month, spend.requests)
                spentLine(String(localized: "Today"), spend.today, spend.requestsToday)
                if let free = Self.free(spend) {
                    Text(free).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        private func spentLine(_ title: String, _ dollars: Double, _ requests: Int) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                Text(title).font(.ui(TextSize.body))
                Spacer()
                Text("\(UsageView.money(dollars)) · \(requests) requests").monospacedDigit()
            }
        }

        /// "All on free models: OpenCode Zen 317, OpenRouter 12", or "On free models: …" when some cost money.
        nonisolated static func free(_ spend: UsageGet.Spend) -> String? {
            guard !spend.free.isEmpty else { return nil }
            let list = spend.free.map { "\($0.provider) \($0.requests)" }.joined(separator: ", ")
            return spend.free.reduce(0) { $0 + $1.requests } >= spend.requests
                ? String(localized: "All on free models: \(list)") : String(localized: "On free models: \(list)")
        }

        /// A limit: its name and its percentage at size, the bar with its tick, then what only it has to say.
        private func limit(_ line: Line, shared: Bool) -> some View {
            VStack(alignment: .leading, spacing: Metrics.gap) {
                HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                    Text(line.label).font(.ui(TextSize.body))
                    Spacer()
                    Text(UsageView.percent(line.used)).font(.ui(TextSize.heading)).monospacedDigit()
                        .foregroundStyle(row.stale ? .secondary : UsageView.textTint(line.used))
                    eye(line)
                }
                Bar(used: line.used, pace: pace ? line.pace() : nil)
                if !shared, let resets = line.resets {
                    Text("Resets \(resets)").foregroundStyle(.secondary).lineLimit(1)
                }
                if !row.stale,
                    let eta = forecast.warning(
                        LimitForecast.key(row.id, line.kind), resetAt: line.resetAt, window: line.window)
                {
                    Text("At this pace it’s full in \(LimitForecast.duration(eta)), before it resets.")
                        .foregroundStyle(Color.textOrange).fixedSize(horizontal: false, vertical: true)
                } else if !row.stale,
                    LimitForecast.unusedNearReset(percent: line.used * 100, resetAt: line.resetAt, window: line.window)
                {
                    Text("Over half left; what isn’t used by the reset is lost.").foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        /// "read 2m ago", "read just now", or, past half an hour, "read 3h ago · may be out of date".
        static func read(_ row: Row, now: Date = Date()) -> String? {
            guard let at = row.readAt else { return nil }
            let read =
                now.timeIntervalSince(at) < 60
                ? String(localized: "read just now") : String(localized: "read \(shortAgo(at)) ago")
            return row.stale ? read + " · " + String(localized: "may be out of date") : read
        }

        /// The reset time every limit has, when they all have the same one.
        static func sharedReset(_ lines: [Line]) -> String? {
            let resets = lines.map(\.resets)
            guard let first = resets.first ?? nil, resets.allSatisfy({ $0 == first }) else { return nil }
            return first
        }

        /// What the limits share, said once: "Both reset Tue 5:00 AM · the tick is an even pace, 33%". A reset they
        /// don't share is under each bar; a pace they don't share is only the tick.
        static func foot(_ lines: [Line], pace: Bool, now: Date = Date()) -> String? {
            var parts: [String] = []
            if let reset = sharedReset(lines) {
                parts.append(
                    lines.count == 1
                        ? String(localized: "Resets \(reset)")
                        : lines.count == 2
                            ? String(localized: "Both reset \(reset)") : String(localized: "All reset \(reset)"))
            }
            let evens = pace ? lines.compactMap { $0.pace(now: now) }.map(UsageView.percent) : []
            if let even = evens.first {
                parts.append(
                    Set(evens).count == 1 && evens.count == lines.count
                        ? String(localized: "the tick is an even pace, \(even)")
                        : String(localized: "the tick is an even pace"))
            }
            guard let line = parts.first.map({ _ in parts.joined(separator: " · ") }) else { return nil }
            return line.prefix(1).uppercased() + line.dropFirst()
        }

        /// The eye that shows or hides the limit's bar in the sidebar's foot: crossed out while it's hidden, with no
        /// plate. On the agent's last bar it hides the agent, as the foot's menu does; on the last agent's it can't
        /// (Hide Plan Limits hides the foot).
        private func eye(_ line: Line) -> some View {
            let on = bars.contains(line.kind)
            let last = on && bars.count == 1 && !others
            let verb = on ? String(localized: "Hide in Sidebar") : String(localized: "Show in Sidebar")
            return Button {
                toggle(line)
            } label: {
                Image(systemName: on ? "eye" : "eye.slash").font(.symbol(Metrics.iconTiny)).foregroundStyle(.secondary)
            }
            .buttonStyle(PointerButtonStyle())
            .help(verb)
            .accessibilityLabel(verb)
            .disabled(last)   // dimmed when it can't act
        }
    }
}
