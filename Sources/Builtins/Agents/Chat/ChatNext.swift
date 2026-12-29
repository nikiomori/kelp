import Core
import DesignKit
import KelpKit
import SwiftUI

/// What was sent while the agent works, over the field: it goes in once the turn ends. Until then it can be edited,
/// sent at once, or taken back.
struct ChatNext: View {
    let model: ChatModel, field: ChatField.Handle

    var body: some View {
        if let next = model.session?.next {
            VStack(spacing: Metrics.gapTight) {
                ForEach(Array(next.enumerated()), id: \.offset) { index, text in row(text, first: index == 0) }
            }
        }
    }

    private func row(_ text: String, first: Bool) -> some View {
        let pictures = ChatPicture.split(text).pictures
        let asks = model.asks != nil, agent = model.app.catalog.name(model.session?.agent)
        let isOff = asks || model.sendsEdit
        return HStack(spacing: Metrics.gapWide) {
            Text("Next", comment: "Before a message that waits for the agent's turn to end").foregroundStyle(.secondary)
                .opacity(first ? 1 : 0).accessibilityHidden(!first)
            if !pictures.isEmpty {
                Image(systemName: pictures.count == 1 ? "photo" : "photo.on.rectangle").foregroundStyle(.secondary)
                    .accessibilityLabel(String(localized: "Picture"))
            }
            Text(verbatim: PromptBand.split(text).words.split(whereSeparator: \.isNewline).joined(separator: " "))
                .lineLimit(1).help(text)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(String(localized: "Edit")) {
                Task { if await model.takeBack(text) { field.putBack(ChatDraft(sent: text), model) } }
            }
            Button(String(localized: "Send Now")) { Task { await model.sendNow(text) } }
                .disabled(isOff).foregroundStyle(isOff ? .tertiary : .primary)   // the style alone doesn't show it
                .help(asks ? String(localized: "\(agent) waits for your answer first") : "")
            Button {
                Task { await model.takeBack(text) }
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(IconButtonStyle(String(localized: "Don’t Send")))
        }
        .buttonStyle(PointerButtonStyle(flush: true)).font(.ui(TextSize.body))
        .padding(.leading, Metrics.inset).padding(.trailing, Metrics.gap).padding(.vertical, Metrics.gapTight)
        .background(
            Color(nsColor: .fillRest), in: RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous))
    }
}
