// A plan limit's bar and the details popover under the usage foot.
import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

extension UsageView {
    /// A bar for how full a limit is, which can't be mistaken for the "working" spinner. It turns orange from 70 % and
    /// red from 90 %. `pace` adds a tick where an even pace would have the bar now. The tick sticks out of the bar on
    /// both sides, so it shows on the fill as well as on the track.
    struct Bar: View {
        private static let barNarrowest: CGFloat = 48   // a bar, not a dot, when the text beside it is long
        let used: Double
        var pace: Double?
        var height: CGFloat = 3
        var body: some View {
            GeometryReader { geometry in
                let width = geometry.size.width
                MeterBar(share: used, tint: UsageView.tint(used), height: height)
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
            .frame(minWidth: Self.barNarrowest, maxWidth: .infinity)
            .frame(height: height)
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
        /// Each limit gets its own bar, so the one that's running out shows at a glance.
        var body: some View {
            VStack(alignment: .leading, spacing: Metrics.gapWide) {
                VStack(alignment: .leading, spacing: Metrics.lineGap) {
                    Text(row.fullName).font(.ui(TextSize.heading, weight: .semibold))   // a popover's headline
                    if let at = row.readAt {
                        Text(
                            row.stale
                                ? String(localized: "Read \(shortAgo(at)) ago; not since, so these may be out of date.")
                                : Date().timeIntervalSince(at) < 60
                                    ? String(localized: "Read just now") : String(localized: "Read \(shortAgo(at)) ago")
                        )
                        // Grey even when old: the dimmed row and its "~" say that already.
                        .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                ForEach(row.lines, id: \.label) { line in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(line.label).foregroundStyle(.secondary)
                            Spacer()
                            Text(UsageView.percent(line.used)).monospacedDigit().fontWeight(.semibold).foregroundStyle(
                                UsageView.textTint(line.used))
                            eye(line)
                        }
                        let even = pace ? line.pace() : nil
                        Bar(used: line.used, pace: even)
                        // One line with the reset time at the left and the tick's value at the right, because as one
                        // sentence it wrapped.
                        if line.resets != nil || even != nil {
                            HStack {
                                if let resets = line.resets { Text("Resets \(resets)").lineLimit(1) }
                                Spacer(minLength: Metrics.gapWide)
                                if let even {
                                    Text("Even pace \(UsageView.percent(even))").fixedSize().monospacedDigit()
                                }
                            }
                            .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                        }
                        if !row.stale,
                            let eta = forecast.warning(
                                LimitForecast.key(row.id, line.kind), resetAt: line.resetAt, window: line.window)
                        {
                            Text("At this pace it’s full in \(LimitForecast.duration(eta)), before it resets.").font(
                                .ui(TextSize.caption)
                            ).foregroundStyle(Color.textOrange)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if !row.stale,
                            LimitForecast.unusedNearReset(
                                percent: line.used * 100, resetAt: line.resetAt, window: line.window)
                        {
                            Text("Over half left; what isn’t used by the reset is lost.").font(.ui(TextSize.caption))
                                .foregroundStyle(
                                    .secondary
                                )
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .font(.ui(TextSize.row))
            .frame(width: Metrics.popoverWidth - 2 * Metrics.inset, alignment: .leading)
            .padding(Metrics.inset)
        }

        /// The eye that shows or hides the limit's bar in the sidebar's foot, struck through while hidden. On the
        /// agent's last bar it hides the agent, as the foot's menu does; on the last agent's it can't (Hide Plan Limits
        /// hides the foot).
        private func eye(_ line: Line) -> some View {
            let on = bars.contains(line.kind)
            let last = on && bars.count == 1 && !others
            let verb = on ? String(localized: "Hide in Sidebar") : String(localized: "Show in Sidebar")
            return Button {
                toggle(line)
            } label: {
                // Dimmed when it can't act: drawn .primary it looked live and swallowed the click.
                Image(systemName: on ? "eye" : "eye.slash").font(.symbol())
                    .foregroundStyle(last ? .tertiary : on ? .primary : .secondary)
            }
            .buttonStyle(PointerButtonStyle())
            .disabled(last)
            .help(verb).accessibilityLabel(verb)
            .padding(.vertical, -4)   // the row keeps the text's height
        }
    }
}
