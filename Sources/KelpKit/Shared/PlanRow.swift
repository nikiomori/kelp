import Core
import DesignKit
import SwiftUI

/// A step of a plan with its mark: done grey, the one now in bold.
package struct PlanRow: View {
    let item: SessionPlan.Item
    package init(item: SessionPlan.Item) { self.item = item }
    package var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.gap) {
            PlanMark(state: item.state)
            Text(item.text)
                .fontWeight(item.state == .now ? .semibold : .regular)
                .foregroundStyle(item.state == .done ? .secondary : .primary)
        }
    }
}

package struct PlanMark: View {
    let state: SessionPlan.State
    package init(state: SessionPlan.State) { self.state = state }
    package var body: some View {
        let (symbol, color, words): (String, Color, String) =
            switch state {
            case .done: ("checkmark", .textGreen, String(localized: "Done"))
            case .now: ("circle.fill", .primary, String(localized: "Now"))
            case .todo: ("circle", .secondary, String(localized: "To do"))
            }
        Image(systemName: symbol).font(.symbol(Metrics.iconTiny)).foregroundStyle(color)
            .accessibilityLabel(words).frame(width: Metrics.mark)
    }
}
