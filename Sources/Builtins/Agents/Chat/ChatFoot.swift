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
        // The box is left, or its message sent: what is typed on is for here.
        .onChange(of: model.editing == nil || model.sendsEdit) { if $1 { field.focus() } }
        .onChange(of: model.draft.text) { field.show(model.draft) }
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
            ChatFieldLine(
                says: ChatField.width(of: model.fieldSays) ?? 0, typed: ChatField.width(of: model.draft.text)
            ) {
                ChatField(model: model, handle: field, picker: picker, placeholder: model.fieldSays)
                settings
                if showsWhen { atRest }
            }
            .padding(.leading, Metrics.chatGap).padding([.vertical, .trailing], Metrics.gap)
        }
        .background(Color(nsColor: .fillRest), in: shape)
        .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: Metrics.sheetEdge))
    }

    /// Whether something stands over the words.
    private var isTold: Bool {
        model.asks != nil || !model.comments.isEmpty || !model.draft.files.isEmpty || model.misspelt != nil
            || model.reopening != nil
    }
    @ViewBuilder private var told: some View {
        if let asks = model.asks, let session = model.session {
            // In a low pane a long command and the lines of a change give way first, so the buttons under them stay in
            // sight. What is still too long scrolls, so the field is always there.
            ViewThatFits(in: .vertical) {
                ForEach([2, 3, 6], id: \.self) { part in
                    AskCard(model: model, session: session, kind: asks, part: part)
                        .fixedSize(horizontal: false, vertical: true)   // or a long answer is pressed to one line
                }
                ScrollView { AskCard(model: model, session: session, kind: asks, part: 6) }
            }
        }
        if !model.comments.isEmpty || !model.draft.files.isEmpty {
            @Bindable var model = model
            HStack(spacing: Metrics.gapWide) {
                if !model.comments.isEmpty { ChatComments(model: model) }
                if !model.draft.files.isEmpty { ChatFiles(files: $model.draft.files, model: model) }
            }
            .padding(.horizontal, Metrics.gapWide)
        }
        if let wrong = model.misspelt {
            Text("No command `/\(wrong.name)`. Did you mean `/\(wrong.meant)`? ↩ again sends it as text.")
                .font(.ui(TextSize.body)).foregroundStyle(.secondary).padding(.horizontal, Metrics.gapWide)
        }
        if let reopening = model.reopening {
            Text(verbatim: reopening)
                .font(.ui(TextSize.body)).foregroundStyle(.secondary).padding(.horizontal, Metrics.gapWide)
        }
    }

    /// The + and Send, with the chat's settings between them, on two lines in a pane too narrow for one. When a message
    /// is sent stands in the settings' place where they have one line too, so the first letter changes no height.
    @ViewBuilder private var settings: some View {
        if let setup {
            let settings = ChatSetupLine(model: model, setup: setup)
            ViewThatFits(in: .horizontal) {
                if showsWhen {
                    ZStack(alignment: .trailing) {
                        atRest
                        line { ChatSetupLine(model: model, setup: setup, when: when) }
                    }
                }
                line { settings }
                settings.stacked(attach, button)
            }
        } else {
            line { if showsWhen { when } }
        }
    }
    /// As wide as the settings on one line, with nothing to see.
    private var atRest: some View {
        line { if let setup { ChatSetupLine(model: model, setup: setup, isMeasure: true) } }.hidden()
    }
    /// What the chat runs with. nil until any of it is known.
    private var setup: ChatSetup? { model.setup == ChatSetup() ? nil : model.setup }

    private func line(@ViewBuilder _ settings: () -> some View) -> some View {
        HStack(spacing: Metrics.inset) {
            attach.padding(.trailing, -Metrics.gapTight)   // its sign, not its square, stands as far as the rest
            settings()
            button
        }
    }

    /// What is typed waits for the turn's end, unless ⌘↩ sends it. ⇧⇥ shows the mode it goes to instead.
    private var showsWhen: Bool {
        model.holdsMessages && model.asks == nil && !model.draft.isEmpty && !model.showsMode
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
        .buttonStyle(IconButtonStyle(String(localized: "Insert File…"))).control(of: model)
    }

    /// Sends, or stops the agent while it works and nothing is typed. Stop and words ready to go are never fainter.
    private var button: some View {
        let empty = model.sendsEdit || model.draft.isEmpty && model.comments.isEmpty,
            stops = model.working && model.draft.isEmpty && !model.isBot
        return Button {
            if stops { Task { if let back = await model.stop() { field.putBack(back, model) } } } else { field.send() }
        } label: {
            Image(systemName: stops ? "stop.fill" : "arrow.up")
        }
        .buttonStyle(SendButtonStyle(isQuiet: stops && model.isOther))
        .help(stops ? String(localized: "Stop") : String(localized: "Send"))
        .accessibilityLabel(stops ? String(localized: "Stop") : String(localized: "Send"))
        .disabled(!stops && empty)
        .control(of: model, !stops && empty)
    }
}

/// The button at the field's end: full ink once there is something to send. Stop in a chat you aren't in is quiet: its
/// sign alone is in full ink.
private struct SendButtonStyle: ButtonStyle {
    var isQuiet = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous)
        let isFull = enabled && !isQuiet
        return configuration.label.font(.symbol(Metrics.iconPoint))
            .foregroundStyle(
                Color(nsColor: isFull ? .windowBackgroundColor : isQuiet ? .labelColor : .secondaryLabelColor)
            )
            .frame(width: Metrics.sendButton, height: Metrics.sendButton)
            .background(Color(nsColor: isFull ? .labelColor : .fillSelected), in: shape)
            .contentShape(shape)
            .pressDip(configuration.isPressed)
    }
}

/// The message field. With nothing typed, ↑ ↓ and a number mark an answer to what the agent asks, and ↩ picks the one
/// marked; with no question, ↑ brings back what was sent before. ⎋ stops the agent and ⇧⇥ goes to its next mode, as in
/// its terminal; Page Up and Page Down go through the conversation. While a list is open over it, the arrows, ⇥ and ⎋
/// are the list's, and so is ↩ when a row is lit.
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
        /// The view behind the conversation (`ChatBehind`).
        weak var behind: ChatBehind.Inside?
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
        /// Shows words that came into the draft from elsewhere: a changed message that couldn't be sent.
        func show(_ draft: ChatDraft) { if let prompt, prompt.value != draft.text { prompt.value = draft.text } }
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

    /// How wide `text` is on one line. nil for more than a line.
    static func width(of text: String) -> CGFloat? {
        guard !text.contains(where: \.isNewline) else { return nil }
        let words = text as NSString
        return ceil(words.size(withAttributes: [.font: NSFont.ui(TextSize.reading)]).width) + Metrics.gapTight
    }

    /// Goes back through the messages sent.
    @MainActor final class Coordinator {
        private var history = ChatHistory()
        /// The pictures of the message shown, among the files that go with what is typed.
        private var files: [String] = []

        /// Shows the message `by` further back in the field, once its pictures are read. False when there is none.
        func step(_ by: Int, in prompt: StartPrompt, _ model: ChatModel, _ list: ChatPicker) -> Bool {
            let asked = model.prompts, field = prompt.value
            let sent = asked.map { ChatPicture.sent($0.text, ChatPicture.all($0.steps)).words }
            guard let words = history.step(by, field: field, sent: sent) else { return false }
            let show = { [weak prompt] (files: [String]) in
                guard let prompt, prompt.value == field else { return }   // something was typed meanwhile
                model.draft.files = model.draft.files.filter { !self.files.contains($0) } + files
                self.files = files
                prompt.value = words
                list.close()   // a command's would take the next ↑
                prompt.focus()
            }
            let turn = history.back > 0 ? asked[asked.count - history.back] : nil
            guard let turn, !ChatPicture.split(turn.text, ChatPicture.all(turn.steps)).pictures.isEmpty else {
                show([])
                return true
            }
            Task { show(await model.files(of: turn)) }
            return true
        }
    }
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
            model.showsMode = false
            if text.trimmingCharacters(in: .whitespacesAndNewlines) != model.misspelt?.text { model.misspelt = nil }
            guard let prompt else { return }
            prompt.tail = model.hint(after: text)
            picker.typed(text, caret: prompt.caret)
        }
        prompt.onReturn = { [weak prompt, model, handle] _ in
            guard !model.sendsEdit else { return }
            let draft = model.draft
            guard !model.returnAnswers else {
                if !draft.isEmpty, model.isArmed { prompt?.value = "" }
                return model.sheet == nil ? model.pick(model.chosen) : model.nextQuestion()
            }
            guard !model.asksAnew else { return }   // the words stay in the field
            // A "/" alone opens the agent's own list, whose first command would take the ↩.
            if draft.text.trimmingCharacters(in: .whitespacesAndNewlines) == "/" { return }
            let asksHere = draft.files.isEmpty
            if asksHere, model.catches(draft.text) { return }
            let now = handle.now, words = model.misspelt != nil, here = asksHere && model.answersHere(draft.text)
            prompt?.value = ""
            model.draft = ChatDraft()
            guard !here else { return }
            let asked = model.card
            Task {
                // Not taken: the banner says why, or the agent asks by now, and the words are back to send again.
                var taken = false
                if let text = await model.written(draft), model.asks == nil || model.card == asked {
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
                model.leaveEdit()
                return true
            case #selector(NSResponder.cancelOperation(_:)) where model.working || model.asks != nil:
                Task { if let back = await model.stop() { handle.putBack(back, model) } }
                return true
            case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)):
                let by = command == #selector(NSResponder.moveUp(_:)) ? -1 : 1
                return prompt.value.isEmpty && model.move(by) || coordinator.step(-by, in: prompt, model, picker)
            case #selector(NSResponder.insertBacktab(_:)) where model.turnsModes:
                Task { if await !model.nextMode() { NSSound.beep() } }
                return true
            default: return handle.behind?.scroll(command, model) == true
            }
        }
        prompt.onFirst = { [model] in model.marks($0) }
        return prompt
    }

    static func steer(_ picker: ChatPicker, _ command: Selector, _ handle: Handle) -> Bool {
        switch command {
        case #selector(NSResponder.moveUp(_:)): picker.move(-1)
        case #selector(NSResponder.moveDown(_:)): picker.move(1)
        case #selector(NSResponder.cancelOperation(_:)): picker.close()
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            let sends = command == #selector(NSResponder.insertNewline(_:))
            guard let place = picker.chosen ?? (sends ? nil : 0), picker.rows.indices.contains(place) else {
                return false
            }
            handle.take(picker.rows[place], run: sends)
        case #selector(NSResponder.insertBacktab(_:)): break
        default: return false
        }
        return true
    }

    func updateNSView(_ prompt: StartPrompt, context: Context) {
        if prompt.placeholder != placeholder { prompt.placeholder = placeholder }
    }
}
