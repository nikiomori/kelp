import Core
import DesignKit
import KelpKit
import SwiftUI

/// A message of the user's being asked another way: here, where all that came after it leaves the chat (`goBack`), or
/// in a new chat that knows what was said before it, and then this one stays as it is.
struct ChatEdit: Equatable {
    /// What the message comes after: nothing, or an answer.
    enum Place: Equatable { case start, after(ChatAnswer) }
    var turn: String, place: Place
    /// The message's words, and what went with them (the review comments), as it was sent.
    var draft: ChatDraft, rest: String?
    /// The files that can be put back as they were before the message, and whether they are to be.
    var files: Files?, putsBack = true
    /// It is being sent: the agent makes the copy, which takes a moment.
    var goes = false

    /// `turn` is the one its undo starts from (`SessionTurns.Mark.id`). `why` says why they can't go back.
    struct Files: Equatable {
        var turn: String, count: Int, databases = 0
        var why: String?
    }

    /// The messages that can be asked another way, by id: those right after an answer, and the first. One typed while
    /// the agent worked, or after a turn that was stopped, isn't, as no copy can end there.
    static func places(_ turns: [ChatModel.Turn], _ answers: [String: ChatAnswer], more: Bool) -> [String: Place] {
        var places: [String: Place] = [:], place: Place? = more ? nil : .start
        for turn in turns {
            switch turn.role {
            case .user where ClaudeCommands.parse(turn.text) != nil: break   // nothing the agent was asked
            case .user:
                // A picture pasted in the terminal is only a number in the words.
                if !PromptBand.split(turn.text).words.isEmpty, !turn.text.contains("[Image #") {
                    places[turn.id] = place
                }
                place = nil
            case .agent where turn.printed != nil: break
            case .agent, .did: place = answers[turn.id].map(Place.after)
            }
        }
        return places
    }
}

extension ChatItem {
    /// Whether the message at `index` has room under it for its time and Edit: from when it is sent, so that nothing
    /// moves as the answer comes. A line of folded work leaves enough by itself.
    static func hasRoom(_ items: [ChatItem], _ index: Int, _ edits: [String: ChatEdit.Place]) -> Bool {
        guard edits[items[index].id] != nil else { return false }
        if index + 1 < items.count, case .fold = items[index + 1] { return false }
        return true
    }
}

extension ChatModel {
    /// Also those `sent` that its file doesn't have yet.
    func editable(_ answers: [String: ChatAnswer], sent: [Turn] = []) -> [String: ChatEdit.Place] {
        canAskAside ? ChatEdit.places(turns + sent, answers, more: conversation?.more == true) : [:]
    }

    func edit(_ turn: Turn, at place: ChatEdit.Place) async {
        var text = turn.text
        // The chat holds only the start of a long message (`ConversationTurns.fitting`): the rest is read first.
        if text.hasSuffix("…") {
            let read = await app.call(SessionConversation(id: id, limit: Self.longest)) ?? nil
            guard let whole = read?.turns.first(where: { $0.id == turn.id }) else { return }
            text = whole.text
        }
        let words = PromptBand.split(text).words
        let rest = text.range(of: words).map { text[$0.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines) }
        editing = ChatEdit(
            turn: turn.id, place: place, draft: ChatDraft(text: words), rest: rest.flatMap { $0.isEmpty ? nil : $0 })
        let files = await filesToPutBack(since: turn)
        if editing?.turn == turn.id { editing?.files = files }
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
        guard let edit = editing, !edit.goes, !edit.draft.isEmpty else { return }
        editing?.goes = true
        defer { if editing?.turn == edit.turn { editing?.goes = false } }
        guard let text = await written(edit.draft) else { return }
        let prompt = [text, edit.rest].compactMap(\.self).joined(separator: "\n\n")
        if apart {
            guard let point = await point(of: edit), await AgentActions(app).ask(prompt, forking: id, after: point)
            else { return }
            if editing?.turn == edit.turn { editing = nil }
        } else {
            await goBack(edit, saying: prompt)
        }
    }
}

/// Under a message pointed at: when it was sent, and Edit. It lies beside the short line that says how long the work
/// took, so nothing moves; where words come right after the message, room is kept for it (`room`).
struct ChatEditRow: View {
    static var room: CGFloat { TextSize.of(Metrics.row) + Metrics.gapTight - Metrics.gap }
    let turn: ChatModel.Turn, place: ChatEdit.Place, model: ChatModel, pointed: Bool
    @State private var over = false

    var body: some View {
        HStack(spacing: Metrics.gapWide) {
            if let at = turn.at {
                Text(at, format: .dateTime.hour().minute()).font(.ui(TextSize.row).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Button {
                Task { await model.edit(turn, at: place) }
            } label: {
                Label(String(localized: "Edit"), systemImage: "pencil").font(.ui(TextSize.row, weight: .medium))
                    .padding(.horizontal, Metrics.gapWide).frame(height: TextSize.of(Metrics.row))
                    .background(
                        Color(nsColor: .fillSelected),
                        in: RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous))
            }
            .buttonStyle(PointerButtonStyle(flush: true))
        }
        .fixedSize().padding(.top, Metrics.gapTight)
        .opacity(pointed || over ? 1 : 0)
        .contentShape(Rectangle())   // after the fade: the pointer coming down from the message finds it
        .onHover { over = $0 }
    }
}
