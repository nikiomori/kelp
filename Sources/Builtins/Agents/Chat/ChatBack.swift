import Core
import DesignKit
import KelpKit
import SwiftUI

// Sending a changed message in the same chat: the conversation goes back to before it, and so do the files when asked.

extension ChatModel {
    /// The files that go with the message being changed.
    var editedFiles: Binding<[String]> {
        Binding(get: { self.editing?.draft.files ?? [] }, set: { self.editing?.draft.files = $0 })
    }

    /// The files changed since `turn` was sent. nil when Kelp kept no copy of them from before it, or none changed.
    func filesToPutBack(since turn: Turn) async -> ChatEdit.Files? {
        guard let at = turn.at, let marks = await app.quiet(SessionTurns(id: id)),
            let mark = ChatEdit.mark(marks, at: at)
        else { return nil }
        let changed = left(from: turn.id).files
        // Mid-turn nothing can be put back yet. Sending stops the agent first.
        if working || asks != nil { return changed.isEmpty ? nil : .init(turn: mark.id, paths: changed) }
        let (plan, why) = await app.tryCall(SessionTurnUndo(id: id, turn: mark.id))
        guard let plan else { return changed.isEmpty ? nil : .init(turn: mark.id, paths: changed, why: why) }
        let databases = (plan.databases ?? []).count { $0.cannot == nil }
        guard !plan.files.isEmpty || databases > 0 else { return nil }
        return .init(turn: mark.id, paths: plan.files, databases: databases, state: plan.state)
    }

    /// What leaves the chat with the message `turn`: the answers after it, and the files the agent changed since.
    func left(from turn: String) -> (answers: Int, files: [String]) {
        let gone = turns.drop { $0.id != turn }, answers = answers
        return (gone.count { answers[$0.id] != nil }, Set(gone.flatMap { $0.files ?? [] }.map(\.path)).sorted())
    }

    /// Takes the chat back to before the edited message and sends it as it is now. When the chat can't go back, neither
    /// do the files. When only they can't, the words are in the field under the chat, for the user to send or not.
    func goBack(_ edit: ChatEdit, saying text: String) async {
        let ends = session?.background   // as the box says it (`ChatEditBox.stops`)
        guard let point = await point(of: edit) else { return }   // looked up first: without one nothing is stopped
        guard await rests() else { return }
        // The agent took the message back as it stopped: its conversation is before it already.
        guard let turn = turns.first(where: { $0.id == edit.turn }) else { return await say(text) }
        var back = SessionGoBack(id: id, after: point, answers: left(from: edit.turn).answers, files: 0, ends: ends)
        if edit.putsBack, let files = edit.files, files.why == nil {
            // Only looked at here: they go back last, once the chat is. What was saved since they were counted isn't
            // undone unseen: the user is told, and sends it again.
            guard let plan = await app.call(SessionTurnUndo(id: id, turn: files.turn, state: files.state)) else {
                editing?.files = await filesToPutBack(since: turn)
                return
            }
            (back.files, back.state) = (plan.files.count, plan.state)
            back.databases = (plan.databases ?? []).filter { $0.cannot == nil }.map(\.name)
            back.undo = plan.files.isEmpty && back.databases?.isEmpty != false ? nil : files.turn
        }
        let agent = app.catalog.name(session?.agent)
        let went = await reopen(
            back, else: String(localized: "\(agent) didn’t start again. The chat is back as it was."))
        if went { sending = [] }
        await refresh()   // so what is sent next is told from what was there
        if went { return await say(text) }
        if !turns.contains(where: { $0.id == edit.turn }) { giveBack(text) }   // it went back, and its files couldn't
    }

    private func say(_ text: String) async {
        editing = nil
        if await !send(text, now: true) { giveBack(text) }
    }
    /// Leaves the changed message in the field under the chat, which is back before it.
    func giveBack(_ text: String) {
        editing = nil
        let message = ChatDraft(sent: text)
        if let field { field.putBack(message, self) } else { draft.putBack(message) }
    }

    /// Stops the agent's turn, or closes its question, and says whether it rests.
    private func rests() async -> Bool {
        guard working || asks != nil else { return true }
        await stop()
        for _ in 0..<100 where working || asks != nil {
            guard await passed(.milliseconds(100)) else { return false }
        }
        if !working, asks == nil { return true }
        Banner.show(String(localized: "The agent is still at work. Stop it first."))
        return false
    }

    /// The versions the chat left, by the message that stands in their place now: the first one sent after. By "" while
    /// that is on its way.
    var versions: [String: [EarlierChat]] {
        ChatEdit.versions(session?.earlier ?? [], turns)
    }
    func open(_ version: EarlierChat) {
        AgentActions(app).openEarlier(id, version.conversation)
    }
}

extension ChatEdit {
    /// The turn that began with the message sent at `at`. Turns the chat went back from are among `marks` still.
    static func mark(_ marks: [SessionTurns.Mark], at: Date) -> SessionTurns.Mark? {
        func away(_ mark: SessionTurns.Mark) -> Double { abs(mark.at.timeIntervalSince(at)) }
        return marks.min { away($0) < away($1) }.flatMap { away($0) < 30 ? $0 : nil }
    }

    static func versions(_ earlier: [EarlierChat], _ turns: [SessionConversation.Turn]) -> [String: [EarlierChat]] {
        let sent = turns.filter { $0.role == .user && $0.amid != true }
        return earlier.reduce(into: [:]) { found, version in
            let turn = sent.first { $0.at.map { $0 > version.at } == true }
            found[turn?.id ?? "", default: []].append(version)
        }
    }

    /// "Put 3 files back too", and one by its name.
    static func words(_ files: Files) -> String {
        guard files.why == nil else { return String(localized: "The files stay as they are.") }
        let count = files.paths.count
        guard files.databases == 0 else {
            return count == 0
                ? String(localized: "Put the database back too")
                : String(localized: "Put \(count) files and the database back too")
        }
        guard count == 1 else { return String(localized: "Put \(count) files back too") }
        return String(localized: "Put \((files.paths[0] as NSString).lastPathComponent) back too")
    }
}

/// The message while it is changed, in its own place.
struct ChatEditBox: View {
    let model: ChatModel, edit: ChatEdit, main: ChatField.Handle
    @State private var field = ChatField.Handle()
    @State private var picker: ChatPicker

    init(model: ChatModel, edit: ChatEdit, main: ChatField.Handle) {
        self.model = model
        self.edit = edit
        self.main = main
        _picker = State(initialValue: ChatPicker(model: model, edits: true))
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous)
        VStack(alignment: .leading, spacing: Metrics.inset) {
            if !edit.draft.files.isEmpty { ChatFiles(files: model.editedFiles, model: model, field: field) }
            if let missing = model.missing(edit.draft) {
                Text(verbatim: missing).font(.chat(TextSize.body)).foregroundStyle(.secondary)
            }
            ChatEditField(model: model, handle: field, main: main, picker: picker)
            Group {
                if goesBack || edit.files != nil || !stops.isEmpty {
                    WordsRow {
                        VStack(alignment: .leading, spacing: Metrics.lineGap) {
                            if !goesBack, !stops.isEmpty { Self.words(stopping: stops) }
                            files
                        }
                    } end: {
                        buttons
                    }
                } else {
                    buttons.frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .disabled(edit.sends != nil)
        }
        .padding(.horizontal, Metrics.chatGap).padding(.vertical, Metrics.inset)
        .background(Color(nsColor: .fillRest), in: shape)
        .overlay(shape.strokeBorder(Color(nsColor: .labelColor), lineWidth: Metrics.hairline))
        .overlay(alignment: .top) {
            ZStack { if picker.isOpen { ChatPickList(picker: picker) { field.take($0) } } }
                .alignmentGuide(.top) { $0[.bottom] + Metrics.gap }
        }
        // It appears once more as another pane opens beside its own: the new chat it was sent to, which has the keys.
        .onAppear {
            main.changed = field
            if edit.sends == nil { field.focus() }
        }
    }

    private var buttons: some View {
        ButtonsRow {
            Button(String(localized: "Cancel")) { model.leaveEdit() }
            Button(String(localized: "New Chat")) { Task { await model.sendEdited(apart: true) } }
                .help(String(localized: "Sends it to a new chat. This one stays as it is."))
            Button(String(localized: "Send Here")) { Task { await model.sendEdited() } }
                .buttonStyle(.borderedProminent)
                .help(model.working ? String(localized: "Stops the agent, then sends it") : "")
        }
    }

    /// What the agent left running, which ends with it when the message is sent here.
    private var stops: [String] { model.session?.background ?? [] }

    /// "Also stops npm run dev.", with the names as code.
    static func words(stopping names: [String]) -> some View {
        let mono = Font.chatMono(TextSize.row)
        let list = Text(verbatim: names.formatted(.list(type: .and))).font(mono).foregroundStyle(.primary)
        return Text("Also stops \(list).").font(.chat(TextSize.row)).foregroundStyle(.secondary).lineLimit(2)
    }

    /// Sent here. A new chat says itself that it starts (`AgentActions.ask`).
    private var goesBack: Bool { edit.sends != nil && !edit.apart }

    @ViewBuilder private var files: some View {
        if goesBack {
            Text("Going back…").font(.chat(TextSize.row)).foregroundStyle(.secondary)
        } else if let files = edit.files {
            if let why = files.why {
                Text(ChatEdit.words(files)).font(.chat(TextSize.row)).foregroundStyle(.secondary).help(why)
            } else {
                Toggle(
                    ChatEdit.words(files),
                    isOn: Binding {
                        model.editing?.putsBack != false
                    } set: {
                        model.editing?.putsBack = $0
                    }
                )
                .toggleStyle(.checkbox).font(.chat(TextSize.row))
                .help(
                    String(localized: "As they were before this message. Your own edits in them since go back too."))
            }
        }
    }
}

/// Its field: ↩ sends it here, ⎋ leaves it as it was, and / and @ list what they do under the conversation.
struct ChatEditField: NSViewRepresentable {
    let model: ChatModel, handle: ChatField.Handle, main: ChatField.Handle, picker: ChatPicker

    func makeNSView(context: Context) -> StartPrompt {
        let prompt = StartPrompt(
            placeholder: "", accessibilityLabel: String(localized: "Message"), size: TextSize.reading)
        handle.hold(prompt, picker)
        prompt.value = model.editing?.draft.text ?? ""
        prompt.takesPages(model, { [model] in model.editing?.draft.name($0) }) { [main] in main.paste?($0) == true }
        prompt.onChange = { [weak prompt, model, picker] text in
            model.editing?.draft.text = text
            if let prompt { picker.typed(text, caret: prompt.caret) }
        }
        prompt.onReturn = { [model] _ in Task { await model.sendEdited() } }
        prompt.onCommand = { [model, picker, handle] command in
            if picker.isOpen, ChatField.steer(picker, command, handle) { return true }
            if handle.takesOff(command, model.editedFiles) { return true }
            guard command == #selector(NSResponder.cancelOperation(_:)) else { return false }
            model.leaveEdit()
            return true
        }
        return prompt
    }
    func updateNSView(_ prompt: StartPrompt, context: Context) {
        prompt.size = TextSize.reading * ChatText.shared.scale
    }
}

/// Over what leaves the chat once the changed message is sent.
struct ChatLeaves: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            Divider()
            Text("Leaves the chat when you send").font(.chat(TextSize.row)).foregroundStyle(.secondary)
                .padding(.horizontal, Metrics.chatGap)
        }
    }
}

/// Under a changed message: the version it replaced, which opens as a chat of its own.
struct ChatVersionLine: View {
    let version: EarlierChat, model: ChatModel

    var body: some View {
        Button {
            model.open(version)
        } label: {
            HStack(spacing: Metrics.gapWide) {
                Text(verbatim: Self.words(version)).lineLimit(1)
                Image(systemName: "chevron.right").font(.symbol(Metrics.iconTiny))
            }
            .font(.chat(TextSize.row)).foregroundStyle(.secondary)
        }
        .buttonStyle(PointerButtonStyle(flush: true)).padding(.horizontal, Metrics.chatGap)
        .help(String(localized: "Opens it in a chat beside this one"))
    }

    static func words(_ version: EarlierChat) -> String {
        let parts = [
            version.answers > 0 ? String(localized: "\(version.answers) answers") : nil,
            version.files > 0 ? String(localized: "\(version.files) files") : nil
        ]
        let left = parts.compactMap(\.self).joined(separator: ", ")
        return left.isEmpty ? String(localized: "Earlier version") : String(localized: "Earlier version: \(left)")
    }
}
