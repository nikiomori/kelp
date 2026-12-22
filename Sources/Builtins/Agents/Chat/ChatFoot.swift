import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// Under the conversation: the step of the agent's plan, and the field for the next message.
struct ChatFoot: View {
    let model: ChatModel, field: ChatField.Handle
    @State private var empty = true

    var body: some View {
        VStack(spacing: Metrics.gapWide) {
            if let plan = model.session?.shownPlan { step(plan) }
            HStack(alignment: .bottom, spacing: Metrics.gapWide) {
                ChatField(model: model, handle: field, placeholder: placeholder, empty: $empty)
                    .padding(.vertical, Metrics.gapTight)
                button
            }
            .padding(.leading, Metrics.inset).padding(.trailing, Metrics.gap).padding(.vertical, Metrics.gap)
            .overlay(
                RoundedRectangle(cornerRadius: Metrics.radiusLG, style: .continuous)
                    .strokeBorder(Color(nsColor: .tertiaryLabelColor), lineWidth: Metrics.hairline))
        }
        .padding(.horizontal, Metrics.pageInset).padding(.bottom, Metrics.pageTop)
    }

    private func step(_ plan: SessionPlan) -> some View {
        HStack(spacing: Metrics.gapWide) {
            Text("\(plan.done) of \(plan.items.count)").font(.ui(TextSize.row, weight: .medium).monospacedDigit())
            Text(verbatim: plan.now?.text ?? "").foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
        }
        .font(.ui(TextSize.row))
    }

    /// Sends, or stops the agent while it works and nothing is typed.
    private var button: some View {
        let stops = model.working && empty
        return Button {
            if stops { Task { await model.stop() } } else { field.send() }
        } label: {
            Image(systemName: stops ? "stop.fill" : "arrow.up")
        }
        .buttonStyle(IconButtonStyle(stops ? String(localized: "Stop") : String(localized: "Send")))
        .disabled(!stops && empty)
    }

    private var placeholder: String {
        switch model.asks {
        case .permission?: String(localized: "Or tell it what to do instead")
        case .choices?, .look?: String(localized: "Or type another answer")
        case .reply?, nil: String(localized: "Message \(model.app.catalog.name(model.session?.agent))")
        }
    }
}

/// The message field. With nothing typed, ↑ ↓ and a digit go to the answers of what the agent asks, and ↩ picks the
/// one marked; ⎋ stops the agent, as in its terminal.
struct ChatField: NSViewRepresentable {
    let model: ChatModel, handle: Handle, placeholder: String
    @Binding var empty: Bool

    /// What the pane does with the field from outside SwiftUI. What is typed stays with it.
    @MainActor final class Handle {
        fileprivate weak var prompt: StartPrompt?
        fileprivate var wantsFocus = false
        func focus() {
            if let prompt, prompt.window != nil { prompt.focus() } else { wantsFocus = true }
        }
        func insert(_ text: String) {
            guard let prompt else { return }
            let before = prompt.value
            prompt.value = before.isEmpty || before.last?.isWhitespace == true ? before + text : before + " " + text
            prompt.focus()
        }
        func send() { if let prompt { prompt.onReturn?(prompt.value) } }
    }

    func makeNSView(context: Context) -> StartPrompt {
        let prompt = StartPrompt(
            placeholder: placeholder, accessibilityLabel: String(localized: "Message"), size: TextSize.body)
        prompt.onWindow = { [weak prompt, handle] in
            guard handle.wantsFocus else { return }
            handle.wantsFocus = false
            prompt?.focus()
        }
        handle.prompt = prompt
        let model = model
        prompt.onChange = { empty = $0.isEmpty }
        prompt.onReturn = { [weak prompt] text in
            guard !text.allSatisfy(\.isWhitespace) else { return model.pick(model.chosen) }
            prompt?.value = ""
            Task {
                // Not taken: the banner says why, and the words are back to send again.
                if await !model.send(text), prompt?.value.isEmpty == true { prompt?.value = text }
            }
        }
        prompt.onCommand = { [weak prompt] command in
            guard let prompt else { return false }
            switch command {
            case #selector(NSResponder.cancelOperation(_:)) where model.working || model.asks != nil:
                Task { await model.stop() }
                return true
            case #selector(NSResponder.moveUp(_:)) where prompt.value.isEmpty: return model.move(-1)
            case #selector(NSResponder.moveDown(_:)) where prompt.value.isEmpty: return model.move(1)
            default: return false
            }
        }
        prompt.onFirst = { typed in
            guard case .choices(let labels)? = model.asks, let number = Int(typed), (1...labels.count).contains(number)
            else { return false }
            model.pick(number - 1)
            return true
        }
        return prompt
    }

    func updateNSView(_ prompt: StartPrompt, context: Context) {
        if prompt.placeholder != placeholder { prompt.placeholder = placeholder }
    }
}
