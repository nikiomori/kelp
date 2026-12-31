import Core
import DesignKit
import KelpKit
import SwiftUI

/// What was sent while the agent works, over the field: it goes in once the turn ends. Until then it can be edited,
/// sent at once, or taken back.
struct ChatNext: View {
    let model: ChatModel, field: ChatField.Handle
    static let mark = String(
        localized: "Next (message)", defaultValue: "Next",
        comment: "Before a message that waits for the agent’s turn to end")

    var body: some View {
        if let next = model.session?.next {
            let rows = Self.rows(next)
            VStack(spacing: Metrics.gapTight) {
                ForEach(rows, id: \.id) { row($0.text, first: $0.id == rows.first?.id) }
            }
        }
    }

    /// Each message is a row of its own, known by its words and by how many of the same are left. A press on one isn't
    /// lost when the one before it goes in meanwhile.
    static func rows(_ next: [String]) -> [(id: String, text: String)] {
        next.indices.map { index in
            (id: "\(next[index...].count { $0 == next[index] }) \(next[index])", text: next[index])
        }
    }

    /// What Send Now does, as each agent was seen to take a message amid a command and amid its own words. No command
    /// stops for one. `agent` is nil when it rests, after a Stop or a No.
    /// Limit: how Cursor, Antigravity and Droid take one is unknown.
    static func sends(to agent: String?) -> String {
        switch agent {
        case Session.codexAgent, "fx", "hermes":
            String(localized: "The agent reads it at its next step, and breaks off an answer it is writing")
        case Session.claudeAgent, "copilot", "crush", "grok", "kilo", "muse", "omp", "opencode", "pi", "qwen":
            String(localized: "The agent reads it at its next step, without stopping")
        default: String(localized: "The agent gets it now")
        }
    }

    private func row(_ text: String, first: Bool) -> some View {
        let pictures = ChatPicture.split(text).pictures
        let asks = model.asks != nil, agent = model.app.catalog.name(model.session?.agent)
        let isOff = asks || model.sendsEdit
        return WordsRow(gap: 0) {
            HStack(spacing: Metrics.gapWide) {
                Text(Self.mark).foregroundStyle(.secondary).fixedSize().opacity(first ? 1 : 0)
                    .accessibilityHidden(!first)
                if !pictures.isEmpty {
                    Image(systemName: pictures.count == 1 ? "photo" : "photo.on.rectangle").foregroundStyle(.secondary)
                        .accessibilityLabel(String(localized: "Picture"))
                }
                Text(verbatim: PromptBand.split(text).words.split(whereSeparator: \.isNewline).joined(separator: " "))
                    .lineLimit(1).help(text)
            }
            .frame(minHeight: Metrics.control)   // a line as tall as the buttons', over them or beside
        } end: {
            HStack(spacing: Metrics.gapWide) {
                Button(ChatEdit.title) {
                    Task { if await model.takeBack(text) { field.putBack(ChatDraft(sent: text), model) } }
                }
                Button(String(localized: "Send Now")) { Task { await model.sendNow(text) } }
                    // The style alone doesn't show that it's off.
                    .disabled(isOff).foregroundStyle(isOff ? .tertiary : .primary)
                    .help(
                        asks
                            ? String(localized: "\(agent) waits for your answer first")
                            : Self.sends(to: model.holdsMessages ? model.session?.agent : nil))
                Button {
                    Task { await model.takeBack(text) }
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(IconButtonStyle(String(localized: "Don’t Send")))
            }
            .fixedSize()
        }
        .buttonStyle(PointerButtonStyle(flush: true)).font(.chat(TextSize.body))
        .padding(.leading, Metrics.inset).padding(.trailing, Metrics.gap).padding(.vertical, Metrics.gapTight)
        .background(
            Color(nsColor: .fillRest), in: RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous))
    }
}
