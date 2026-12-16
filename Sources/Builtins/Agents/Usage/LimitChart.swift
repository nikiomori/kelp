import Charts
import Core
import DesignKit
import SwiftUI

/// A limit's line through its window, as its plan card draws it: the percent used at each reading so far, the even
/// pace from 0 to 100 % over the window, and where the limit's pace ends (`PlanOutlook`).
struct LimitPlot: Equatable {
    struct Point: Equatable {
        var at: Date, percent: Double
    }
    /// The window: from its start to its reset.
    var start: Date, reset: Date
    /// The readings in the window, oldest first; the last is the limit as the card shows it.
    var used: [Point]
    var now: Date
    /// Where the pace ends: at the reset, or at 100 % before it.
    var ahead: Point?
    /// True when the pace fills the limit before it resets.
    var fullBefore: Bool

    /// Returns the plot of `line` from its kept readings (`usage.limitHistory`), or nil when its window isn't known or
    /// fewer than two readings fall in it; the card then shows its bar.
    static func of(
        _ line: UsageView.Line, history: [UsageLimitHistory.Point], outlook: PlanOutlook, readAt: Date?, now: Date
    ) -> LimitPlot? {
        guard let reset = line.resetAt, let window = line.window, window > 0, reset > now else { return nil }
        let start = reset.addingTimeInterval(-window)
        guard start <= now else { return nil }
        var used = history.map { Point(at: Date(timeIntervalSince1970: $0.at), percent: $0.percent) }
            .filter { $0.at >= start && $0.at <= now }
        let current = Point(at: min(max(readAt ?? now, start), now), percent: line.used * 100)
        if current.at > used.last?.at ?? .distantPast { used.append(current) }
        guard used.count >= 2 else { return nil }
        let ahead: Point? =
            switch outlook {
            case .atReset(let percent): Point(at: reset, percent: percent)
            case .fullBefore(let at): Point(at: at, percent: 100)
            default: nil
            }
        return LimitPlot(
            start: start, reset: reset, used: used, now: now, ahead: ahead, fullBefore: outlook.urgency == 1)
    }

    /// How far now is through the window, from 0 to 1.
    var nowShare: Double { now.timeIntervalSince(start) / reset.timeIntervalSince(start) }

    /// Returns how far the limit is ahead of an even pace, in points: the percent used less the share of the window
    /// gone. Nil when the window isn't known.
    static func pace(_ line: UsageView.Line, now: Date) -> Int? {
        line.pace(now: now).map { Int(((line.used - $0) * 100).rounded()) }
    }

    /// "pace +11%", "pace −14%", "pace 0%".
    static func paceText(_ points: Int) -> String {
        let sign = points > 0 ? "+" : points < 0 ? "−" : ""
        return String(localized: "pace \(sign + String(abs(points)))%")
    }
}

extension PlanOutlook {
    /// Returns the words at the right under a limit's chart, which draws the pace itself: "About 77% at reset · Fri
    /// 19:11", "Full around Thu 02:00".
    func chartText(_ line: UsageView.Line, now: Date = Date()) -> String {
        switch self {
        case .fullBefore(let at): return String(localized: "Full around \(ResetTime.shown(at, now: now))")
        case .atReset(let percent):
            let about = String(localized: "About \(Int(percent.rounded()))% at reset")
            return line.resets.map { "\(about) · \($0)" } ?? about
        default: return text(line, now: now)
        }
    }
}

/// The chart of a `LimitPlot`, with its words under it: when the window began, "now" under the now line, and where
/// the pace ends.
struct LimitChart: View {
    let plot: LimitPlot
    let words: String

    var body: some View {
        let aheadColor = plot.fullBefore ? Color.textOrange : .secondary
        VStack(alignment: .leading, spacing: Metrics.gapTight) {
            Chart {
                RuleMark(y: .value("Percent", 100))
                    .foregroundStyle(
                        plot.fullBefore ? Color(nsColor: .fillTint(.systemOrange)) : Color(nsColor: .fillRest))
                RuleMark(y: .value("Percent", 0)).foregroundStyle(Color(nsColor: .separatorColor))
                ForEach([plot.start, plot.reset], id: \.self) { at in
                    LineMark(
                        x: .value("Time", at), y: .value("Percent", at == plot.start ? 0 : 100),
                        series: .value("Line", "even"))
                }
                .foregroundStyle(.secondary).lineStyle(
                    StrokeStyle(lineWidth: Metrics.hairline, dash: Metrics.chartDash))
                ForEach(plot.used.indices, id: \.self) { index in
                    LineMark(
                        x: .value("Time", plot.used[index].at), y: .value("Percent", plot.used[index].percent),
                        series: .value("Line", "used"))
                }
                .foregroundStyle(Color(nsColor: .labelColor)).lineStyle(StrokeStyle(lineWidth: Metrics.stroke))
                if let ahead = plot.ahead, let last = plot.used.last {
                    ForEach([last, ahead], id: \.at) { point in
                        LineMark(
                            x: .value("Time", point.at), y: .value("Percent", point.percent),
                            series: .value("Line", "ahead"))
                    }
                    .foregroundStyle(aheadColor).lineStyle(
                        StrokeStyle(lineWidth: Metrics.stroke, dash: Metrics.chartDot))
                }
                RuleMark(x: .value("Time", plot.now)).foregroundStyle(Color(nsColor: .separatorColor))
                if let last = plot.used.last {
                    PointMark(x: .value("Time", last.at), y: .value("Percent", last.percent))
                        .foregroundStyle(Color(nsColor: .labelColor)).symbolSize(Metrics.chartPoint)
                }
                if plot.fullBefore, let full = plot.ahead {
                    PointMark(x: .value("Time", full.at), y: .value("Percent", full.percent))
                        .foregroundStyle(Color.textOrange).symbolSize(Metrics.chartPoint)
                }
            }
            .chartXScale(domain: plot.start...plot.reset).chartYScale(domain: 0...100)
            .chartXAxis(.hidden).chartYAxis(.hidden).chartLegend(.hidden)
            .frame(height: Metrics.limitChart)
            .accessibilityHidden(true)   // the words under it and the percent beside the name say the same
            ChartWords(now: plot.nowShare) {
                Text(Self.started(plot.start, reset: plot.reset)).lineLimit(1)
                Text("now").lineLimit(1)
                Text(words).foregroundStyle(plot.fullBefore ? Color.textOrange : .secondary).multilineTextAlignment(
                    .trailing)
            }
            .font(.ui(TextSize.caption)).foregroundStyle(.secondary).monospacedDigit()
            .clipped()   // "now" steps out of sight when it would touch the words beside it
        }
    }

    /// When the window began: the time for a window within a day, else the weekday, day and time.
    static func started(_ start: Date, reset: Date) -> String {
        reset.timeIntervalSince(start) <= 86400
            ? start.formatted(date: .omitted, time: .shortened)
            : start.formatted(.dateTime.weekday(.abbreviated).day().hour().minute())
    }
}

/// Lays out the words under a limit's chart: the first at the left, the last at the right, and the middle one ("now")
/// centred under `now` (a share of the width). The middle one is set out of the bounds when it would come within a gap
/// of either, so the caller clips it away.
private struct ChartWords: Layout {
    let now: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        guard subviews.count == 3 else { return CGSize(width: width, height: 0) }
        let first = subviews[0].sizeThatFits(.unspecified)
        let last = subviews[2].sizeThatFits(
            ProposedViewSize(width: max(0, width - first.width - Metrics.gapWide), height: nil))
        return CGSize(width: width, height: max(first.height, last.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let first = subviews[0].sizeThatFits(.unspecified), middle = subviews[1].sizeThatFits(.unspecified)
        let last = subviews[2].sizeThatFits(
            ProposedViewSize(width: max(0, bounds.width - first.width - Metrics.gapWide), height: nil))
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(first))
        subviews[2].place(
            at: CGPoint(x: bounds.maxX, y: bounds.minY), anchor: .topTrailing, proposal: ProposedViewSize(last))
        let x = bounds.minX + bounds.width * now - middle.width / 2
        let fits =
            x >= bounds.minX + first.width + Metrics.gapWide
            && x + middle.width <= bounds.maxX - last.width - Metrics.gapWide
        subviews[1].place(
            at: CGPoint(x: fits ? x : bounds.maxX + middle.width, y: bounds.minY), proposal: ProposedViewSize(middle))
    }
}
