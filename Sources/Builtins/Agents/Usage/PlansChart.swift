import Charts
import Core
import CoreUsage
import DesignKit
import SwiftUI

/// One limit on the Plans chart (`PlansChart`): the percent used through its window so far, where its pace leads, and
/// when it resets.
struct LimitSeries: Identifiable, Equatable {
    struct Point: Equatable {
        var at: Date, percent: Double
    }
    /// What a limit reads at a moment on the chart (`value(at:)`).
    enum Reading: Equatable {
        case percent(Double)
        case out   // used up, waiting for its reset
        case after   // in its next window, which nothing says anything about yet
        case unknown
    }
    /// `UsageLimitHistory.key` of the limit.
    let id: String
    let agent: String
    let line: UsageView.Line
    let outlook: PlanOutlook
    /// From the window's start (when nothing of it was used) through the kept readings to the one read now. Only that
    /// one when the window isn't known.
    var read: [Point]
    /// From the last reading to where the pace ends: its percent at the reset, or 100 before it. Empty when unknown.
    var ahead: [Point]
    /// While it is used up: from when it fills (or filled) to its reset.
    var out: ClosedRange<Date>?
    var start: Date?, reset: Date?

    var fullBefore: Bool { outlook.urgency == 1 }

    /// The line of `line`, one of `row`'s limits, from its kept readings (`usage.limitHistory`).
    static func of(
        _ row: UsageView.Row, line: UsageView.Line, outlook: PlanOutlook, history: [UsageLimitHistory.Point], now: Date
    ) -> LimitSeries {
        let agent = row.id, current = Point(at: min(row.readAt ?? now, now), percent: line.used * 100)
        let reset = line.resetAt.flatMap { $0 > now ? $0 : nil }
        let start = reset.flatMap { at in line.window.map { at.addingTimeInterval(-$0) } }
        var read = [current]
        if let start {
            let kept = history.map { Point(at: Date(timeIntervalSince1970: $0.at), percent: $0.percent) }
                .filter { $0.at >= start && $0.at < current.at }
            read = (kept.first?.at == start ? [] : [Point(at: start, percent: 0)]) + kept + [current]
        }
        var ahead: [Point] = [], out: ClosedRange<Date>?
        switch outlook {
        case .atReset(let percent): if let reset { ahead = [current, Point(at: reset, percent: percent)] }
        case .fullBefore(let at):
            ahead = [current, Point(at: at, percent: 100)]
            if let reset, reset > at { out = at...reset }
        case .usedUp(let back): if let back, back > current.at { out = current.at...back }
        case .unknown: break
        }
        return LimitSeries(
            id: UsageLimitHistory.key(agent, line.kind), agent: agent, line: line, outlook: outlook, read: read,
            ahead: ahead, out: out, start: start, reset: reset)
    }

    /// What the limit reads at `at`: along its readings, then along its pace, used up until its reset, and in its next
    /// window after that.
    func value(at time: Date) -> Reading {
        if let reset, time >= reset { return .after }
        if let out, out.contains(time) { return .out }
        let points = read + ahead.dropFirst()
        guard let first = points.first, let last = points.last, time >= first.at, time <= last.at else {
            return .unknown
        }
        for (left, right) in zip(points, points.dropFirst()) where time <= right.at {
            let span = right.at.timeIntervalSince(left.at)
            let share = span > 0 ? time.timeIntervalSince(left.at) / span : 1
            return .percent(left.percent + (right.percent - left.percent) * share)
        }
        return .percent(last.percent)
    }

    /// The span of the chart: from the start of the day the earliest window of the last week began, to the end of the
    /// day the last reset of the next week comes. A window that began before that, or resets after it, runs off the
    /// edge.
    static func domain(_ series: [LimitSeries], now: Date, calendar: Calendar = .current) -> ClosedRange<Date> {
        let week: TimeInterval = 7 * 86400
        let starts = series.compactMap(\.start), resets = series.compactMap(\.reset)
        let first =
            starts.filter { $0 >= now - week }.min() ?? max(starts.min() ?? now - 86400, now - week)
        let last = resets.filter { $0 <= now + week }.max() ?? min(resets.max() ?? now + 86400, now + week)
        let lower = calendar.startOfDay(for: first)
        let upper = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: last)) ?? last
        return lower...max(upper, lower.addingTimeInterval(86400))
    }

    /// `points` as a line within `domain`: what lies outside is cut away, ending where the line crosses the edge.
    static func clipped(_ points: [Point], to domain: ClosedRange<Date>) -> [Point] {
        var out: [Point] = []
        for (index, point) in points.enumerated() {
            let previous = index > 0 ? points[index - 1] : nil
            for edge in [domain.lowerBound, domain.upperBound] {
                if let previous, (previous.at < edge) != (point.at < edge), previous.at != edge, point.at != edge {
                    let share = edge.timeIntervalSince(previous.at) / point.at.timeIntervalSince(previous.at)
                    out.append(Point(at: edge, percent: previous.percent + (point.percent - previous.percent) * share))
                }
            }
            if domain.contains(point.at) { out.append(point) }
        }
        return out.sorted { $0.at < $1.at }
    }

    /// The words for a limit at the pointed moment, in the key's column, and their colour.
    func words(at time: Date) -> (text: String, color: Color) {
        switch value(at: time) {
        case .percent(let percent): ("\(Int(percent.rounded()))%", .primary)
        case .out: (String(localized: "100% · out"), .textOrange)
        case .after: (Self.next(line.window), .secondary)
        case .unknown: ("—", .secondary)
        }
    }

    /// The window after a reset, by its length: "new week", "new month".
    nonisolated static func next(_ window: TimeInterval?) -> String {
        guard let window else { return String(localized: "after the reset") }
        return window <= 86400
            ? String(localized: "new window")
            : window <= 8 * 86400 ? String(localized: "new week") : String(localized: "new month")
    }
}

extension PlanOutlook {
    /// The words in the key's "At this pace" column: "Full Sun 9:06 AM", "≈ 93% at reset", "Used up".
    func pace(now: Date = Date()) -> String {
        switch self {
        case .fullBefore(let at): String(localized: "Full \(ResetTime.shown(at, now: now))")
        case .atReset(let percent): String(localized: "≈ \(Int(percent.rounded()))% at reset")
        case .usedUp: String(localized: "Used up")
        case .unknown: "—"
        }
    }
}

/// Every limit on one time axis: a line through its readings, dotted where its pace leads (orange when it fills before
/// its reset), used up in orange along the top, and down to 0 at its reset, where its next window begins. The pointer
/// on it picks a moment (`PointedRule`), which the key under it reads out (`PlanKey`); a row of the key under the
/// pointer lights its line.
struct PlansChart: View {
    let series: [LimitSeries]
    let colors: [String: Color]
    let now: Date
    /// The moment the key reads out. It names the hour, so it is told of another hour and not of each move.
    @Binding var pointed: Date?
    @Binding var lit: String?
    /// Where the pointer is, which only the line over the chart follows. The chart is handed `$place` itself: a binding
    /// made of closures is read as it is made, in `body`, and each move would make the whole chart again.
    @State private var place: Date?

    var body: some View {
        let domain = LimitSeries.domain(series, now: now)
        Chart {
            RuleMark(x: .value("Time", now)).foregroundStyle(Color(nsColor: .tertiaryLabelColor))
                .annotation(position: .top, spacing: Metrics.gapTight) {
                    Text("now").font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                }
            ForEach(series) { limit in
                marks(limit, domain: domain)
            }
        }
        .chartXScale(domain: domain).chartYScale(domain: 0...100)
        .chartXSelection(value: $place)
        .chartOverlay { PointedRule(place: $place, pointed: $pointed, chart: $0) }
        .chartLegend(.hidden)
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0, 50, 100]) { value in
                AxisGridLine()
                AxisValueLabel { if let percent = value.as(Int.self) { Text(verbatim: "\(percent)%") } }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { value in
                AxisTick()
                AxisValueLabel(centered: true) {
                    if let day = value.as(Date.self) {
                        Text(day.formatted(.dateTime.weekday(.abbreviated).day()))
                            .foregroundStyle(Calendar.current.isDate(day, inSameDayAs: now) ? .primary : .secondary)
                    }
                }
            }
        }
        .frame(height: Metrics.plansChart)
        .padding(.top, Metrics.gapWide)   // room for "now" and the pointed moment's label above 100 %
        .accessibilityHidden(true)   // the key under it says each limit in words
    }

    @ChartContentBuilder
    private func marks(_ limit: LimitSeries, domain: ClosedRange<Date>) -> some ChartContent {
        let color = colors[limit.id] ?? .secondary, opacity = lit == nil || lit == limit.id ? 1 : Metrics.unlit
        let read = LimitSeries.clipped(limit.read, to: domain), ahead = LimitSeries.clipped(limit.ahead, to: domain)
        ForEach(read.indices, id: \.self) { index in
            LineMark(
                x: .value("Time", read[index].at), y: .value("Percent", read[index].percent),
                series: .value("Line", limit.id + "|read"))
        }
        .foregroundStyle(color).lineStyle(StrokeStyle(lineWidth: Metrics.strokeBold)).opacity(opacity)
        ForEach(ahead.indices, id: \.self) { index in
            LineMark(
                x: .value("Time", ahead[index].at), y: .value("Percent", ahead[index].percent),
                series: .value("Line", limit.id + "|ahead"))
        }
        .foregroundStyle(limit.fullBefore ? Color.needsYou : color)
        .lineStyle(StrokeStyle(lineWidth: Metrics.strokeBold, lineCap: .round, dash: Metrics.chartDot)).opacity(opacity)
        if let out = limit.out, out.upperBound > domain.lowerBound, out.lowerBound < domain.upperBound {
            RuleMark(
                xStart: .value("Time", max(out.lowerBound, domain.lowerBound)),
                xEnd: .value("Time", min(out.upperBound, domain.upperBound)), y: .value("Percent", 100)
            )
            .foregroundStyle(Color.needsYou).lineStyle(StrokeStyle(lineWidth: Metrics.meter, lineCap: .round))
            .opacity(opacity)
            .annotation(position: .bottom, alignment: .trailing, spacing: Metrics.gapTight) {
                Text("out until \(ResetTime.shown(out.upperBound, now: now))").font(.ui(TextSize.caption))
                    .foregroundStyle(Color.textOrange)
            }
        }
        if let reset = limit.reset, domain.contains(reset) {
            RuleMark(
                x: .value("Time", reset),
                yStart: .value("Percent", limit.out == nil ? limit.ahead.last?.percent ?? 0 : 100),
                yEnd: .value("Percent", 0)
            )
            .foregroundStyle(color).lineStyle(StrokeStyle(lineWidth: Metrics.underline, dash: Metrics.dash))
            .opacity(opacity)
            PointMark(x: .value("Time", reset), y: .value("Percent", 0))
                .symbol {
                    Circle().strokeBorder(color, lineWidth: Metrics.underline).frame(
                        width: Metrics.dotState, height: Metrics.dotState)
                }
                .opacity(opacity)
        }
        if let last = limit.read.last, domain.contains(last.at) {
            PointMark(x: .value("Time", last.at), y: .value("Percent", last.percent))
                .foregroundStyle(color).symbolSize(Metrics.chartPoint).opacity(opacity)
        }
        if limit.fullBefore, let full = limit.ahead.last, domain.contains(full.at) {
            PointMark(x: .value("Time", full.at), y: .value("Percent", 100))
                .foregroundStyle(Color.needsYou).symbolSize(Metrics.chartPoint).opacity(opacity)
        }
        // A window that goes on past the chart says where it ends.
        if let end = limit.ahead.last, end.at > domain.upperBound, let edge = ahead.last {
            PointMark(x: .value("Time", edge.at), y: .value("Percent", edge.percent)).opacity(0)
                .annotation(position: .topLeading, spacing: Metrics.lineGap) {
                    Text(verbatim: "→ \(end.at.formatted(.dateTime.month(.abbreviated).day()))").font(
                        .ui(TextSize.caption)
                    )
                    .foregroundStyle(color)
                }
        }
    }

    /// The pointed moment, as the key's column names it: "Sun 20, 9 AM".
    static func moment(_ date: Date) -> String { date.formatted(.dateTime.weekday(.abbreviated).day().hour()) }

    /// Tells the key where the pointer is, when that is another hour than the one it reads out.
    static func tell(_ pointed: Binding<Date?>, _ place: Date?) {
        if place.map(moment) != pointed.wrappedValue.map(moment) { pointed.wrappedValue = place }
    }
}

/// The line at the moment under the pointer and that moment's name above it. It is drawn over the chart, because a mark
/// that moves makes the whole chart again, with every limit's readings.
private struct PointedRule: View {
    @Binding var place: Date?
    @Binding var pointed: Date?
    let chart: ChartProxy

    var body: some View {
        GeometryReader { area in
            if let place, let at = chart.position(forX: place), let frame = chart.plotFrame {
                let plot = area[frame], x = plot.minX + at, width = area.size.width
                Path { line in
                    line.move(to: CGPoint(x: x, y: plot.minY))
                    line.addLine(to: CGPoint(x: x, y: plot.maxY))
                }
                // The colour `.secondary` gives a chart's mark, which is a shade of the accent.
                .stroke(
                    Color.accentColor.secondary, style: StrokeStyle(lineWidth: Metrics.hairline, dash: Metrics.dash)
                )
                .overlay(alignment: .topLeading) {
                    Text(PlansChart.moment(place)).font(.ui(TextSize.caption, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, Metrics.gap)
                        .background(Capsule().fill(Color(nsColor: .fillSelected)))
                        .fixedSize()
                        // In the line's middle, and at the chart's ends inside it.
                        .alignmentGuide(.leading) { -min(max(x - $0.width / 2, 0), width - $0.width) }
                        .alignmentGuide(.top) { $0.height + Metrics.gapTight - plot.minY }
                }
            }
        }
        .allowsHitTesting(false)   // the chart under it follows the pointer
        .onChange(of: place) { PlansChart.tell($pointed, place) }
    }
}
