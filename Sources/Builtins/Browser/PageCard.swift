import Core
import DesignKit
import SwiftUI

/// The words the card and the bar judge a page with.
extension PageReadings {
    /// What is slow about the page, or nil. The bar says "Slow" only then.
    var slow: String? {
        answering == .bad
            ? String(localized: "Slow to answer")
            : opening == .bad
                ? String(localized: "Slow to open") : moving == .bad ? String(localized: "Jerky") : nil
    }

    var verdict: (text: String, bad: Bool) {
        if let slow { return (slow, true) }
        return weighing == .bad ? (String(localized: "Heavy"), true) : (String(localized: "Runs well"), false)
    }

    struct Row: Identifiable {
        let id: String, value: String?, word: String, share: Double, level: Level?
    }

    /// The card's rows. Where a lower number is better, a full bar is the limit past which the reading is bad.
    var rows: [Row] {
        let took = { (ms: Double) in
            ms < 100
                ? String(localized: "\(Int(ms)) ms")
                : String(localized: "\((ms / 1000).formatted(.number.precision(.fractionLength(1)))) s")
        }
        func word(_ level: Level?, _ good: String, _ bad: String, none: String) -> String {
            switch level {
            case nil: none
            case .good: good
            case .fair: String(localized: "fair", comment: "a web page's speed, between good and slow")
            case .bad: bad
            }
        }
        let good = String(localized: "good", comment: "a web page's speed")
        let slow = String(localized: "slow", comment: "a web page's speed")
        return [
            Row(
                id: String(localized: "Opens", comment: "how fast a web page opens"), value: opens.map(took),
                word: openedBefore.map { String(localized: "was \(took($0))") }
                    ?? word(opening, good, slow, none: String(localized: "not seen yet")),
                share: (opens ?? 0) / 4000, level: opening),
            Row(
                id: String(
                    localized: "Answers (page)", defaultValue: "Answers", comment: "how fast a web page answers a click"
                ),
                value: answers.map { String(localized: "\(Int($0)) ms") },
                word: word(answering, good, slow, none: String(localized: "no click yet")),
                share: (answers ?? 0) / 500, level: answering),
            Row(
                id: String(localized: "Moves", comment: "how smoothly a web page scrolls"),
                value: moves.map { String(localized: "\(Int($0.rounded())) of 60") },
                word: word(
                    moving, String(localized: "smooth"), String(localized: "jerky"),
                    none: String(localized: "not seen yet")),
                share: (moves ?? 0) / Self.mostFrames, level: moving),
            Row(
                id: String(localized: "Weighs", comment: "how much memory a web page takes"),
                value: memory.map { bytes($0) },
                word: cpu.map { String(localized: "\(Int($0.rounded()))% CPU") } ?? "",
                share: Double(memory ?? 0) / 1_073_741_824, level: weighing)
        ]
    }
}

/// The card under a page's bar: how the page runs, and what it is tested under. The engine's flags open in its place.
struct PageCard: View {
    let tab: BrowserTab
    @State private var showsFlags = false

    var body: some View {
        Group {
            if showsFlags {
                FlagsList(tab: tab) { showsFlags = false }
                    .frame(width: Metrics.popoverWide + 3 * Metrics.popoverInset)   // a flag's name is long
            } else {
                VStack(spacing: Metrics.gapWide) {
                    runs
                    Divider()
                    ConditionsRows(tab: tab) { showsFlags = true }
                }
                .frame(width: Metrics.popoverWidth)
            }
        }
        .font(.ui(TextSize.row))
        .lineLimit(1)
        .padding(Metrics.popoverInset)
    }

    private var runs: some View {
        let readings = tab.readings, verdict = readings.verdict
        return VStack(alignment: .leading, spacing: Metrics.gapWide) {
            HStack {
                Text("Page").fontWeight(.semibold)
                Spacer()
                Text(verdict.text).foregroundStyle(verdict.bad ? Color.textOrange : .secondary)
            }
            Grid(alignment: .leading, horizontalSpacing: Metrics.gapWide, verticalSpacing: Metrics.gapWide) {
                ForEach(readings.rows) { row in
                    let tint = row.level == .bad ? Color.textOrange : .secondary
                    GridRow {
                        Text(row.id).foregroundStyle(.secondary)
                        MeterBar(share: row.share, tint: tint)
                        Text(row.value ?? "—").monospacedDigit().gridColumnAlignment(.trailing)
                            .foregroundStyle(row.level == .bad ? tint : row.value == nil ? .secondary : .primary)
                        Text(row.word).font(.ui(TextSize.caption)).monospacedDigit()
                            .foregroundStyle(tint)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
