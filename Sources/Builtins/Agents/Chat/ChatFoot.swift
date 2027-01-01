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
                    .font(.chat(TextSize.body)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Metrics.chatGap)
            }
            ChatFinished(model: model)
            if let call = model.voice.call, model.voice.calls(model) {
                let shape = RoundedRectangle(cornerRadius: Metrics.radiusXL, style: .continuous)
                CallPill(call: call).background(Color(nsColor: .fillRest), in: shape)
                    .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: Metrics.sheetEdge))
            }
            box
                .overlay(alignment: .top) {
                    // Its foot over the field's top. The guide is read off the outermost view, so not off the `if`'s.
                    ZStack { if picker.isOpen { ChatPickList(picker: picker) { field.take($0) } } }
                        .alignmentGuide(.top) { $0[.bottom] + Metrics.gap }
                }
        }
        .padding(.bottom, Metrics.chatInset)
        .modifier(ChatFollowsRunning(model: model))
        .task(id: model.session?.status) { await model.readComments() }
        // The box is left, or its message sent: what is typed on is for here.
        .onChange(of: model.editing == nil || model.sendsEdit) { if $1 { field.focus() } }
        .onAppear { model.app.reviewComments.fields[model.id] = model.session?.worktreeId }
        .onDisappear { model.app.reviewComments.fields[model.id] = nil }
    }

    private var box: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.radiusXL, style: .continuous)
        return ChatWriting(model: model, field: field, picker: picker)
            .background(Color(nsColor: .fillRest), in: shape)
            .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: Metrics.sheetEdge))
    }
}

/// The message field. With nothing typed, ↑ ↓ and a number mark an answer to what the agent asks, and ↩ picks the one
/// marked; with no question, ↑ brings back what was sent before. ⎋ stops the agent and ⇧⇥ goes to its next mode, as in
/// its terminal; Page Up and Page Down go through the conversation. While a list is open over it, the arrows, ⇥ and ⎋
/// are the list's, and so is ↩ when a row is lit.
struct ChatField: NSViewRepresentable {
    let model: ChatModel, handle: Handle, picker: ChatPicker, placeholder: String

    /// Goes back through the messages sent.
    @MainActor final class Coordinator {
        fileprivate weak var handle: Handle?
        private var history = ChatHistory()
        /// The pictures of the message shown, among the files that go with what is typed.
        private var files: [String] = []

        /// Shows the message `by` further back in the field, once its pictures are read. False when there is none.
        func step(_ by: Int, in prompt: StartPrompt, _ model: ChatModel, _ list: ChatPicker) -> Bool {
            let asked = model.prompts, field = prompt.value
            let sent = asked.map { TaskBrief.shown(ChatPicture.sent($0.text, ChatPicture.all($0.steps)).words) }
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

    /// The field goes. AppKit takes the keyboard from it right after this, without a word to it.
    static func dismantleNSView(_ prompt: StartPrompt, coordinator: Coordinator) {
        guard let keys = prompt.window?.firstResponder as? NSView, keys.isDescendant(of: prompt) else { return }
        coordinator.handle?.left = prompt.caret
    }

    func makeNSView(context: Context) -> StartPrompt {
        let prompt = StartPrompt(
            placeholder: placeholder, accessibilityLabel: String(localized: "Message"), size: TextSize.reading)
        handle.hold(prompt, picker)
        model.field = handle
        prompt.value = model.draft.text
        prompt.takesPages(model, { [model] in model.draft.name($0) }) { [model, handle] board in
            if handle.paste?(board) == true { return true }
            board.words.map { model.draft.paste($0) }
            return false
        }
        prompt.onChange = { [weak prompt, model, picker] text in
            model.draft.text = text
            model.showsMode = false
            if text.trimmingCharacters(in: .whitespacesAndNewlines) != model.misspelt?.text { model.misspelt = nil }
            guard let prompt else { return }
            if !prompt.isHearing { model.voice.typed(model) }
            prompt.tail = model.hint(after: text)
            picker.typed(text, caret: prompt.caret)
        }
        prompt.onReturn = { [weak prompt, model, handle] _ in
            guard !model.sendsEdit else { return }
            let draft = model.draft
            guard !model.returnAnswers else {
                if !draft.isEmpty, model.isArmed { prompt?.value = "" }
                model.startNewTasks()
                return model.sheet == nil ? model.pick(model.chosen) : model.nextQuestion()
            }
            guard !model.asksAnew else { return }   // the words stay in the field
            // A "/" alone opens the agent's own list, whose first command would take the ↩.
            if draft.text.trimmingCharacters(in: .whitespacesAndNewlines) == "/" { return }
            let asksHere = draft.files.isEmpty
            if asksHere, model.catches(draft.text) { return }
            let now = handle.now, words = model.misspelt != nil, here = asksHere && model.answersHere(draft.text)
            let asked = model.card
            let go = { (draft: ChatDraft) in
                if !here, model.beginning != nil {
                    model.draft = draft   // without the files that are gone
                    return handle.begin(draft, model)
                }
                prompt?.value = ""
                model.draft = ChatDraft()
                guard !here else { return }
                model.tasksCame = nil
                Task {
                    if let text = await model.written(draft), model.asks == nil || model.card == asked,
                        await model.send(text, words: words, now: now, pasted: model.pasted(in: text, of: draft))
                    {
                        return
                    }
                    handle.putBack(draft, model)   // not taken: the banner says why, or the agent asks by now
                }
            }
            if asksHere { return go(draft) }
            Task {
                guard let there = await model.withoutGone(draft), model.draft == draft else { return }
                go(there)
            }
        }
        prompt.onReturnNow = { [handle] in
            handle.now = true
            handle.send()
            handle.now = false
        }
        let coordinator = context.coordinator
        coordinator.handle = handle
        prompt.onCommand = { [weak prompt, model, picker, handle] command in
            guard let prompt else { return false }
            if picker.isOpen, Self.steer(picker, command, handle) { return true }
            if handle.takesOff(command, Bindable(model).draft.files) { return true }
            switch command {
            case #selector(NSResponder.cancelOperation(_:)) where model.voice.quiets(model): return true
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
        prompt.size = TextSize.reading * ChatText.scale
        prompt.most = model.height > 0 ? model.most(2) : nil   // half of the pane
    }
}
