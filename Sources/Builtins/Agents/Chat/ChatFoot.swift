import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// Under the conversation: what the agent is after, and the field. What the agent asks is in the field, over the
/// words, because it is answered there; under them is what the chat runs with. A list of commands or files opens over
/// the field while one is typed.
struct ChatFoot: View {
    let model: ChatModel, field: ChatField.Handle
    @State private var picker: ChatPicker

    init(model: ChatModel, field: ChatField.Handle) {
        self.model = model
        self.field = field
        _picker = State(initialValue: ChatPicker(model: model))
    }

    var body: some View {
        VStack(spacing: Metrics.gapWide) {
            ChatNow(model: model)
            ChatNext(model: model, field: field)
            if model.botSleeps {
                Text("OpenBot is closed. Writing starts it in the background.")
                    .font(.ui(TextSize.body)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Metrics.chatGap)
            }
            box
                .overlay(alignment: .top) {
                    // Its foot over the field's top. The guide is read off the outermost view, so not off the `if`'s.
                    ZStack { if picker.isOpen { ChatPickList(picker: picker) { field.take($0) } } }
                        .alignmentGuide(.top) { $0[.bottom] + Metrics.gap }
                }
        }
        .padding(.bottom, Metrics.chatInset)
        .task(id: model.session?.status) { await model.readComments() }
        .onChange(of: model.editing) { before, now in
            if before != nil, now == nil { field.focus() }
        }
        .onAppear { model.app.reviewComments.fields[model.id] = model.session?.worktreeId }
        .onDisappear { model.app.reviewComments.fields[model.id] = nil }
    }

    private var box: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.radiusXL, style: .continuous)
        return VStack(alignment: .leading, spacing: Metrics.lineGap) {
            if isTold {
                VStack(alignment: .leading, spacing: Metrics.gapWide) { told }
                    .padding(.top, Metrics.inset).padding(.horizontal, Metrics.gap)
            }
            ChatFieldLine(typed: ChatField.width(of: model.draft.text, or: placeholder)) {
                ChatField(model: model, handle: field, picker: picker, placeholder: placeholder)
                settings
            }
            .padding(.leading, Metrics.chatGap).padding([.vertical, .trailing], Metrics.gap)
        }
        .background(Color(nsColor: .fillRest), in: shape)
        .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: Metrics.sheetEdge))
    }

    /// Whether something stands over the words.
    private var isTold: Bool {
        model.asks != nil || !model.comments.isEmpty || !model.draft.files.isEmpty || model.misspelt != nil
            || model.changing != nil && model.tuned != nil
    }
    @ViewBuilder private var told: some View {
        if let asks = model.asks, let session = model.session {
            let card = AskCard(model: model, session: session, kind: asks)
            // One too long for the pane scrolls, so the field under it is always there.
            ViewThatFits(in: .vertical) {
                card
                ScrollView { card }
            }
        }
        if !model.comments.isEmpty || !model.draft.files.isEmpty {
            HStack(spacing: Metrics.gapWide) {
                if !model.comments.isEmpty { ChatComments(model: model) }
                if !model.draft.files.isEmpty { ChatFiles(model: model) }
            }
            .padding(.horizontal, Metrics.gapWide)
        }
        if let wrong = model.misspelt {
            Text("No command `/\(wrong.name)`. Did you mean `/\(wrong.meant)`? ↩ again sends it as text.")
                .font(.ui(TextSize.body)).foregroundStyle(.secondary).padding(.horizontal, Metrics.gapWide)
        }
        if let changing = model.changing, model.tuned != nil {
            Text("Reopening this chat with \(changing.name)…")
                .font(.ui(TextSize.body)).foregroundStyle(.secondary).padding(.horizontal, Metrics.gapWide)
        }
    }

    /// The + and Send, with the chat's settings between them, on two lines in a pane too narrow for one.
    @ViewBuilder private var settings: some View {
        let when = waits ? when : nil
        if let setup = model.setup, setup != ChatSetup() {
            let settings = ChatSetupLine(model: model, setup: setup, when: when)
            ViewThatFits(in: .horizontal) {
                line { settings }
                settings.stacked(attach, button)
            }
        } else {
            line { when }
        }
    }

    private func line(@ViewBuilder _ settings: () -> some View) -> some View {
        HStack(spacing: Metrics.inset) {
            attach.padding(.trailing, -Metrics.gapTight)   // its sign, not its square, stands as far as the rest
            settings()
            button
        }
    }

    /// What is typed waits for the turn's end, unless ⌘↩ sends it.
    private var waits: Bool {
        model.holdsMessages && model.asks == nil && !model.draft.isEmpty
    }
    private var when: Text {
        Text(
            "↩ after this turn  ⌘↩ now", comment: "Under a message typed while the agent works: when each key sends it"
        )
        .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
    }

    private var attach: some View {
        Button {
            field.attach?()
        } label: {
            Image(systemName: "plus")
        }
        .buttonStyle(IconButtonStyle(String(localized: "Insert File…")))
    }

    /// Sends, or stops the agent while it works and nothing is typed.
    private var button: some View {
        let empty = model.draft.isEmpty && model.comments.isEmpty,
            stops = model.working && model.draft.isEmpty && !model.isBot
        return Button {
            if stops { Task { if let back = await model.stop() { field.putBack(back, model) } } } else { field.send() }
        } label: {
            Image(systemName: stops ? "stop.fill" : "arrow.up")
        }
        .buttonStyle(SendButtonStyle())
        .help(stops ? String(localized: "Stop") : String(localized: "Send"))
        .accessibilityLabel(stops ? String(localized: "Stop") : String(localized: "Send"))
        .disabled(!stops && empty)
    }

    private var placeholder: String {
        switch model.asks {
        case .permission? where model.session?.summary == PlanAsk.question: String(localized: "Or say what to change")
        case .choices? where model.waitsToStart: message   // it waits for the answer
        case .choices? where model.session?.asksWhole != nil || model.asking != nil, .permission?:
            String(localized: "Or tell it what to do instead")
        case .look? where model.isBot && model.sheet == nil: message
        case .look? where model.sheet?.question.options.isEmpty == true: String(localized: "Your answer")
        case .choices?, .look?: String(localized: "Or type another answer")
        case .reply?, nil: message
        }
    }
    private var message: String {
        String(localized: "Message \(model.app.catalog.name(model.session?.agent))")
    }
}

/// The button at the field's end: full ink once there is something to send.
private struct SendButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous)
        return configuration.label.font(.symbol(Metrics.iconPoint))
            .foregroundStyle(Color(nsColor: enabled ? .windowBackgroundColor : .secondaryLabelColor))
            .frame(width: Metrics.sendButton, height: Metrics.sendButton)
            .background(Color(nsColor: enabled ? .labelColor : .fillSelected), in: shape)
            .contentShape(shape)
            .pressDip(configuration.isPressed)
    }
}

/// The field's words with the settings at their right end, on one line. Words that need more take the whole width, with
/// the settings under them at the right; so do the field's own words in a pane too narrow for both.
struct ChatFieldLine: Layout {
    /// How wide what is typed is on one line. nil for more than a line.
    let typed: CGFloat?
    static let gap = Metrics.inset, under = Metrics.gapWide

    /// The width of the words beside `settings`, or nil where they don't fit there.
    func beside(_ width: CGFloat, _ settings: CGFloat) -> CGFloat? {
        let left = width - settings - Self.gap
        return typed.map { $0 <= left } == true ? left : nil
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        let (words, settings) = frames(width, subviews)
        return CGSize(width: width, height: max(words.maxY, settings.maxY))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (words, settings) = frames(bounds.width, subviews)
        for (view, frame) in zip(subviews, [words, settings]) {
            view.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .init(frame.size))
        }
    }

    private func frames(_ width: CGFloat, _ views: Subviews) -> (words: CGRect, settings: CGRect) {
        func size(_ view: Int, _ width: CGFloat?) -> CGSize {
            views[view].sizeThatFits(.init(width: width, height: nil))
        }
        let line = size(1, nil)
        if let left = beside(width, line.width) {
            let words = size(0, left).height, height = max(words, line.height)
            return (
                CGRect(x: 0, y: (height - words) / 2, width: left, height: words),
                CGRect(x: width - line.width, y: height - line.height, width: line.width, height: line.height)
            )
        }
        // As far in from the field's right side as from its left.
        let words = size(0, width - Self.under).height, settings = size(1, width), top = Metrics.gapTight
        return (
            CGRect(x: 0, y: top, width: width - Self.under, height: words),
            CGRect(
                x: width - settings.width, y: top + words + Self.under, width: settings.width, height: settings.height)
        )
    }
}

/// The message field. With nothing typed, ↑ ↓ and a digit go to the answers of what the agent asks, and ↩ picks the
/// one marked; with no question, ↑ brings back what was sent before. ⎋ stops the agent, as in its terminal. While a
/// list is open over it, the arrows, ↩, ⇥ and ⎋ are the list's.
struct ChatField: NSViewRepresentable {
    let model: ChatModel, handle: Handle, picker: ChatPicker, placeholder: String

    /// What the pane does with the field from outside SwiftUI.
    @MainActor final class Handle {
        fileprivate weak var prompt: StartPrompt?
        fileprivate(set) weak var list: ChatPicker?
        fileprivate var wantsFocus = false
        /// Takes files and images pasted into the field.
        var paste: ((NSPasteboard) -> Bool)?
        /// Asks for files to go with the message.
        var attach: (() -> Void)?
        func focus() {
            if let prompt, prompt.window != nil { prompt.focus() } else { wantsFocus = true }
        }
        /// False while the field isn't on screen yet: it starts with the chat's draft then.
        func insert(_ text: String) -> Bool {
            guard let prompt else { return false }
            let before = prompt.value
            prompt.value = before.isEmpty || before.last?.isWhitespace == true ? before + text : before + " " + text
            prompt.focus()
            return true
        }
        /// Adds words quoted from the chat in lines of their own; what follows them is typed under them.
        func quote(_ text: String) { add(ChatAside.quoted(text)) }
        func add(_ quote: String) {
            guard let prompt else { return }
            prompt.value = [prompt.value, quote].filter { !$0.isEmpty }.joined(separator: "\n\n") + "\n\n"
            prompt.focus()
        }
        /// Puts a message taken back before what is typed. A field that isn't on screen starts with it later.
        func putBack(_ message: ChatDraft, _ model: ChatModel) {
            model.draft.putBack(message)
            prompt?.value = model.draft.text
            prompt?.focus()
        }
        /// The field it is for, and the list over it.
        func hold(_ prompt: StartPrompt, _ list: ChatPicker) {
            (self.prompt, self.list) = (prompt, list)
            prompt.onWindow = { [weak self, weak prompt] in
                guard self?.wantsFocus == true else { return }
                self?.wantsFocus = false
                prompt?.focus()
            }
        }
        func send() { if let prompt { prompt.onReturn?(prompt.value) } }
        fileprivate var now = false   // ⌘↩, while it sends
        /// Puts a row of the list in the place of the word it completes, and sends one that needs no more words.
        func take(_ row: ChatPick.Row, run: Bool = true) {
            guard let prompt, let list, let pick = list.pick else { return }
            let alone = pick.range.length == (prompt.value as NSString).length
            prompt.replace(pick.range, with: row.insert)
            list.took(row)
            if run, row.runs, alone { send() }
        }
    }

    /// How wide `text` is on one line, or the field's own words while nothing is typed. nil for more than a line.
    static func width(of text: String, or placeholder: String) -> CGFloat? {
        guard !text.contains(where: \.isNewline) else { return nil }
        let words = (text.isEmpty ? placeholder : text) as NSString
        return ceil(words.size(withAttributes: [.font: NSFont.ui(TextSize.reading)]).width) + Metrics.gapTight
    }

    @MainActor final class Coordinator { var history = ChatHistory() }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> StartPrompt {
        let prompt = StartPrompt(
            placeholder: placeholder, accessibilityLabel: String(localized: "Message"), size: TextSize.reading)
        handle.hold(prompt, picker)
        prompt.value = model.draft.text
        prompt.takesPages(model, { [model] in model.draft.name($0) }) { [model, handle] board in
            if handle.paste?(board) == true { return true }
            board.string(forType: .string).map { model.draft.paste($0) }
            return false
        }
        prompt.onChange = { [weak prompt, model, picker] text in
            model.draft.text = text
            if text.trimmingCharacters(in: .whitespacesAndNewlines) != model.misspelt?.text { model.misspelt = nil }
            guard let prompt else { return }
            prompt.tail = model.hint(after: text)
            picker.typed(text, caret: prompt.caret)
        }
        prompt.onReturn = { [weak prompt, model, handle] _ in
            let draft = model.draft
            guard !draft.isEmpty || !model.comments.isEmpty else {
                return model.sheet == nil ? model.pick(model.chosen) : model.nextQuestion()
            }
            let asksHere = draft.files.isEmpty
            if asksHere, model.catches(draft.text) { return }
            let now = handle.now, words = model.misspelt != nil, here = asksHere && model.answersHere(draft.text)
            prompt?.value = ""
            model.draft = ChatDraft()
            guard !here else { return }
            Task {
                // Not taken: the banner says why, and the words are back to send again.
                var taken = false
                if let text = await model.written(draft) {
                    taken = await model.send(
                        text, words: words, now: now, pasted: model.pasted(in: text, of: draft))
                }
                if !taken, model.draft.isEmpty {
                    prompt?.value = draft.text
                    model.draft = draft
                }
            }
        }
        prompt.onReturnNow = { [handle] in
            handle.now = true
            handle.send()
            handle.now = false
        }
        let coordinator = context.coordinator
        prompt.onCommand = { [weak prompt, model, picker, handle] command in
            guard let prompt else { return false }
            if picker.isOpen, Self.steer(picker, command, handle) { return true }
            switch command {
            case #selector(NSResponder.cancelOperation(_:)) where model.editing != nil:
                model.editing = nil
                return true
            case #selector(NSResponder.cancelOperation(_:)) where model.working || model.asks != nil:
                Task { if let back = await model.stop() { handle.putBack(back, model) } }
                return true
            case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)):
                let by = command == #selector(NSResponder.moveUp(_:)) ? -1 : 1
                if prompt.value.isEmpty, model.move(by) { return true }
                guard let sent = coordinator.history.step(-by, field: prompt.value, sent: model.messages) else {
                    return false
                }
                prompt.value = sent
                prompt.focus()
                return true
            default: return false
            }
        }
        prompt.onFirst = { [model] typed in
            if let count = model.sheet?.question.options.count, let index = ChatSheet.answer(typed, of: count) {
                model.sheet?.tick(index)
                return true
            }
            guard case .choices(let labels)? = model.asks, let index = ChatSheet.answer(typed, of: labels.count) else {
                return false
            }
            model.pick(index)
            return true
        }
        return prompt
    }

    static func steer(_ picker: ChatPicker, _ command: Selector, _ handle: Handle) -> Bool {
        switch command {
        case #selector(NSResponder.moveUp(_:)): picker.move(-1)
        case #selector(NSResponder.moveDown(_:)): picker.move(1)
        case #selector(NSResponder.cancelOperation(_:)): picker.close()
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            guard picker.rows.indices.contains(picker.chosen) else { return false }
            handle.take(picker.rows[picker.chosen], run: command == #selector(NSResponder.insertNewline(_:)))
        default: return false
        }
        return true
    }

    func updateNSView(_ prompt: StartPrompt, context: Context) {
        if prompt.placeholder != placeholder { prompt.placeholder = placeholder }
    }
}
