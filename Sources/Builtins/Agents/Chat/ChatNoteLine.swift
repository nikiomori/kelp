import Core
import DesignKit
import KelpKit
import SwiftUI

/// What the agent's program said about the work, as quiet as a step. One with more to it unfolds.
struct ChatNoteLine: View {
    let note: ChatNotice, model: ChatModel
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            if note.more == nil {
                line.frame(minHeight: Metrics.iconButton)   // as high as one that unfolds
            } else {
                Button {
                    model.unfolds { open.toggle() }
                } label: {
                    line
                }
                .buttonStyle(PointerButtonStyle(flush: true))
                .accessibilityValue(open ? String(localized: "Expanded") : String(localized: "Collapsed"))
            }
            if open, let more = told.more {
                Group { if isWritten { ChatSaid(more, model) } else { Text(verbatim: more) } }
                    .font(.ui(TextSize.row)).foregroundStyle(.secondary).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, Metrics.inset)
            }
        }
        .onChange(of: note.text, initial: true) {
            if isWritten, let text = note.text { model.sees([.text(AttributedString(text), heading: nil)]) }
        }
        .onChange(of: model.translates ? note.askWords : nil, initial: true) { _, asks in
            AskTold.of(model.app).make([asks].compactMap(\.self))
        }
    }

    /// The note with what the agent asked in the language the chat is read in.
    private var told: ChatNotice {
        guard let asks = note.askWords else { return note }
        let said = AskTold.of(model.app).said([asks], in: model.id)
        return note.told(said, recommended: String(localized: "Recommended"))
    }

    /// Its words are written to be read, so the chat's switch translates them. A command or a file's name isn't.
    private var isWritten: Bool {
        switch note.kind {
        case .goalChecked, .message, .compacted, .said, .warned, .recap: true
        default: false
        }
    }

    private var line: some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
            text.lineLimit(note.more == nil || open && note.kind == .answered ? nil : 1)
                .fixedSize(horizontal: false, vertical: true)
            if note.more != nil {
                Image(systemName: "chevron.right").font(.symbol(Metrics.iconTiny))
                    .rotationEffect(.degrees(open ? 90 : 0))
            }
        }
        .font(.ui(TextSize.row)).foregroundStyle(color)
    }

    private var text: Text {
        switch note.kind {
        case .answered:
            let note = told
            let answer = Text(verbatim: note.answer ?? "").fontWeight(.medium).foregroundStyle(.primary)
            return Text("\(Text(verbatim: note.text ?? "")) \(answer)")
        case .allowed, .denied:
            let asked = StripModel.permission(note.text ?? "")
            let what = asked.detail ?? note.text?.replacing(/^Allow (.*)\?$/) { $0.1 } ?? ""
            let command = Text(verbatim: what).font(.uiMono(TextSize.row))
            let said =
                note.kind == .denied
                ? String(localized: "Denied (command)", defaultValue: "Denied")
                : String(localized: "Allowed (command)", defaultValue: "Allowed")
            return Text("\(Text(verbatim: said)) \(command)")
        default:
            var shown = note
            if isWritten { shown.text = note.text.map { String(model.said(AttributedString($0)).characters) } }
            return Text(verbatim: Self.words(shown))
        }
    }

    private var color: Color {
        switch note.kind {
        case .goalMet: .textGreen
        case .failed: .textRed
        case .model, .warned, .requestFailed: .textOrange
        default: .secondary
        }
    }

    static func words(_ note: ChatNotice) -> String {
        let text = note.text ?? ""
        switch note.kind {
        case .answered, .allowed, .denied: return note.words   // drawn by `text`
        case .goalChecked: return String(localized: "Goal checked: not met yet. \(text)")
        case .goalMet:
            guard let checks = note.checks, let seconds = note.seconds else { return String(localized: "Goal met") }
            return checks == 1
                ? String(localized: "Goal met after 1 check, in \(ChatAnswer.took(seconds))")
                : String(localized: "Goal met after \(checks) checks, in \(ChatAnswer.took(seconds))")
        case .finished: return String(localized: "Finished in the background: \(text)")
        case .failed: return String(localized: "Failed in the background: \(text)")
        case .heard: return String(localized: "From the background: \(text)")
        case .message: return "\(note.from ?? String(localized: "Another agent")): \(text)"
        case .said, .warned: return text
        case .recap: return String(localized: "Recap: \(text)")
        case .requestFailed:
            let times = note.times ?? 1
            return times == 1
                ? String(localized: "Request failed: \(text)")
                : String(localized: "Request failed \(times) times: \(text)")
        case .compacted:
            guard let before = note.before, let after = note.after else {
                return String(localized: "Conversation compacted")
            }
            return String(localized: "Conversation compacted, \(shortTokens(before)) to \(shortTokens(after)) tokens")
        case .model:
            let now = UsageReportView.model(text)
            guard let from = note.from.map(UsageReportView.model) else {
                return String(localized: "This turn goes on with \(now).")
            }
            return note.busy == true
                ? String(localized: "\(from) is busy. This turn goes on with \(now).")
                : String(localized: "This turn goes on with \(now) instead of \(from).")
        }
    }
}
