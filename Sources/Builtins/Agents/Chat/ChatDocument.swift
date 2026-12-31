import Core
import DesignKit
import Foundation
import KelpKit
import Markdown

/// A whole chat as a Markdown document: what was asked and said, under the name of who said it, and each run of the
/// agent's steps as one line. It is made from the chat's file, so it holds what isn't on the page too.
@MainActor
struct ChatDocument {
    typealias Turn = SessionConversation.Turn

    /// The most of a chat one holds: its text is written to the store whole.
    private static let longest = 2 << 20
    let title: String, agent: String
    /// Under the title: the agent, its model, the day the chat began.
    var about: [String] = []
    let turns: [Turn]
    /// The chat began before `turns`.
    var more = false
    /// The agent's words in the reader's language, by what they were before (`ChatTranslation.whole`).
    var translated: [String: String] = [:]

    init(title: String, agent: String, about: [String] = [], turns: [Turn], more: Bool = false) {
        (self.title, self.agent, self.about, self.turns, self.more) = (title, agent, about, turns, more)
    }

    /// Opens the chat `id` as a document beside it, in the reader's language when the chat's switch is on.
    /// Limit: macOS translates about a kilobyte a second, so what isn't translated yet of a long chat takes minutes.
    static func open(
        _ id: String, in app: AppModel, by translator: ChatTranslation.Translator? = ChatTranslation.mac,
        _ mine: [String] = Locale.preferredLanguages
    ) async {
        guard let session = app.session(id),
            let read = await app.call(SessionConversation(id: id, limit: longest))
        else { return }   // a banner said why
        guard let talk = read, !talk.turns.isEmpty else {
            return Banner.show(String(localized: "Nothing is said in this chat yet."))
        }
        app.workbench.focus(session: id)   // now: by the time it is translated they may have gone elsewhere
        let agent = app.catalog.name(session.agent)
        let began = min(session.createdAt, talk.turns.first?.at ?? session.createdAt)
        var document = ChatDocument(
            title: app.catalog.displayName(session), agent: agent,
            about: [
                agent, talk.setup?.model.map(UsageReportView.model),
                began.formatted(.dateTime.day().month(.wide).year())
            ].compactMap { $0 }, turns: talk.turns, more: talk.more)
        if ChatModel.translates(id, in: app), let translator {
            let said = talk.turns.filter { $0.role == .agent && $0.printed == nil }.map(\.text)
            let known = ChatTranslation.known(of: id, in: app)
            let translating = Task { await ChatTranslation.whole(said, by: translator, mine, known: known).made }
            document.translated = await whileSlow(
                {
                    Banner.show(
                        String(localized: "Translating…"),
                        action: (String(localized: "Cancel"), { translating.cancel() }), stays: true,
                        until: { _ = await translating.value })
                }, during: { await translating.value })
            guard !translating.isCancelled else { return }
        }
        NewDocument.open(document.text, named: document.title, besideChat: id, in: app)
    }

    var text: String {
        var parts = ["# " + Self.plain(title), about.joined(separator: " · ")], asked: Bool?
        if more { parts.append(Self.aside(String(localized: "The chat began before this."))) }
        for turn in turns {
            let said = said(turn).filter { !$0.isEmpty }
            guard !said.isEmpty else { continue }
            if asked != (turn.role == .user) {
                asked = turn.role == .user
                parts.append("## " + (asked == true ? String(localized: "You") : agent))
            }
            parts += said
        }
        return parts.filter { !$0.isEmpty }.joined(separator: "\n\n") + "\n"
    }

    private func said(_ turn: Turn) -> [String] {
        switch turn.role {
        case .user:
            let (words, _, _, comments) = PromptBand.split(turn.text)
            return [
                Self.closed(Self.typed(words)),
                comments == nil ? "" : Self.aside(String(localized: "With comments on the changes"))
            ]
        case .agent where turn.printed == .plain: return [ChatMarkdown.fenced(turn.text)]
        case .agent: return [Self.closed(translated[turn.text] ?? turn.text)]
        case .did: return [Self.aside(turn.note.map(ChatNoteLine.words) ?? Self.did(turn))]
        }
    }

    /// The line of a run of steps. A few files are told by name, as here they have no rows of their own.
    private static func did(_ turn: Turn) -> String {
        guard var deeds = turn.deeds else { return turn.text }
        let names = (turn.files ?? []).map { ($0.path as NSString).lastPathComponent }
        if let edited = deeds.firstIndex(where: { $0.kind == .edited && $0.count == names.count }), names.count <= 5 {
            deeds[edited].names = names
        }
        return ChatDeed.line(deeds)
    }

    /// `text` on one line, with nothing in it that Markdown takes for a mark.
    private static func plain(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ")
            .replacing(/[\\`*_\[\]<>]/) { "\\" + $0.output }
    }
    private static func aside(_ line: String) -> String { line.isEmpty ? "" : "*" + plain(line) + "*" }

    /// What the user typed, line by line: Markdown runs two lines together unless the first ends in two spaces. A tag
    /// in it is a word, as in the chat.
    private static func typed(_ text: String) -> String {
        var code = false
        let lines = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        return lines.enumerated().map { index, line in
            let fence = line.hasPrefix("```")
            if fence { code.toggle() }
            if code || fence || line.isEmpty { return line }
            let last = index == lines.count - 1 || lines[index + 1].isEmpty
            return line.replacing(/`[^`]*`|<(?=[A-Za-z\/!])/) { ($0.output == "<" ? "\\" : "") + $0.output }
                + (last ? "" : "  ")
        }
        .joined(separator: "\n")
    }

    /// `text` as every program reads it: a path with a space stands in `<…>`, and the block of code that it leaves open
    /// is ended, or all that comes after it would be code too.
    private static func closed(_ text: String) -> String {
        var open: (margin: String, mark: Substring)?
        let lines = text.components(separatedBy: "\n").map { line in
            let margin = line.prefix { " >-*+.)".contains($0) || $0.isNumber }, words = line.dropFirst(margin.count)
            let mark = words.prefix { $0 == words.first && "`~".contains($0) }, rest = words.dropFirst(mark.count)
            if let begun = open?.mark {
                if mark.hasPrefix(begun), rest.allSatisfy(\.isWhitespace) { open = nil }
            } else if mark.count >= 3, !rest.contains("`") {
                open = (String(margin.map { $0 == ">" ? $0 : " " }), mark)
            } else {
                return AsWritten.bracketed(line)
            }
            return line
        }
        return lines.joined(separator: "\n") + (open.map { "\n\($0.margin)\($0.mark)" } ?? "")
    }
}
