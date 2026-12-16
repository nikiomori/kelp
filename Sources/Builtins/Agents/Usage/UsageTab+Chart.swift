import Charts
import Core
import DesignKit
import KelpKit
import SwiftUI

// The Usage tab's history chart: the span's days (or months) stacked by the split's rows.
extension UsageReportView {
    /// The span's cost or tokens per day (per month over the year), stacked by the split's rows in their colours. A
    /// dashed line marks the average, a thin one each start of the plan week, and the day under the pointer is broken
    /// down.
    func chart(_ usage: UsageAgents.Result) -> some View {
        let bars = self.bars(usage), keys = Array(Set(bars.map(\.key))).sorted { order($0) < order($1) }
        let buckets = months ? 12 : max(1, range)
        let average = bars.reduce(0) { $0 + $1.value } / Double(buckets)
        let unit: Calendar.Component = months ? .month : .day
        let pointed = day.flatMap { Calendar.current.dateInterval(of: unit, for: $0)?.start }
        let span = span(usage)
        return Chart {
            ForEach(bars, id: \.self) { bar in
                BarMark(x: .value("Day", bar.date, unit: unit), y: .value(byCost ? "Cost" : "Tokens", bar.value))
                    .foregroundStyle(by: .value("Part", name(bar.key)))
                    .opacity(opacity(bar, pointed: pointed))
            }
            if !months, let start = weekStart {
                ForEach(Array(UsageSplit.weekMarks(start, in: span).enumerated()), id: \.offset) { index, mark in
                    RuleMark(x: .value("Day", mark))
                        .foregroundStyle(Color(nsColor: .tertiaryLabelColor))
                        .lineStyle(StrokeStyle(lineWidth: Metrics.hairline, dash: Metrics.dash))
                        .annotation(position: .top, alignment: .leading, spacing: Metrics.lineGap) {
                            (index == 0 ? Text("week resets") : Text("week")).font(.ui(TextSize.caption))
                                .foregroundStyle(.secondary)
                        }
                }
            }
            if average > 0 {
                RuleMark(y: .value("Average", average))
                    .lineStyle(StrokeStyle(lineWidth: Metrics.hairline, dash: Metrics.chartDash))
                    .foregroundStyle(.secondary)
                    .annotation(position: .top, alignment: .leading) {
                        Text("avg \(amount(average))").font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                    }
            }
            if let pointed {
                RuleMark(x: .value("Day", pointed, unit: unit)).foregroundStyle(.clear)
                    .annotation(
                        position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
                    ) { breakdown(pointed, bars.filter { $0.date == pointed }) }
            }
        }
        .chartForegroundStyleScale(domain: keys.map(name), range: keys.map(color))
        .chartLegend(.hidden)   // the table under it is the key
        .chartXScale(domain: span)
        .chartXSelection(value: $day)
        .chartYAxis {
            AxisMarks { axisValue in
                AxisGridLine()
                AxisValueLabel {
                    if let amount = axisValue.as(Double.self) { Text(amount == 0 ? "0" : self.amount(amount)) }
                }
            }
        }
        .chartXAxis {
            if months {
                AxisMarks(values: .stride(by: .month)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated), centered: true)
                }
            } else {
                AxisMarks()
            }
        }
        .frame(height: Self.chartHeight)
    }

    /// A bar's part stands out when its day is under the pointer or its row is, and the rest step back.
    private func opacity(_ bar: UsageSplit.Bar, pointed: Date?) -> Double {
        if let lit { return bar.key == lit || (bar.key == UsageSplit.other && !colouredIds.contains(lit)) ? 1 : 0.3 }
        return pointed == nil || pointed == bar.date ? 1 : 0.7
    }

    /// A day's figures by part, over the chart while the pointer is on it.
    private func breakdown(_ day: Date, _ bars: [UsageSplit.Bar]) -> some View {
        let total = bars.reduce(0) { $0 + $1.value }
        return VStack(alignment: .leading, spacing: Metrics.lineGap) {
            let when = day.formatted(
                months ? .dateTime.month(.wide).year() : .dateTime.weekday(.wide).month(.abbreviated).day())
            Text("\(when) · \(amount(total))")
                .fontWeight(.semibold).monospacedDigit()
            ForEach(bars.sorted { $0.value > $1.value }, id: \.self) { bar in
                HStack(spacing: Metrics.gap) {
                    Circle().fill(color(bar.key)).frame(width: Metrics.legendDot, height: Metrics.legendDot)
                    Text(name(bar.key)).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 16)
                    Text(amount(bar.value)).monospacedDigit()
                }
            }
            if bars.isEmpty { Text("No usage").foregroundStyle(.secondary) }
        }
        .font(.ui(TextSize.caption))
        .frame(minWidth: Self.keyNarrowest)
        .padding(Metrics.gapWide)
        .floatingCard()
    }

    /// The days of the span, from the first day to the end of today (of this month, over the year).
    func span(_ usage: UsageAgents.Result) -> ClosedRange<Date> {
        let cal = Calendar.current, start = cal.startOfDay(for: Date(timeIntervalSince1970: usage.since))
        let unit: Calendar.Component = months ? .month : .day
        let end = cal.dateInterval(of: unit, for: Date())?.end ?? Date()
        return (months ? cal.dateInterval(of: .month, for: start)?.start ?? start : start)...max(start, end)
    }

    /// When the plan week of the agent the page is about began (the chosen agent's, else Claude's, else the first
    /// with one), for the chart's week lines.
    private var weekStart: Date? {
        let weeks = self.weeks
        return (selected.flatMap { weeks[$0] } ?? weeks[Session.claudeAgent] ?? weeks.values.min())
            .map { Date(timeIntervalSince1970: $0) }
    }
}
