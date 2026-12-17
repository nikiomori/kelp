import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// Needs Attention, beside the board or over the page: what holds the work up now, each line taking the user to its
/// chat. Past a few lines the rest stand behind one that says how many.
struct InsightsColumn: View {
    static let fold = 5   // the lines shown before the rest fold
    let insights: [Insight]
    let app: AppModel
    @State private var unfolded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Metrics.gap) {
                Text("Needs Attention").font(.ui(TextSize.row, weight: .semibold))
                CountCapsuleView(insights.count)
            }
            .padding(Metrics.inset)
            ForEach(unfolded ? insights : Array(insights.prefix(Self.fold))) { line in
                Divider()
                Button {
                    if let id = line.session { app.workbench.focus(session: id) }
                } label: {
                    HStack(alignment: .top, spacing: Metrics.gapWide) {
                        symbol(line.kind).frame(width: Metrics.mark, height: Metrics.mark).padding(.top, 2)
                        VStack(alignment: .leading, spacing: Metrics.lineGap) {
                            HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                                Text(line.title).font(.ui(TextSize.row, weight: .medium))
                                    .foregroundStyle(color(line.kind)).lineLimit(line.since == nil ? nil : 1)
                                Spacer(minLength: 0)
                                if let since = line.since {
                                    Text(shortAgo(since)).font(.ui(TextSize.caption).monospacedDigit())
                                        .foregroundStyle(.secondary).fixedSize()
                                }
                            }
                            Text(line.detail).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                                .lineLimit(line.since == nil ? 2 : 1)
                        }
                    }
                    .padding(.horizontal, Metrics.inset).padding(.vertical, Metrics.gapWide)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PointerButtonStyle(flush: true))
            }
            if !unfolded, insights.count > Self.fold {
                Divider()
                Button {
                    unfolded = true
                } label: {
                    Text("\(insights.count - Self.fold) more").font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                        .padding(.leading, Metrics.inset + Metrics.mark + Metrics.gapWide)
                        .padding(.trailing, Metrics.inset).padding(.vertical, Metrics.gapWide)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(PointerButtonStyle(flush: true))
            }
        }
        // On a fill, as the page's plate.
        .groupCard()
    }

    @ViewBuilder private func symbol(_ kind: Insight.Kind) -> some View {
        switch kind {
        case .asks: StatusIcon(status: .waiting)
        case .failed, .checks: StatusIcon(status: .error)
        case .sameFile: Image(systemName: "doc.on.doc").font(.symbol(Metrics.iconSmall)).foregroundStyle(.secondary)
        case .review: Image(systemName: "eye").font(.symbol(Metrics.iconSmall)).foregroundStyle(.secondary)
        case .context:
            Image(systemName: "circle.lefthalf.filled").font(.symbol(Metrics.iconSmall)).foregroundStyle(.secondary)
        case .limit: Image(systemName: "clock").font(.symbol(Metrics.iconSmall)).foregroundStyle(.secondary)
        }
    }

    private func color(_ kind: Insight.Kind) -> Color {
        switch kind {
        case .asks: .textOrange
        case .failed, .checks: .textRed
        default: .primary
        }
    }
}
