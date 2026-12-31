import Core
import DesignKit
import KelpKit
import SwiftUI

/// A message of the user's being asked another way: here, where all that came after it leaves the chat (`goBack`), or
/// in a new chat that knows what was said before it, and then this one stays as it is.
struct ChatEdit: Equatable {
    /// What the message comes after: nothing, or an answer.
    enum Place: Equatable { case start, after(ChatAnswer) }
    static let title = String(
        localized: "Edit (message)", defaultValue: "Edit", comment: "The button by a message the user sent")
    var turn: String, place: Place
    /// The message's words, and what went with them (the review comments, what Kelp told the agent), as it was sent.
    var draft: ChatDraft, rest: String?
    /// The files that can be put back as they were before the message, and whether they are to be.
    var files: Files?, putsBack = true
    /// What it is being sent as: the agent makes the copy, which takes a moment. Once the chat is back before the
    /// message, that stands at its end (`ChatModel.sent`). With `apart` it goes to a new chat, and this one stays.
    var sends: String?, apart = false

    /// `turn` is the one its undo starts from (`SessionTurns.Mark.id`). `why` says why they can't go back, and `state`
    /// how the folder was when they were counted.
    struct Files: Equatable {
        var turn: String, paths: [String], databases = 0
        var why: String?, state: String?
    }

    /// The messages that can be asked another way, by id: the first, and those sent once a turn was over, with an
    /// answer or because the agent was stopped. One typed while it worked isn't, as no copy can end there.
    static func places(_ turns: [ChatModel.Turn], _ answers: [String: ChatAnswer], more: Bool) -> [String: Place] {
        var places: [String: Place] = [:], place: Place? = more ? nil : .start, before: Date?
        for turn in turns {
            switch turn.role {
            case .user where ClaudeCommands.parse(turn.text) != nil: break   // nothing the agent was asked
            case .user:
                // A picture the agent has no record of is only a number in the words.
                if !turn.words.isEmpty, !ChatPicture.all(turn.steps).isEmpty || !turn.text.contains("[Image #") {
                    places[turn.id] = place
                }
                place = nil
            case .agent where turn.printed != nil: break
            case .agent, .did: place = answers[turn.id].map(Place.after)
            }
            if place == nil, turn.over == false, let at = turn.ended ?? turn.at {
                place = .after(ChatAnswer(ended: at, began: nil, after: before))   // stopped with no answer
            }
            if case .after(let answer)? = place { before = answer.ended }
        }
        return places
    }
}

extension ChatModel {
    func editable(_ answers: [String: ChatAnswer]) -> [String: ChatEdit.Place] {
        canAskAside ? ChatEdit.places(turns, answers, more: conversation?.more == true) : [:]
    }

    /// The message as it was typed, and what went with it. nil when it can't be read; the banner says why.
    func typed(_ turn: Turn) async -> (draft: ChatDraft, rest: String?)? {
        var text = turn.text
        // The chat holds only the start of a long message (`ConversationTurns.fitting`): the rest is read first.
        if text.hasSuffix("…") {
            let read = await app.call(SessionConversation(id: id, limit: Self.longest)) ?? nil
            guard let whole = read?.turns.first(where: { $0.id == turn.id }) else { return nil }
            text = whole.text
        }
        let (words, told, extras, comments) = PromptBand.split(text, ChatPicture.all(turn.steps))
        let rest = [told, extras, comments].compactMap(\.self).joined(separator: "\n\n")
        return (ChatDraft(text: words, files: await files(of: turn)), rest.isEmpty ? nil : rest)
    }

    func edit(_ turn: Turn, at place: ChatEdit.Place) async {
        guard let (draft, rest) = await typed(turn) else { return }
        guard !sendsEdit else { return }   // another one is on its way, and what follows it leaves the chat
        editing = ChatEdit(turn: turn.id, place: place, draft: draft, rest: rest)
        let files = await filesToPutBack(since: turn)
        if editing?.turn == turn.id { editing?.files = files }
    }

    /// The changed message is on its way. What is typed under the chat is sent after it, not into what leaves.
    var sendsEdit: Bool { editing?.sends != nil }

    /// Leaves the message as it was. Once the changed one is on its way it goes on, and stays on the page.
    func leaveEdit() {
        if !sendsEdit { editing = nil }
    }

    /// A message's pictures as files to send again: the user's own, which the message names, or copies of what the
    /// agent has on record, made where it runs.
    func files(of turn: Turn) async -> [String] {
        let recorded = ChatPicture.all(turn.steps), named = ChatPicture.sent(turn.text, recorded).files
        guard named.count < recorded.count else { return named }
        var copies: [String] = []
        for picture in recorded { if let copy = await file(picture) { copies.append(copy.path) } }
        guard !copies.isEmpty, let cwd = session?.cwd, TerminalPaths.host(cwd) != nil else { return copies }
        return await app.call(HostPaste(sessionId: id, paths: copies)) ?? []
    }

    /// The turn a copy ends with to go on from before the edited message, nil in it for a chat with nothing said.
    /// nil when it can't be copied up to there; the banner says why.
    func point(of edit: ChatEdit) async -> String?? {
        guard case .after(let answer) = edit.place else { return .some(nil) }
        guard let points = await app.call(SessionForkPoints(id: id)) else { return nil }
        guard let point = points.first(where: { $0.at.map(answer.holds) == true })?.id else {   // newest first
            Banner.show(String(localized: "This message can’t be changed any more."))
            return nil
        }
        return point
    }

    /// Sends the edited message, to a new chat with `apart`.
    func sendEdited(apart: Bool = false) async {
        guard let asked = editing, asked.sends == nil, !asked.draft.isEmpty else { return }
        // While it is sent the keys are in the field below. A message that stays for a file that is gone keeps them.
        guard let draft = await withoutGone(asked.draft), let edit = editing, edit.turn == asked.turn,
            edit.draft == asked.draft, edit.sends == nil
        else { return }
        editing?.sends = edit.draft.text
        editing?.apart = apart
        defer { if editing?.turn == edit.turn { editing?.sends = nil } }
        guard let text = await written(draft) else { return }
        let prompt = [text, edit.rest].compactMap(\.self).joined(separator: "\n\n")
        if editing?.turn == edit.turn { editing?.sends = prompt }
        if apart {
            guard let point = await point(of: edit), await AgentActions(app).ask(prompt, forking: id, after: point)
            else { return }
            if editing?.turn == edit.turn { editing = nil }
        } else {
            await goBack(edit, saying: prompt)
        }
    }
}

/// Over the end of the last line of a message pointed at: when it was sent, and Edit.
/// What follows the message stays where it is.
struct ChatEditRow: View {
    let turn: ChatModel.Turn, place: ChatEdit.Place, model: ChatModel, pointed: Bool
    @State private var over = false

    var body: some View {
        HStack(spacing: Metrics.gapWide) {
            if let at = turn.at {
                Text(at, format: .dateTime.hour().minute()).font(.chat(TextSize.row).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Button {
                Task { await model.edit(turn, at: place) }
            } label: {
                Label(ChatEdit.title, systemImage: "pencil").font(.chat(TextSize.row, weight: .medium))
                    .padding(.horizontal, Metrics.gapWide).frame(height: ChatText.of(Metrics.row))
                    .background(
                        Color(nsColor: .fillSelected),
                        in: RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous))
            }
            .buttonStyle(PointerButtonStyle(flush: true))
        }
        .fixedSize().padding(.leading, Metrics.sheetInset * 2)
        .background { ground }
        .padding(Metrics.gapWide)
        .opacity(pointed || over ? 1 : 0)
        .contentShape(Rectangle())   // after the fade, so the pointer finds it
        .onHover { over = $0 }
    }

    /// The message's own ground, in which a long line fades out before the time.
    private var ground: some View {
        Color(nsColor: model.app.themes.terminalBackground).overlay(Color(nsColor: .fillRest))
            .mask(LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: UnitPoint(x: 0.14, y: 0.5)))
    }
}
