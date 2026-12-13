import AppKit
import Charts
import Core
import DesignKit
import KelpKit
import SwiftUI

/// A connected server: the meters over the processes, and Kelp's side of it on the right.
struct ServerDetail: View {
    let app: AppModel, host: String, stats: HostStats
    /// The last hour's readings, oldest first.
    let history: [HostStats.Sample]

    /// The side column's width: it gives way to the processes down to `least`, and under that goes below them.
    private static let side: ClosedRange<CGFloat> = 240...340
    /// Between things side by side with no line or plate to part them: two readings, the processes and the column.
    private static let gap = 2 * Metrics.blockGap

    var body: some View {
        GeometryReader { geometry in
            // When the view is too narrow for the table (it needs `ProcessTable.least`) and the side column, the
            // column goes under the processes, and the readings stand two by two.
            let beside = geometry.size.width - 2 * Metrics.pageInset - ProcessTable.least - Self.gap
            let wide = beside >= Self.side.lowerBound
            VStack(alignment: .leading, spacing: Metrics.blockGap) {
                meters(across: wide ? nil : 2)
                if wide {
                    HStack(alignment: .top, spacing: Self.gap) {
                        ServerProcesses(app: app, stats: stats).frame(maxWidth: .infinity)
                        side.frame(width: min(beside, Self.side.upperBound))
                    }
                } else {
                    ServerProcesses(app: app, stats: stats)
                    side.frame(maxHeight: geometry.size.height * 0.3)
                }
            }
            .padding(.horizontal, Metrics.pageInset).padding(.vertical, Metrics.pageTop)
        }
    }

    /// Its rows are inset as a panel's are; on the page they start and end where the page does.
    private var side: some View {
        ServerSide(app: app, host: host, stats: stats).padding(.horizontal, -Metrics.inset)
    }

    /// The readings on the page itself, `across` in a row, or all of them in one.
    private func meters(across: Int?) -> some View {
        let column = GridItem(.flexible(), spacing: Self.gap, alignment: .top)
        let count = across ?? (stats.network == nil ? 3 : 4)
        return LazyVGrid(columns: Array(repeating: column, count: count), spacing: Metrics.blockGap) {
            Meter(
                label: "CPU", value: stats.cpu.map { "\(Int($0.rounded()))%" } ?? "–", detail: load,
                share: stats.cpu.map { $0 / 100 }, trend: trend(\.cpu), foot: cpuFoot)
            Meter(
                label: "Memory",
                value: stats.memory.map { ServerReading.amount($0, like: stats.memoryTotal ?? $0) } ?? "–",
                detail: of(stats.memory, stats.memoryTotal), share: share(stats.memory, stats.memoryTotal),
                trend: trend(\.memory), foot: swap.text, footStrained: swap.strained)
            Meter(
                label: "Disk /",
                value: stats.disk.map { ServerReading.amount($0, like: stats.diskTotal ?? $0) } ?? "–",
                detail: of(stats.disk, stats.diskTotal), share: share(stats.disk, stats.diskTotal),
                foot: ServerReading.free(stats).map { String(localized: "\($0) free") })
            if let network = stats.network {
                Meter(
                    label: "Network", value: ServerReading.rate(network.received),
                    detail: ServerReading.rate(network.sent), share: nil, trend: traffic,
                    foot: network.interface, arrows: true)
            }
        }
    }

    private var load: String {
        ServerReading.load(stats, separator: " · ").map { String(localized: "load \($0)") } ?? ""
    }
    /// Where the time went. The cores the load is shared by are in the bar.
    private var cpuFoot: String? {
        let parts = [
            stats.iowait.map { String(localized: "iowait \(ServerReading.percent($0))") },
            stats.steal.map { String(localized: "steal \(ServerReading.percent($0))") }
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    private var swap: (text: String?, strained: Bool) {
        guard let used = stats.swap, let total = stats.swapTotal else { return (nil, false) }
        guard total > 0, let percent = HostStats.percent(used, total) else {
            return (String(localized: "No swap"), false)
        }
        return (
            String(localized: "Swap \(ServerReading.amount(used, like: total)) of \(bytes(total)) · \(percent)%"),
            ServerReading.strained(Double(percent) / 100)
        )
    }

    private func trend(_ value: KeyPath<HostStats.Sample, Double?>) -> [Trend.Point] {
        history.compactMap { sample in sample[keyPath: value].map { Trend.Point(at: sample.at, value: $0) } }
    }
    /// Traffic in and out together, scaled against the hour's busiest moment.
    private var traffic: [Trend.Point] {
        let points = history.compactMap { s in s.received.map { Trend.Point(at: s.at, value: $0 + (s.sent ?? 0)) } }
        let top = max(1, points.map(\.value).max() ?? 1)
        return points.map { Trend.Point(at: $0.at, value: $0.value / top) }
    }

    private func share(_ used: Int?, _ total: Int?) -> Double? {
        HostStats.percent(used, total).map { Double($0) / 100 }
    }
    private func of(_ used: Int?, _ total: Int?) -> String {
        guard let total, let percent = HostStats.percent(used, total) else { return String(localized: "Linux only") }
        return String(localized: "of \(bytes(total)) · \(percent)%")
    }
}

/// One reading: the number, what it's out of, the last hour (or a bar for disk, where history says
/// little), and a line under it.
private struct Meter: View {
    let label: LocalizedStringKey, value: String, detail: String
    let share: Double?
    var trend: [Trend.Point]?
    var foot: String?
    var footStrained = false
    /// Network's: the number is what came in and the detail what went out, each after its arrow symbol.
    var arrows = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if trend != nil {
                    Text("1 h").font(.ui(TextSize.caption)).foregroundStyle(.secondary).help(
                        String(localized: "The line is the last hour"))
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: Metrics.gap) {
                if arrows { arrow("arrow.down", Metrics.iconLarge, said: String(localized: "Received")) }
                Text(value).font(.ui(TextSize.title, weight: .semibold).monospacedDigit()).lineLimit(1).fixedSize()
                    .foregroundStyle(ServerReading.strained(share ?? 0) ? ServerReading.strainedColor : .primary)
                if arrows { arrow("arrow.up", Metrics.iconSmall, said: String(localized: "Sent")) }
                Text(detail).font(.ui(TextSize.caption).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
            Group {
                if let trend, trend.count > 1 {
                    Trend(points: trend, strained: ServerReading.strained(share ?? 0))
                } else if let share {
                    MeterBar(share: share, tint: MeterBar.tint(share)).padding(.top, Metrics.gapWide)
                } else {
                    Color.clear
                }
            }
            // Two caption lines tall, and taller with Text size, as the numbers over it grow; the same for a line and
            // a bar, so the words under them stand level.
            .frame(height: TextSize.of(28), alignment: .top)
            if let foot {
                Text(foot).font(.ui(TextSize.caption).monospacedDigit()).lineLimit(1)
                    .foregroundStyle(footStrained ? ServerReading.strainedColor : .secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func arrow(_ symbol: String, _ size: CGFloat, said: String) -> some View {
        Image(systemName: symbol).font(.symbol(size)).foregroundStyle(.secondary).accessibilityLabel(said)
    }
}

/// The last hour of a reading, 0–1, placed by time: a line over a faint fill, dashed half-way, with the last point
/// marked. A gap of over a minute (not connected, not watched) breaks the line.
private struct Trend: View {
    struct Point { let at: Double, value: Double }
    let points: [Point]
    let strained: Bool

    var body: some View {
        let end = points.last?.at ?? 0, color = strained ? ServerReading.strainedColor : Color.secondary
        // A point older than the hour is placed at its start.
        let x = { (p: Point) in PlottableValue.value("At", max(p.at, end - 3600)) }
        let y = { (p: Point) in PlottableValue.value("Value", min(1, max(0, p.value))) }
        Chart {
            RuleMark(y: .value("Half", 0.5)).foregroundStyle(Color(nsColor: .separatorColor))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
            ForEach(Array(runs(points).enumerated()), id: \.offset) { run, part in
                ForEach(part, id: \.at) { point in
                    AreaMark(x: x(point), y: y(point), series: .value("Run", run))
                        .foregroundStyle(Color.primary.opacity(0.06))
                    LineMark(x: x(point), y: y(point), series: .value("Run", run))
                        .foregroundStyle(color).lineStyle(StrokeStyle(lineWidth: 1.3))
                }
            }
            if let last = points.last { PointMark(x: x(last), y: y(last)).foregroundStyle(color).symbolSize(16) }
        }
        .chartXScale(domain: (end - 3600)...end).chartYScale(domain: 0...1)
        .chartXAxis(.hidden).chartYAxis(.hidden).chartLegend(.hidden)
    }

    private func runs(_ points: [Point]) -> [[Point]] {
        var runs: [[Point]] = []
        for point in points {
            if let previous = runs.last?.last, point.at - previous.at <= 60 {
                runs[runs.count - 1].append(point)
            } else {
                runs.append([point])
            }
        }
        return runs
    }
}
