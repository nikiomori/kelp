import Core
import Foundation
import KelpKit

/// What is typed to a chat and not sent: its words, and the files that go with them. Each chat keeps its own, while its
/// terminal is shown and after Kelp starts again.
struct ChatDraft: Equatable {
    static let key = "chat.drafts"
    var text = ""
    /// Paths as the agent finds them: on this Mac, or on the host of a remote project.
    var files: [String] = []
    /// The words of the text that stand for one sent with it.
    var extras: [ChatExtra] = []
    /// What was pasted into the text, each as it was then: the agent is told the user may not have written it.
    var pasted: [String] = []
    /// The chats the words name, on an empty workspace's page: the one that starts there may read them (`given`).
    var chats: [String] = []

    /// Those of them that the words still name.
    var given: [String] { chats.filter { text.contains(ChatLink.address($0)) } }

    /// Has `more` go with the text, each once.
    mutating func add(_ more: [String]) { files += more.filter { !files.contains($0) } }

    /// What was typed on after `sent` had gone.
    func without(_ sent: ChatDraft) -> ChatDraft {
        guard self != sent else { return ChatDraft() }
        var left = self
        if text.hasPrefix(sent.text) { left.text = String(text.dropFirst(sent.text.count)) }
        left.files.removeAll(where: sent.files.contains)
        return left
    }

    /// Notes what is pasted, if it is more than words.
    mutating func paste(_ text: String) {
        if StartPrompt.isMuch(text) { pasted.append(text) }
    }

    var isEmpty: Bool { files.isEmpty && text.allSatisfy(\.isWhitespace) }

    /// Has `extra` go with the text, in the place of one with the same word.
    mutating func name(_ extra: ChatExtra) { extras = extras.filter { $0.word != extra.word } + [extra] }

    /// Puts a message taken back, with what goes with it, before what is there.
    mutating func putBack(_ message: ChatDraft) {
        text = [message.text, text].filter { !$0.isEmpty }.joined(separator: "\n")
        files = message.files + files
        extras = message.extras + extras
        pasted = message.pasted + pasted
    }

    /// The message as the agent gets it: the files first, each as it takes one, and after a slash command (`known` has
    /// those in a folder). Pictures are the first of them, named as a terminal names a file dropped on it: kelpd gives
    /// them to the agent as pictures.
    func message(to agent: String?, known: [String] = []) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isCommand = ClaudeCommands.parse(text, known: known) != nil
        let pictures = isCommand ? [] : files.filter(SentPictures.isOne)
        let files =
            pictures.map(ShellQuote.escapedPath)
            + files.filter { !pictures.contains($0) }.map { Self.mention($0, to: agent) }
        return (isCommand ? [text] + files : files + [text]).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// A file's path in a message. Claude Code reads the file, or looks at the picture, behind "@".
    static func mention(_ path: String, to agent: String?) -> String {
        let quoted = path.contains(where: \.isWhitespace) ? "\"\(path)\"" : path
        return agent == Session.claudeAgent ? "@" + quoted : quoted
    }

    /// The documents a message sent begins with, as `mention` names them, and its words without them. Only what has a
    /// first page to show, by its ending: any other path stays in the words, as what is said may be about it. The disk
    /// isn't asked, as this runs while a message is drawn, and a file on a slow volume would hold the window.
    static func documents(in words: String) -> (files: [String], words: String) {
        var files: [String] = [], kept = "", rest = words[...]
        while let next = rest.prefixMatch(of: mentioned.regex) {
            let path = String(next.1 ?? next.2 ?? "")
            if FilePreviews.kind(path) != nil {
                files.append(path)
            } else {
                kept += rest[next.range]
            }
            rest = rest[next.range.upperBound...]
        }
        return (files, kept + rest)
    }
    private static let mentioned = HeldRegex(/@?(?:"(\/[^"\n]+)"|(\/\S+))(?:\s+|$)/)

    @MainActor static func kept(_ id: String, in app: AppModel) -> ChatDraft {
        guard let kept = app.uiState[key]?[id] else { return ChatDraft() }
        let files = kept["files"]?.array?.compactMap(\.string) ?? []
        let extras = kept["extras"]?.array?.compactMap { extra in
            extra["word"]?.string.map {
                ChatExtra(
                    word: $0, terminal: extra["terminal"]?.string, bot: extra["bot"]?.string,
                    kind: extra["kind"]?.string.flatMap(ChatExtra.Kind.init), page: extra["page"]?.string)
            }
        }
        return ChatDraft(
            text: kept["text"]?.string ?? "", files: files, extras: extras ?? [],
            pasted: kept["pasted"]?.array?.compactMap(\.string) ?? [],
            chats: kept["chats"]?.array?.compactMap(\.string) ?? [])
    }

    /// Keeps the draft of `id`, forgetting chats that are gone.
    @MainActor func keep(_ id: String, in app: AppModel) {
        guard self != Self.kept(id, in: app) else { return }
        var all: [String: JSONValue] = [:]
        if case .object(let kept)? = app.uiState[Self.key] {
            // What is typed on an empty workspace's page is kept by the workspace (`ChatStart`).
            all = kept.filter { app.session($0.key) != nil || app.worktree($0.key) != nil }
        }
        let extras = extras.map { extra in
            JSONValue.object([
                "word": .string(extra.word), "terminal": extra.terminal.map(JSONValue.string) ?? .null,
                "bot": extra.bot.map(JSONValue.string) ?? .null,
                "kind": extra.kind.map { .string($0.rawValue) } ?? .null,
                "page": extra.page.map(JSONValue.string) ?? .null
            ])
        }
        let draft = JSONValue.object([
            "text": .string(text), "files": .array(files.map(JSONValue.string)), "extras": .array(extras),
            "pasted": .array(pasted.filter(text.contains).map(JSONValue.string)),
            "chats": .array(given.map(JSONValue.string))
        ])
        all[id] = isEmpty ? nil : draft
        app.uiState[Self.key] = all.isEmpty ? nil : .object(all)
    }
}

/// The messages sent before, brought back with ↑ in an empty field and ↓ to go forward, as in the agent's terminal.
struct ChatHistory {
    /// How far back the message shown is. 0 for none.
    private(set) var back = 0
    private var shown = ""

    /// Steps `by` through `sent` (oldest first) and returns what the field shows now. nil when the field holds words of
    /// the user's own, or there's nothing that way.
    mutating func step(_ by: Int, field: String, sent: [String]) -> String? {
        // A message may have been a picture alone.
        if field != shown { if field.isEmpty { back = 0 } else { return nil } }
        let next = back + by
        guard (0...sent.count).contains(next), next != back else { return nil }
        back = next
        shown = back == 0 ? "" : sent[sent.count - back]
        return shown
    }
}

extension ChatDraft {
    /// The draft `message` was sent from, as far as it can be told: the pictures it begins with are files again.
    init(sent message: String) {
        let sent = SentPictures(message)
        (text, files) = (sent.words, sent.files)
    }
}
