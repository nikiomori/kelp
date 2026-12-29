import Charts
import Core
import DesignKit
import KelpKit
import SwiftUI

/// The Usage tab's history chart: the span's cost or tokens per day (per month over the year), stacked by the split's
/// rows in their colours. A dashed line marks the average, a thin one each start of the plan week, and the day under
/// the pointer is broken down.
///
/// A view of its own, so that the pointer going from bar to bar draws only the chart again, and not the page with it.
struct UsageChart: View {
    let figures: UsageFigures
    let byCost: Bool, months: Bool
    /// The start of the span's first day (seconds since 1970).
    let since: Double
    /// When the page drew. It is new each time and so draws the chart again with the page: SwiftUI leaves a view alone
    /// while its inputs are the same, and what the chart reads by itself (the text size) isn't one of them.
    let now: Date
    let weekStart: Date?
    let amount: (Double) -> String
    /// The bar under the pointer, and the table's row under it.
    @Binding var day: Date?
    @Binding var lit: String?

    var body: some View {
        let bars = figures.bars, average = figures.average
        let unit: Calendar.Component = months ? .month : .day
        // Rounded here too: another period can be chosen while the pointer rests on the chart.
        let pointed = day.map { UsageSplit.bar(at: $0, months: months) }
        let span = span
        Chart {
            ForEach(bars, id: \.self) { bar in
                BarMark(x: .value("Day", bar.date, unit: unit), y: .value(byCost ? "Cost" : "Tokens", bar.value))
                    .foregroundStyle(by: .value("Part", figures.name(bar.key)))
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
                    .foregroundStyle(.secondary)   // named over the chart (`averageKey`), clear of the bars
            }
            if let pointed {
                RuleMark(x: .value("Day", pointed, unit: unit)).foregroundStyle(.clear)
                    .annotation(
                        position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
                    ) { breakdown(pointed, bars.filter { $0.date == pointed }) }
            }
        }
        .chartForegroundStyleScale(domain: figures.keys.map(figures.name), range: figures.keys.map(figures.color))
        .chartLegend(.hidden)   // the table under it is the key
        .chartXScale(domain: span)
        .chartXSelection(value: pointer)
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
        .frame(height: UsageReportView.chartHeight)
    }

    /// Where the pointer is, told as the bar it is on: a move within a bar changes nothing.
    var pointer: Binding<Date?> {
        Binding {
            day
        } set: { at in
            let bar = at.map { UsageSplit.bar(at: $0, months: months) }
            if day != bar { day = bar }
        }
    }

    /// A bar's part stands out when its day is under the pointer or its row is, and the rest step back.
    private func opacity(_ bar: UsageSplit.Bar, pointed: Date?) -> Double {
        if let lit {
            return bar.key == lit || (bar.key == UsageSplit.other && !figures.coloured.contains(lit)) ? 1 : 0.3
        }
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
                    Circle().fill(figures.color(bar.key)).frame(width: Metrics.legendDot, height: Metrics.legendDot)
                    Text(figures.name(bar.key)).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 16)
                    Text(amount(bar.value)).monospacedDigit()
                }
            }
            if bars.isEmpty { Text("No usage").foregroundStyle(.secondary) }
        }
        .font(.ui(TextSize.caption))
        .frame(minWidth: UsageReportView.keyNarrowest)
        .padding(Metrics.gapWide)
        .floatingCard()
    }

    /// The days of the span, from the first day to the end of today (of this month, over the year).
    private var span: ClosedRange<Date> {
        let start = Date(timeIntervalSince1970: since)
        let end = Calendar.current.dateInterval(of: months ? .month : .day, for: now)?.end ?? now
        return UsageSplit.bar(at: start, months: months)...max(start, end)
    }
}

extension UsageReportView {
    /// What the chart's dashed line is: a piece of it, and the average it stands at.
    @ViewBuilder func averageKey(_ average: Double) -> some View {
        if average > 0 {
            HStack(spacing: Metrics.gapTight) {
                Path { line in
                    line.move(to: .zero)
                    line.addLine(to: CGPoint(x: Metrics.iconSlot, y: 0))
                }
                .stroke(.secondary, style: StrokeStyle(lineWidth: Metrics.hairline, dash: Metrics.chartDash))
                .frame(width: Metrics.iconSlot, height: Metrics.hairline)
                Text("avg \(amount(average))").monospacedDigit()
            }
            .font(.ui(TextSize.caption)).foregroundStyle(.secondary).fixedSize()
        }
    }
}
