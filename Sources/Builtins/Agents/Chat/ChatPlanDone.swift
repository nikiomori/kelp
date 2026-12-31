import Core
import DesignKit
import KelpKit
import SwiftUI

/// A step of a plan, in the language the chat is read in.
struct ChatPlanStep: View {
    let item: SessionPlan.Item, model: ChatModel
    var body: some View {
        let line = AttributedString(item.text)
        PlanRow(item: .init(String(model.said(line).characters), item.state))
            .onChange(of: line, initial: true) { model.sees([.text(line, heading: nil)]) }
    }
}

/// A plan that was finished, on a line of its turn. A click unfolds its steps.
struct ChatPlanDone: View {
    let steps: [SessionPlan.Item], model: ChatModel
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            Button {
                model.unfolds { open.toggle() }
            } label: {
                HStack(spacing: Metrics.gapWide) {
                    Text("\(steps.count) steps done")
                    Image(systemName: "chevron.right").font(.symbol(Metrics.iconTiny))
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(PointerButtonStyle(flush: true))
            .accessibilityValue(open ? String(localized: "Expanded") : String(localized: "Collapsed"))
            if open {
                VStack(alignment: .leading, spacing: Metrics.lineGap) {
                    ForEach(steps.indices, id: \.self) { ChatPlanStep(item: steps[$0], model: model) }
                }
            }
        }
        .font(.chat(TextSize.row))
    }
}
