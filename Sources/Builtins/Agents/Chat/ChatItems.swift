import Core
import Foundation
import KelpKit

// What a message can name besides files and chats: the project's symbols and problems, which its language servers know,
// and its issues and pull requests.

extension ChatPick {
    /// The letters typed before symbols are looked for, and the most kept of one answer.
    static let symbolLetters = 2, mostSymbols = 50
    /// The issues and the pull requests shown: letters typed find the rest.
    static let fewItems = 5

    /// The rows whose name matches, the best first and each once.
    static func best(_ symbols: [Row], _ query: String, most: Int = fewSymbols) -> [Row] {
        let words = ProjectFiles.fuzzyQuery(query)
        var seen: Set<String> = []
        let found = symbols.enumerated().compactMap { place, row in
            ProjectFiles.fuzzyScore(.init(row.title), words).map { (score: $0, place: place) }
        }
        let ranked = found.sorted { ($0.score, $1.place) > ($1.score, $0.place) }.map { symbols[$0.place] }
        return Array(ranked.filter { seen.insert($0.id).inserted }.prefix(most))
    }

    /// A symbol of the project in `root`. It goes in the message as its name, file and line: the agent reads it there.
    static func row(_ symbol: CodeSymbol, in root: String, to agent: String?) -> Row? {
        guard let path = symbol.path.flatMap({ Paths.relative($0, to: root) }) else { return nil }
        let place = ChatDraft.mention("\(path):\(symbol.line)", to: agent)
        return Row(
            title: symbol.name, note: "\((path as NSString).lastPathComponent):\(symbol.line)",
            insert: String(localized: "\(symbol.name) in \(place)") + " ", section: .symbols, symbol: "curlybraces")
    }

    /// "1 error, 2 warnings in open files", from whether each problem is an error.
    static func count(_ problems: [Bool]) -> String {
        let errors = problems.count { $0 }, warnings = problems.count - errors
        let counts = [
            errors > 0 ? String(localized: "\(errors) errors") : nil,
            warnings > 0 ? String(localized: "\(warnings) warnings") : nil
        ]
        return String(localized: "\(counts.compactMap { $0 }.joined(separator: ", ")) in open files")
    }

    /// The open issues and pull requests whose number starts with what's typed after "#", or with a word of the title
    /// that does. The one with that very number stands first.
    static func items(
        _ issues: [GitHub.Issue], _ prs: [GitHub.PullRequest], viewer: String?, _ query: String
    ) -> [Row] {
        func few(
            _ all: [(number: Int, title: String, note: [String?])], _ kind: ChatExtra.Kind, _ section: Section,
            _ symbol: String
        ) -> [Row] {
            let found = all.filter { "\($0.number)".hasPrefix(query) || word(of: $0.title, startsWith: query) }
            let named = found.filter { "\($0.number)" == query } + found.filter { "\($0.number)" != query }
            return named.prefix(fewItems).map { item in
                let extra = ChatExtra(word: "#\(item.number)", kind: kind)
                return Row(
                    title: extra.word + " " + item.title, note: item.note.compactMap { $0 }.joined(separator: " · "),
                    insert: extra.word + " ", section: section, symbol: symbol, extra: extra)
            }
        }
        func name(_ login: String?) -> String? { login == viewer && login != nil ? String(localized: "you") : login }
        let open = String(localized: "open (an issue)", defaultValue: "Open")
        let issues = issues.map { ($0.number, $0.title, [open, name($0.author), $0.updatedAt.flatMap(ago)]) }
        let prs = prs.map { ($0.number, $0.title, [state($0) ?? open, name($0.author)]) }
        return few(issues, .issue, .issues, "smallcircle.filled.circle")
            + few(prs, .pull, .pulls, "arrow.triangle.pull")
    }

    /// Whether a word of `title` starts with `letters`: "#fff" is a colour, also where a title says "diff".
    private static func word(of title: String, startsWith letters: String) -> Bool {
        let title = title.lowercased()
        return letters.isEmpty
            || title.ranges(of: letters.lowercased()).contains { found in
                guard found.lowerBound > title.startIndex else { return true }
                let before = title[title.index(before: found.lowerBound)]
                return !before.isLetter && !before.isNumber
            }
    }

    private static func state(_ pr: GitHub.PullRequest) -> String? {
        if pr.isDraft { return String(localized: "Draft") }
        if pr.checks.failed > 0 { return String(localized: "Checks fail") }
        if pr.checks.pending > 0 { return String(localized: "Checks running") }
        return pr.checks.passed > 0 ? String(localized: "Checks pass") : nil
    }

    private static func ago(_ date: String) -> String? {
        CIRuns.date(date)?.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))
    }
}

extension ChatModel {
    /// This workspace's files that are open in a tab, by path. Those of a workspace inside its folder aren't its own.
    private func openFiles() -> [String: FileEvent] {
        guard let workspace = session?.worktreeId else { return [:] }
        return app.latest(FileEvent.self).byKey.filter { app.worktree(holding: $0.key)?.id == workspace }
    }

    /// What the editor underlines in them, errors first.
    func problems() -> [(isError: Bool, match: SearchMatch)] {
        FileEvent.problems(
            in: openFiles().mapValues { $0.problems ?? [] }, root: app.worktree(session?.worktreeId)?.path ?? "")
    }

    /// The project's symbols that match. A language server answers through a file open at it, so one open file of each
    /// kind is asked about: a chat starts no server of its own.
    func symbolsToMention(_ query: String) async -> [ChatPick.Row] {
        guard query.count >= ChatPick.symbolLetters, let root = app.worktree(session?.worktreeId)?.path else {
            return []
        }
        let kinds = Dictionary(grouping: openFiles().keys.sorted()) { ($0 as NSString).pathExtension }
        var found: [CodeSymbol] = []
        for path in kinds.values.compactMap(\.first).sorted() {
            found += await app.quiet(LSPWorkspaceSymbols(root: root, path: path, query: query)) ?? []
            guard !Task.isCancelled else { return [] }
        }
        let all = found, agent = session?.agent
        return await Task.detached {
            ChatPick.best(
                all.compactMap { ChatPick.row($0, in: root, to: agent) }, query, most: ChatPick.mostSymbols)
        }.value
    }

    /// The project's open issues and pull requests that match, as Issues & Pull Requests last read them.
    func itemsToMention(_ query: String) async -> [ChatPick.Row] {
        guard let repo = app.worktree(session?.worktreeId)?.repoId else { return [] }
        let issues = app.latest(IssuesEvent.self, repo)?.issues ?? [], prs = app.latest(PRsEvent.self, repo)?.prs ?? []
        guard !ChatPick.items(issues, prs, viewer: nil, query).isEmpty else { return [] }
        return ChatPick.items(issues, prs, viewer: await Viewer.get(app), query)
    }

    /// The title, link and description of an issue, or of a pull request with `pull`. nil when it can't be read; the
    /// banner says why.
    func text(of number: Int, _ pull: Bool) async -> String? {
        guard let repo = app.worktree(session?.worktreeId)?.repoId else { return nil }
        func text(_ title: String, _ url: String, _ body: String) -> String {
            let lines = (title + "\n" + url + "\n\n" + body).trimmingCharacters(in: .whitespacesAndNewlines)
            return ChatExtra.cut(lines.components(separatedBy: "\n"), "(cut here: the link has the rest)")
        }
        if pull {
            // The list has no descriptions. A pull request in it goes without one rather than keep the message back.
            let known = app.latest(PRsEvent.self, repo)?.prs?.first { $0.number == number }
            let ask = GitHubPRView(repoId: repo, pr: number)
            if let read = known == nil ? await app.call(ask) : await app.quiet(ask) {
                return text(read.pr.title, read.pr.url, read.body)
            }
            return known.map { text($0.title, $0.url, "(its description couldn't be read)") }
        }
        var issue = app.latest(IssuesEvent.self, repo)?.issues?.first { $0.number == number }
        if issue == nil { issue = await app.call(GitHubIssueView(repoId: repo, issue: number))?.issue }
        return issue.map { text($0.title, $0.url, $0.body) }
    }
}
