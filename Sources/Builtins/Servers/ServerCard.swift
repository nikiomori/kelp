import Core
import DesignKit
import KelpKit
import SwiftUI

/// The part of a remote project's hover card about its server: how the machine is doing now, and the way into the
/// server's tab.
struct ServerSection: View {
    let app: AppModel, host: String
    let close: () -> Void

    var body: some View {
        let stats = app.latest(HostEvent.self, host)?.stats
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            Divider()
            HStack(spacing: Metrics.gap) {
                Image(systemName: "server.rack").font(.symbol(Metrics.iconSmall)).foregroundStyle(.secondary)
                Text(host).sectionTitle().lineLimit(1)   // a card's part is headed as a popover's section is
                if let word = ServerActions.serverWord(app, host) {
                    Text(word.text).font(.ui(TextSize.caption)).foregroundStyle(Color(nsColor: word.color))
                }
            }
            Text(serverLine(stats)).font(.ui(TextSize.caption)).foregroundStyle(.secondary).lineLimit(2)
            if let line = tmuxLine(app, host) {
                Text(line).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let stats, stats.connected { ServerMeters(stats: stats) }
            HStack(spacing: Metrics.gapWide) {
                Button(String(localized: "Open Server")) {
                    close()
                    app.workbench.openServer(host)
                }
                Button("htop") {
                    close()
                    ServerActions.openHtop(app, host)
                }
                .buttonStyle(BarButtonStyle())   // one system button in a card; the second is a word on the grey plate
            }
            .controlSize(.small)
        }
    }
}

/// What a host without tmux means for its agents; nil while the host has tmux or hasn't said yet.
@MainActor func tmuxLine(_ app: AppModel, _ host: String) -> String? {
    app.availability.tmux(on: host) == false
        ? String(localized: "No tmux here: agents stop when the connection drops.") : nil
}

/// "Ubuntu 24.04.5 LTS · 2 cores · up 3 d 10 h", or why there's nothing to say.
func serverLine(_ stats: HostStats?) -> String {
    guard let stats else { return String(localized: "Reading the server…") }
    guard stats.connected else {
        return stats.error.map { String(localized: "Can’t reach: \($0)") }
            ?? String(localized: "Not connected. Opening it connects.")
    }
    let cores = stats.cores.map { $0 == 1 ? String(localized: "1 core") : String(localized: "\($0) cores") }
    return [stats.os, cores, stats.uptime.map { String(localized: "up \(shortSpan($0, units: 2, smallest: .second))") }]
        .compactMap { $0 }
        .joined(
            separator: " · ")
}

/// CPU, memory, swap and disk as bars with their numbers, orange past 90 %.
struct ServerMeters: View {
    let stats: HostStats
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: Metrics.gapWide, verticalSpacing: Metrics.gap) {
            if let cpu = stats.cpu {
                row("CPU", cpu / 100, String(localized: "\(Int(cpu.rounded()))% · load \(load)"))
            }
            meter("Memory", stats.memory, stats.memoryTotal)
            meter("Swap", stats.swap, stats.swapTotal)
            meter("Disk /", stats.disk, stats.diskTotal)
        }
    }

    private var load: String { stats.load?.first.map { String(format: "%.2f", $0) } ?? "–" }

    @ViewBuilder private func meter(_ label: LocalizedStringKey, _ used: Int?, _ total: Int?) -> some View {
        if let used, let total, let value = ServerReading.used(used, total) {
            row(label, Double(used) / Double(total), value)
        }
    }

    private func row(_ label: LocalizedStringKey, _ share: Double, _ value: String) -> some View {
        GridRow {
            Text(label).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
            MeterBar(share: share, tint: ServerReading.strained(share) ? ServerReading.strainedColor : .secondary)
            Text(value).font(.ui(TextSize.caption).monospacedDigit()).lineLimit(1).gridColumnAlignment(.trailing)
        }
    }
}
