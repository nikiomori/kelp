import Core
import Foundation
import KelpKit

/// A word typed after "@" that stands for text: what isn't committed, or what a terminal printed. The word stays in the
/// sentence, and its text goes after the message.
struct ChatExtra: Equatable {
    var word: String
    /// The terminal. nil for the changes.
    var terminal: String?

    /// The line the texts start with, by which a chat tells them from the words before them. The words follow on it,
    /// because a chat shows only the start of a long message.
    static let heading = "What the words with @ above stand for:"
    /// The most of one text sent: about what an agent's shell tool shows of one command.
    static let longest = 24 << 10

    /// The message with the text of each of its words after it.
    static func message(_ text: String, _ texts: [(word: String, text: String)]) -> String {
        guard !texts.isEmpty else { return text }
        // Four: a diff of a Markdown page has fences of three.
        let blocks = texts.map { "\($0.word)\n````\n\($0.text)\n````" }
        let words = texts.map(\.word).joined(separator: ", ")
        return ([text, heading + " " + words] + blocks).joined(separator: "\n\n")
    }

    /// The words named in a message's end (`message`).
    static func words(in end: String) -> String {
        end.prefix { !$0.isNewline }.dropFirst(heading.count).trimmingCharacters(in: .whitespaces)
    }

    /// The changes as `git diff` prints them, whole lines up to `longest`.
    static func patch(_ files: [FileDiff], longest: Int = longest) -> String {
        var left = longest, out: [String] = []
        for file in files {
            var lines = file.header.components(separatedBy: "\n")
            for hunk in file.hunks {
                lines.append(hunk.header)
                lines += hunk.lines.map { ($0.kind == .add ? "+" : $0.kind == .del ? "-" : " ") + $0.text }
            }
            if file.tooLarge == true { lines.append("(too long to show)") }
            for line in lines {
                left -= line.utf8.count + 1
                guard left >= 0 else { return (out + ["(cut here: git diff shows the rest)"]).joined(separator: "\n") }
                out.append(line)
            }
        }
        return out.joined(separator: "\n")
    }
}

extension ChatPick {
    /// The sections of the list after "@", in order.
    enum Section: CaseIterable {
        case files, chats, project
        var title: String {
            switch self {
            case .files: String(localized: "Files")
            case .chats: String(localized: "Chats")
            case .project: String(localized: "This project")
            }
        }
    }
    /// The files and the chats shown when there is more than files: letters typed find the rest.
    static let fewFiles = 5, fewChats = 3, fewTerminals = 5

    /// What the list after "@" shows: a few of the files and chats that match, and under them this project's own, which
    /// are always there while anything matches; those that match stand first, so ↩ takes one of them.
    static func mentions(files: [Row], chats: [Row], project: [Row], _ query: String) -> [Row] {
        let words = ProjectFiles.fuzzyQuery(query)
        func matches(_ row: Row) -> Bool { ProjectFiles.fuzzyScore(.init(row.title), words) != nil }
        let chats = chats.filter(matches).prefix(fewChats)
        guard !(chats.isEmpty && project.isEmpty) else { return files }
        let named = project.filter(matches)
        guard !files.isEmpty || !chats.isEmpty || !named.isEmpty else { return [] }
        return files.prefix(fewFiles) + chats + named + project.filter { !matches($0) }
    }
}

extension ChatModel {
    /// The project's other chats, the newest first. An agent on a server can't read the chats on this Mac.
    func chatsToMention() -> [ChatPick.Row] {
        guard let session, AgentCatalog.host(app.worktree(session.worktreeId)) == nil else { return [] }
        let project = app.worktree(session.worktreeId)?.repoId
        return app.sessions.filter {
            $0.isAgent && $0.id != id && $0.role != .overview && app.worktree($0.worktreeId)?.repoId == project
        }
        .sorted(by: Self.newer)
        .map { chat in
            let when = (chat.statusAt ?? chat.createdAt).formatted(
                .relative(presentation: .numeric, unitsStyle: .abbreviated))
            return ChatPick.Row(
                title: chat.displayTitle, note: app.catalog.name(chat.agent) + " · " + when,
                insert: ChatLink.text(title: chat.displayTitle, id: chat.id) + " ", section: .chats,
                symbol: "bubble.left", chat: chat.id)
        }
    }

    private static func newer(_ one: Session, _ other: Session) -> Bool {
        (one.statusAt ?? one.createdAt) > (other.statusAt ?? other.createdAt)
    }

    /// What isn't committed here, and the terminals and commands of this workspace, the newest of each name.
    func projectToMention() -> [ChatPick.Row] {
        guard let workspace = session?.worktreeId else { return [] }
        func row(_ title: String, _ note: String, _ symbol: String, terminal: String? = nil) -> ChatPick.Row {
            let extra = ChatExtra(word: "@" + title.plainLine, terminal: terminal)
            return .init(
                title: title, note: note, insert: extra.word + " ", section: .project, symbol: symbol, extra: extra)
        }
        let changed = app.latest(GitEvent.self, workspace)?.changes?.count ?? 0
        let changes = row(
            String(localized: "Changes"), String(localized: "\(changed) files, not committed"), "plusminus")
        var names: Set<String> = []
        let terminals = app.sessions.filter { !$0.isAgent && $0.worktreeId == workspace }.sorted(by: Self.newer)
            .filter { names.insert($0.displayTitle).inserted }.prefix(ChatPick.fewTerminals)
            .map {
                row($0.displayTitle, String(localized: "What this terminal printed last"), "terminal", terminal: $0.id)
            }
        return (changed > 0 ? [changes] : []) + terminals
    }

    /// A row of the list was put in the field.
    func mentioned(_ row: ChatPick.Row) {
        if let chat = row.chat { Task { [app, id] in await app.call(SessionGive(id: chat, to: id)) } }
        if let extra = row.extra {
            draft.extras.removeAll { $0.word == extra.word }
            draft.extras.append(extra)
        }
    }

    /// The message as it is sent: with the text of the words that stand for one, as it is now. nil when one can't be
    /// read; the banner says why.
    func written(_ draft: ChatDraft) async -> String? {
        var texts: [(word: String, text: String)] = []
        for extra in draft.extras where draft.text.contains(extra.word) {
            guard let text = await text(of: extra) else { return nil }
            texts.append((extra.word, text))
        }
        return ChatExtra.message(draft.message(to: session?.agent), texts)
    }

    private func text(of extra: ChatExtra) async -> String? {
        if let terminal = extra.terminal {
            return await app.call(SessionRead(id: terminal))?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let workspace = session?.worktreeId, let files = await app.call(GitDiff(id: workspace)) else {
            return nil
        }
        return files.isEmpty ? "(nothing changed)" : ChatExtra.patch(files)
    }
}
