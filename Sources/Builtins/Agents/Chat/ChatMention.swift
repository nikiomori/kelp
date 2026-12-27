import Core
import Foundation
import KelpKit

/// A word that stands for text: after "@" the web page the user was on, what isn't committed, what a terminal printed
/// or the problems of the open files, after "#" an issue or a pull request. The word stays in the sentence, and its
/// text goes after the message.
struct ChatExtra: Equatable {
    enum Kind: String { case page, problems, issue, pull, file }
    var word: String
    /// The terminal. nil for the changes and for a `kind`.
    var terminal: String?
    /// The OpenBot bot it names, which the agent gives the job to.
    var bot: String?
    var kind: Kind?
    /// The address of a page, whose word is its title.
    var page: String?
    /// The number of an issue or a pull request, which its word is: "#212".
    var number: Int? { kind == .issue || kind == .pull ? Int(word.dropFirst()) : nil }

    /// Whether `text` holds the word: "#21" isn't in "#212", nor the bot "@Ada" in "@Adam" or "mail@Ada".
    func isIn(_ text: String) -> Bool {
        text.ranges(of: word).contains { range in
            let after = range.upperBound == text.endIndex ? " " : text[range.upperBound]
            guard bot != nil else { return !after.isNumber }
            let before = range.lowerBound == text.startIndex ? " " : text[text.index(before: range.lowerBound)]
            return !after.isNumber && !after.isLetter && !before.isNumber && !before.isLetter
        }
    }

    /// The line the texts start with, by which a chat tells them from the words before them. The words follow on it,
    /// because a chat shows only the start of a long message.
    static let heading = "What the words with @ above stand for:"
    /// The most of one text sent: about what an agent's shell tool shows of one command.
    static let longest = 24 << 10

    /// The message with the text of each of its words after it.
    static func message(_ text: String, _ texts: [(word: String, text: String)]) -> String {
        guard !texts.isEmpty else { return text }
        let blocks = texts.map { word, text in
            // Four: a diff of a Markdown page has fences of three. Longer than any in the text, which anybody may have
            // written (an issue), so nothing in it reads as the message's own words.
            let longest = text.split { $0 != "`" }.map(\.count).max() ?? 0
            let fence = String(repeating: "`", count: max(4, longest + 1))
            return "\(word)\n\(fence)\n\(text)\n\(fence)"
        }
        let words = texts.map(\.word).joined(separator: ", ")
        return ([text, heading + " " + words] + blocks).joined(separator: "\n\n")
    }

    /// The words named in a message's end (`message`).
    static func words(in end: String) -> String {
        end.prefix { !$0.isNewline }.dropFirst(heading.count).trimmingCharacters(in: .whitespaces)
    }

    /// The changes as `git diff` prints them, whole lines up to `longest`.
    static func patch(_ files: [FileDiff], longest: Int = longest) -> String {
        let lines = files.lazy.flatMap { file in
            var lines = file.header.components(separatedBy: "\n")
            for hunk in file.hunks {
                lines.append(hunk.header)
                lines += hunk.lines.map { ($0.kind == .add ? "+" : $0.kind == .del ? "-" : " ") + $0.text }
            }
            if file.tooLarge == true { lines.append("(too long to show)") }
            return lines
        }
        return cut(lines, longest: longest, "(cut here: git diff shows the rest)")
    }

    /// Whole lines up to `longest`, and `rest` where there were more.
    static func cut(_ lines: some Sequence<String>, longest: Int = longest, _ rest: String) -> String {
        var left = longest, out: [String] = []
        for line in lines {
            left -= line.utf8.count + 1
            guard left >= 0 else { return (out + [rest]).joined(separator: "\n") }
            out.append(line)
        }
        return out.joined(separator: "\n")
    }
}

extension ChatPick {
    /// The sections of the list after "@", in order, and then of the one after "#".
    enum Section: CaseIterable {
        case page, bots, files, symbols, chats, project, issues, pulls
        var title: String {
            switch self {
            case .page: String(localized: "Page")
            case .bots: String(localized: "Bots")
            case .files: String(localized: "Files")
            case .symbols: String(localized: "Symbols")
            case .chats: String(localized: "Chats")
            case .project: String(localized: "This project")
            case .issues: String(localized: "Issues")
            case .pulls: String(localized: "Pull requests")
            }
        }
    }
    /// The files and the chats shown when there is more than files: letters typed find the rest.
    static let fewFiles = 5, fewSymbols = 3, fewChats = 3, fewTerminals = 5

    /// Whether the page is what `query` looks for: a word of its title, or its site, begins so. Anything looser would
    /// take ↩ from the file that is typed.
    static func isPage(_ page: Row, _ query: String) -> Bool {
        let words = page.title.split { !$0.isLetter && !$0.isNumber }.map(String.init) + [page.note]
        return query.isEmpty || words.contains { $0.lowercased().hasPrefix(query.lowercased()) }
    }

    /// What the list after "@" shows: the page the user was on, the bots whose name starts so, a few of the files,
    /// symbols and chats that match, and under them this project's own, which are always there while anything matches;
    /// those that match stand first, so ↩ takes one of them.
    static func mentions(
        page: Row? = nil, bots: [Row] = [], files: [Row], symbols: [Row] = [], chats: [Row], project: [Row],
        _ query: String
    ) -> [Row] {
        let words = ProjectFiles.fuzzyQuery(query)
        func matches(_ row: Row) -> Bool { ProjectFiles.fuzzyScore(.init(row.title), words) != nil }
        let chats = chats.filter(matches).prefix(fewChats), symbols = best(symbols, query)
        let bots = bots.filter { query.isEmpty || $0.title.lowercased().hasPrefix(query.lowercased()) }
        let page = [page].compactMap(\.self).filter { isPage($0, query) }
        guard !(page.isEmpty && chats.isEmpty && symbols.isEmpty && project.isEmpty && bots.isEmpty) else {
            return files
        }
        let named = project.filter(matches)
        guard !(page.isEmpty && bots.isEmpty && files.isEmpty && symbols.isEmpty && chats.isEmpty && named.isEmpty)
        else { return [] }
        return page + bots + files.prefix(fewFiles) + symbols + chats + named + project.filter { !matches($0) }
    }
}

extension ChatModel {
    /// The web page in front in the browser. The site wrote its title: an agent opens a file named after "@", so the
    /// word is no path.
    func pageToMention() -> ChatPick.Row? {
        guard let (title, address) = app.workbench.place?.lookedAt, let url = URL(string: address) else { return nil }
        let site = (url.host ?? "") + (url.port.map { ":\($0)" } ?? "")
        let name = title.plainLine.replacing(/[\/~@"]/, with: " ").split(separator: " ").joined(separator: " ")
        let named = name.isEmpty ? site : name
        let word = "@" + (named.count > 40 ? named.prefix(39) + "…" : named)
        return .init(
            title: named, note: site, insert: word + " ", section: .page, symbol: "globe",
            extra: ChatExtra(word: word, kind: .page, page: address))
    }

    /// The project's other chats, the newest first. An agent on a server can't read the chats on this Mac.
    func chatsToMention() -> [ChatPick.Row] {
        guard let session, !isBot, AgentCatalog.host(app.worktree(session.worktreeId)) == nil else { return [] }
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
        guard let workspace else { return [] }
        func row(
            _ title: String, _ note: String, _ symbol: String, terminal: String? = nil, kind: ChatExtra.Kind? = nil
        ) -> ChatPick.Row {
            let extra = ChatExtra(word: "@" + title.plainLine, terminal: terminal, kind: kind)
            return .init(
                title: title, note: note, insert: extra.word + " ", section: .project, symbol: symbol, extra: extra)
        }
        let changed = app.latest(GitEvent.self, workspace)?.changes?.count ?? 0
        let changes = row(
            String(localized: "Changes"), String(localized: "\(changed) files, not committed"), "plusminus")
        let wrong = problems()
        let problems =
            wrong.isEmpty
            ? []
            : [
                row(
                    String(localized: "Problems"), ChatPick.count(wrong.map(\.isError)), "exclamationmark.triangle",
                    kind: .problems)
            ]
        var names: Set<String> = []
        let terminals = app.sessions.filter { !$0.isAgent && $0.worktreeId == workspace }.sorted(by: Self.newer)
            .filter { names.insert($0.displayTitle).inserted }.prefix(ChatPick.fewTerminals)
            .map {
                row($0.displayTitle, String(localized: "What this terminal printed last"), "terminal", terminal: $0.id)
            }
        return problems + (changed > 0 ? [changes] : []) + terminals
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
        var texts: [(word: String, text: String)] = [], draft = draft
        if isBot {
            for path in draft.files {
                guard let text = await textFile(path) else { return nil }
                texts.append(("@" + (path as NSString).lastPathComponent, text))
            }
            draft.text = (texts.map(\.word) + [draft.text]).joined(separator: " ")
            draft.files = []
        }
        for extra in named(in: draft) {
            guard let text = await text(of: extra) else { return nil }
            texts.append((extra.word, text))
        }
        return ChatExtra.message(draft.message(to: session?.agent), texts)
    }

    private func text(of extra: ChatExtra) async -> String? {
        if let terminal = extra.terminal {
            return await app.call(SessionRead(id: terminal))?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let bot = extra.bot { return job(for: bot) }
        if let page = extra.page {
            return await app.workbench.place?.text(ofPage: page, to: id) ?? "\(page)\n(no longer open: read it there)"
        }
        if extra.kind == .file { return await textFile(String(extra.word.dropFirst())) }
        if extra.kind == .problems {
            let lines = problems().map {
                "\($0.match.path):\($0.match.line): \($0.isError ? "error" : "warning"): \($0.match.text)"
            }
            return lines.isEmpty ? "(no problems any more)" : ChatExtra.cut(lines, "(cut here: there are more)")
        }
        if let number = extra.number { return await text(of: number, extra.kind == .pull) }
        guard let workspace, let files = await app.call(GitDiff(id: workspace)) else {
            return nil
        }
        return files.isEmpty ? "(nothing changed)" : ChatExtra.patch(files)
    }
}
