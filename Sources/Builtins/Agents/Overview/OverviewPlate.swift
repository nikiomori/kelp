import AppKit
import DesignKit
import SwiftUI

/// The overview's figures on one plate, with a rule between neighbours, as the Usage tab's. Where they don't all fit
/// side by side they stand three or two in a row, so a figure is never cut.
struct OverviewPlate: View {
    private static let meterWidth: CGFloat = 110   // a figure's meter
    struct Stat: Identifiable {
        var value: String
        var orange = false
        var added: Int?, removed: Int?
        var note: String
        var meter: Double?
        var id: String { value + note }
        init(
            value: String, orange: Bool = false, added: Int? = nil, removed: Int? = nil, note: String,
            meter: Double? = nil
        ) {
            (self.value, self.orange, self.added, self.removed, self.note, self.meter) =
                (value, orange, added, removed, note, meter)
        }
    }
    let stats: [Stat]
    /// The room the plate has.
    let width: CGFloat

    /// How many figures stand in a row of a plate `width` wide: all of them, or as many as fit whole.
    static func columns(_ stats: [Stat], width: CGFloat) -> Int {
        let font = NSFont.uiDigits(TextSize.title, weight: .semibold)
        let widest =
            stats.map { stat in
                let words = stat.added.map { "+\($0) −\(stat.removed ?? 0)" } ?? stat.value
                return max(
                    (words as NSString).size(withAttributes: [.font: font]).width, stat.meter == nil ? 0 : meterWidth)
            }.max() ?? 0
        let cell = widest.rounded(.up) + 2 * Metrics.inset + Metrics.hairline
        return [stats.count, 3, 2].first { $0 <= stats.count && cell * CGFloat($0) <= width } ?? 1
    }

    var body: some View {
        let columns = Self.columns(stats, width: width)
        VStack(spacing: 0) {
            ForEach(Array(stride(from: 0, to: stats.count, by: columns)), id: \.self) { first in
                if first > 0 { Divider() }
                HStack(alignment: .top, spacing: 0) {
                    ForEach(first..<first + columns, id: \.self) { i in
                        if i > first, i < stats.count { Divider() }
                        Group { if i < stats.count { cell(stats[i]) } else { Color.clear.frame(height: 0) } }
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)   // the rules are as tall as the row
            }
        }
        .groupCard()
    }

    private func cell(_ stat: Stat) -> some View {
        VStack(alignment: .leading, spacing: Metrics.lineGap) {
            figure(stat).font(.ui(TextSize.title, weight: .semibold).monospacedDigit()).lineLimit(1)
            Text(stat.note).font(.ui(TextSize.caption)).foregroundStyle(.secondary).lineLimit(2)
            if let used = stat.meter {
                MeterBar(share: used, tint: MeterBar.tint(used)).frame(width: Self.meterWidth)
                    .padding(.top, Metrics.gapTight)
            }
        }
        .padding(Metrics.inset)
    }

    @ViewBuilder private func figure(_ stat: Stat) -> some View {
        if let added = stat.added, let removed = stat.removed {
            Text("+\(added)").foregroundStyle(Color.textGreen)
                + Text(verbatim: " −\(removed)").foregroundStyle(Color.textRed)
        } else {
            Text(stat.value).foregroundStyle(stat.orange ? Color.textOrange : .primary)
        }
    }
}
