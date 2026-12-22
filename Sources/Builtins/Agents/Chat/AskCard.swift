import Core
import DesignKit
import KelpKit
import SwiftUI

/// What the agent asks, at the end of the conversation: a permission with Deny, This Session and Allow, a question with
/// its answers, or a word that only the terminal can answer it.
struct AskCard: View {
    let model: ChatModel, session: Session, kind: StripCardKind

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            switch kind {
            case .permission: permission
            case .choices(let labels):
                title(session.summary)
                VStack(spacing: Metrics.lineGap) {
                    ForEach(Array(labels.enumerated()), id: \.offset) { index, label in
                        AnswerRow(
                            number: index + 1, label: label, note: note(index, of: labels),
                            chosen: model.chosen == index
                        ) { model.pick(index) }
                        .disabled(!model.isArmed)
                    }
                }
            case .look where model.sheet != nil:
                if let sheet = model.sheet { QuestionsCard(model: model, sheet: sheet) }
            case .look, .reply:
                title(session.summary.isEmpty ? String(localized: "Needs your input") : session.summary)
                HStack {
                    Spacer(minLength: 0)
                    Button(String(localized: "Show Terminal")) { model.showTerminal() }
                }
            }
        }
        .padding(Metrics.inset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(nsColor: .fillRest), in: RoundedRectangle(cornerRadius: Metrics.radiusLG, style: .continuous))
    }

    private func title(_ text: String) -> some View {
        Text(verbatim: text).font(.ui(TextSize.body, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }

    private func note(_ index: Int, of labels: [String]) -> String {
        guard let notes = session.choiceNotes, notes.count == labels.count else { return "" }
        return notes[index]
    }

    @ViewBuilder private var permission: some View {
        let asked = StripModel.permission(session.summary)
        title(asked.title)
        if let detail = asked.detail {
            Text(verbatim: detail).font(.uiMono(TextSize.row)).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let kept = session.allowsForSession {
            Text("This Session allows \(kept) until this chat ends.").font(.ui(TextSize.caption))
                .foregroundStyle(.secondary)
        }
        // In a narrow pane the buttons stand one under another, so no word is cut.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Metrics.gapWide) { buttons }
            VStack(alignment: .trailing, spacing: Metrics.gap) { buttons }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    @ViewBuilder private var buttons: some View {
        Button(String(localized: "Deny")) { model.answer("deny") }.fixedSize()
        Group {
            if session.allowsForSession != nil {
                Button(String(localized: "This Session")) { model.answer("session") }
            }
            Button(StripModel.allow(session.summary)) { model.answer("allow") }.buttonStyle(.borderedProminent)
        }
        .fixedSize().disabled(!model.isArmed)
    }
}

/// One answer: its number, which is its key, its words, and what it means. With `ticked`, a box shows whether it is one
/// of several picked.
struct AnswerRow: View {
    let number: Int, label: String, note: String, chosen: Bool
    var ticked: Bool?
    let pick: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: pick) {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                Group {
                    if let ticked {
                        Image(systemName: ticked ? "checkmark.square.fill" : "square")
                            .foregroundStyle(ticked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    } else {
                        Text(verbatim: "\(number)").monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .frame(minWidth: Metrics.mark, alignment: .leading)
                VStack(alignment: .leading, spacing: Metrics.lineGap) {
                    Text(verbatim: label).font(.ui(TextSize.body))
                    if !note.isEmpty {
                        Text(verbatim: note).font(.ui(TextSize.row)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .font(.ui(TextSize.body))
            .padding(.horizontal, Metrics.gapWide).padding(.vertical, Metrics.gap)
            .rowPlate(hovered: hovering, selected: chosen)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(ticked ?? chosen ? .isSelected : [])
    }
}
