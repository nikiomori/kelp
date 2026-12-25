import Core
import DesignKit
import KelpKit
import SwiftUI

/// A message of the user's being asked another way. It goes to a new chat that knows what was said before it, and this
/// chat stays as it is.
struct ChatEdit: Equatable {
    /// Where the new chat starts: with nothing said, or after an answer.
    enum Place: Equatable { case start, after(ChatAnswer) }
    var turn: String, place: Place
    /// The message's words, and what went with them (the review comments), as it was sent.
    var draft: ChatDraft, rest: String?
    /// What was typed before, which comes back.
    var former: ChatDraft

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

extension ChatModel {
    func editable(_ answers: [String: ChatAnswer]) -> [String: ChatEdit.Place] {
        guard canGoBack, AgentActions(app).canFork(id), AgentCatalog.host(app.worktree(session?.worktreeId)) == nil
        else { return [:] }
        return ChatEdit.places(turns, answers, more: conversation?.more == true)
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
            turn: turn.id, place: place, draft: ChatDraft(text: words), rest: rest.flatMap { $0.isEmpty ? nil : $0 },
            former: editing?.former ?? draft)
    }

    /// Sends `text` to a new chat that goes on from before the edited message, and says whether it started.
    func ask(_ text: String, inPlaceOf edit: ChatEdit) async -> Bool {
        var point: String?
        if case .after(let answer) = edit.place {
            guard let points = await app.call(SessionForkPoints(id: id)) else { return false }
            point = points.first { $0.at.map(answer.holds) == true }?.id   // newest first
            guard point != nil else {
                Banner.show(String(localized: "A new chat can’t start from this message any more."))
                return false
            }
        }
        let prompt = [text, edit.rest].compactMap(\.self).joined(separator: "\n\n")
        guard await AgentActions(app).ask(prompt, forking: id, after: point) else { return false }
        if editing?.turn == edit.turn { editing = nil }
        return true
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

/// Over the field while a message is edited: where it goes, and × to leave it.
struct ChatEditNote: View {
    let model: ChatModel
    var body: some View {
        HStack(spacing: Metrics.gapWide) {
            Text("Starts a new chat from here. This one stays as it is.").font(.ui(TextSize.row))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button {
                model.editing = nil
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(IconButtonStyle(String(localized: "Cancel"), size: .row))
        }
        .padding(.horizontal, Metrics.gapWide)
    }
}
