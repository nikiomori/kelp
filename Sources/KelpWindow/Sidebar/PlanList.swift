// A working agent's plan on its hover card.
import Core
import DesignKit
@_spi(Window) import KelpKit
import SwiftUI

/// The plan a working agent keeps, under "Plan · 3 of 7 done": done steps grey with ✓, the step it is on in bold, the
/// rest to do. Seven lines at most: a longer plan shows the step now with the two before it and the ones after it,
/// then "+N more".
struct PlanList: View {
    let plan: SessionPlan
    static let lines = 7

    /// The steps the card shows, and how many it leaves out.
    static func shown(_ plan: SessionPlan, lines: Int = lines) -> (items: [SessionPlan.Item], more: Int) {
        let count = plan.items.count
        let at = plan.items.firstIndex { $0.state != .done } ?? count   // the step now, or the first to do
        let start = max(0, min(at - 2, count - lines)), end = min(count, start + lines)
        return (Array(plan.items[start..<end]), count - (end - start))
    }

    var body: some View {
        let (items, more) = Self.shown(plan)
        VStack(alignment: .leading, spacing: Metrics.lineGap) {
            Text("Plan · \(plan.done) of \(plan.items.count) done").foregroundStyle(.secondary)
            ForEach(items.indices, id: \.self) { PlanRow(item: items[$0]).lineLimit(1) }
            if more > 0 { Text("+\(more) more").foregroundStyle(.secondary) }
        }
        .font(.ui(TextSize.row))
    }
}
