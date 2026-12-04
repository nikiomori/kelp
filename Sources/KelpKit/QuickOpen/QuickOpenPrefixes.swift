import AppKit
import Core
import DesignKit
import EditorKit
import WorkbenchKit

/// What the first character in ⌘P's field asks for. ":120" asks for a line, "/name" (or "file:name") for files only,
/// "@name" for the symbols of the file on screen, and "@@name" for the project's symbols. ">" lists the commands. A
/// built-in may add a character of its own (such as "#" for Issues' pull requests, `Contributions.quickPrefixes`).
extension QuickOpen {
    enum Prefix: Equatable {
        case line(Int?, column: Int? = nil), files(String), symbols(String), everywhere(String)

        init?(_ query: String) {
            if query.hasPrefix(":") {
                let parts = query.dropFirst().split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
                self = .line(parts.first ?? nil, column: parts.count > 1 ? parts[1] : nil)
            } else if query.hasPrefix("/") {
                self = .files(String(query.dropFirst()))
            } else if query.lowercased().hasPrefix("file:") {
                self = .files(String(query.dropFirst(5)))
            } else if query.hasPrefix("@@") {
                self = .everywhere(String(query.dropFirst(2)))
            } else if query.hasPrefix("@") {
                self = .symbols(String(query.dropFirst()))
            } else {
                return nil
            }
        }
    }

    /// Returns true when the prefix handled the query. `/` goes on through the usual scoring, with only files.
    func filterPrefix(_ prefix: Prefix) -> Bool {
        switch prefix {
        case .files: return false
        case .line(let line, let column): listLine(line, column: column)
        case .symbols(let query): listSymbols(query)
        case .everywhere(let query): listEverywhere(query)
        }
        return true
    }

    /// Moves the editor to the line as you type, as it would on ↩.
    private func listLine(_ line: Int?, column: Int?) {
        let tab = app.workbench.editor?.focusedContent
        guard let line, line > 0, tab?.fileURL != nil else {
            setRows(
                [], grouped: false,
                heading: String(localized: tab?.fileURL == nil ? "No file on screen" : "Type a line number"))
            return
        }
        let url = tab?.fileURL
        let go = { [weak tab] in
            tab?.goTo(line: line)
            if let column, let url { CodeEditor.showing(url)?.goTo(line: line, column: column) }
        }
        go()
        field.window?.makeFirstResponder(field)
        let title =
            column.map { String(localized: "Go to Line \(line), Column \($0)") }
            ?? String(localized: "Go to Line \(line)")
        let item = Item(kind: "Line", icon: "arrow.right.to.line", title: title, detail: "", action: go)
        setRows([item], grouped: false)
    }

    private func listSymbols(_ query: String) {
        guard let url = app.workbench.editor?.focusedContent?.fileURL else {
            setRows([], grouped: false, heading: String(localized: "No file on screen"))
            return
        }
        if let known = symbols, known.path == url.path {
            showSymbols(known.items, query)
            return
        }
        let app = self.app, path = url.path
        let root = app.worktree(holding: path)?.path ?? url.deletingLastPathComponent().path
        symbolLoad?.cancel()
        let reading = readingSymbols()
        symbolLoad = Task { [weak self] in
            let found = await whileSlow(reading) {
                let found = await app.quiet(LSPSymbols(root: root, path: path)) ?? []
                guard found.isEmpty, ["md", "markdown"].contains(url.pathExtension.lowercased()),
                    let text = await app.quiet(FilesRead(path: path))?.text
                else { return found }
                return Self.headings(text)
            }
            guard let self, !Task.isCancelled else { return }
            let tab = app.workbench.editor?.focusedContent
            symbols = (
                path,
                found.map { symbol in
                    Item(
                        kind: "Symbol", icon: "number", title: symbol.name, detail: symbol.kind,
                        action: { [weak tab] in tab?.goTo(line: symbol.line) })
                }
            )
            if case .symbols(let now)? = Prefix(field.stringValue), let items = symbols?.items {
                showSymbols(items, now)
            }
        }
    }

    /// Lists the project's symbols as you type, from the language server of the file on screen, which knows the
    /// project through its index. An answer to what was typed before is dropped.
    private func listEverywhere(_ q: String) {
        guard let url = app.workbench.editor?.focusedContent?.fileURL else {
            setRows([], grouped: false, heading: String(localized: "Open a file of the project first"))
            return
        }
        guard !q.isEmpty else { return setRows([], grouped: false, heading: String(localized: "Type a name")) }
        let app = self.app, path = url.path
        let root = app.worktree(holding: path)?.path ?? url.deletingLastPathComponent().path
        symbolLoad?.cancel()
        let reading = readingSymbols()
        symbolLoad = Task { [weak self] in
            let found = await whileSlow(reading) {
                await app.quiet(LSPWorkspaceSymbols(root: root, path: path, query: q)) ?? []
            }
            guard let self, !Task.isCancelled, case .everywhere(let now)? = Prefix(field.stringValue), now == q else {
                return
            }
            let items = found.prefix(200).map { symbol in
                let file = symbol.path ?? path
                return Item(
                    kind: "Symbol", icon: "number", title: symbol.name,
                    detail: symbol.kind + " · " + String(file.dropFirst(root.count + 1)),
                    action: { app.workbench.open(TabURI.file(file, line: symbol.line)) })
            }
            setRows(
                Array(items), grouped: false,
                heading: items.isEmpty ? String(localized: "No symbols (the language server may need a build)") : nil)
        }
    }

    /// What says the symbols are being read, for `whileSlow` while the language server answers: once that has taken a
    /// second (a cold server), a heading with a spinner takes the rows' place. Until then the rows stay, and ↩ waits
    /// for the answer (`symbolLoad`) rather than open what was listed before.
    func readingSymbols() -> @MainActor () -> Void {
        let asked = field.stringValue
        return { [weak self] in
            guard let self, field.stringValue == asked else { return }
            setRows([], grouped: false, heading: Self.readingSymbols)
        }
    }
    /// The heading a spinner stands beside (`QuickOpenTable`).
    static let readingSymbols = String(localized: "Reading the symbols…")

    private func showSymbols(_ items: [Item], _ query: String) {
        let found = query.isEmpty ? items : items.filter { Self.wordScore($0.title, query) != nil }
        setRows(found, grouped: false, heading: found.isEmpty ? String(localized: "No symbols") : nil)
    }

    /// Returns a Markdown file's headings, which no language server lists. A `#` inside a code block isn't a heading.
    nonisolated static func headings(_ text: String) -> [CodeSymbol] {
        var out: [CodeSymbol] = [], fenced = false
        for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if line.hasPrefix("```") { fenced.toggle() }
            guard !fenced, line.hasPrefix("#") else { continue }
            let level = line.prefix { $0 == "#" }.count, rest = line.dropFirst(level)
            guard level <= 6, rest.hasPrefix(" ") else { continue }
            out.append(CodeSymbol(name: rest.trimmingCharacters(in: .whitespaces), kind: "h\(level)", line: i + 1))
        }
        return out
    }

    /// Lists what a built-in gives for what's typed after its character (`Contributions.quickPrefixes`, such as "#123"
    /// or "#login" for Issues' pull requests). Each row opens as the built-in says. The rows are only shown if the
    /// field still holds what they were asked for.
    func listPrefixed(_ term: String, _ rows: @escaping @MainActor (String) async -> [QuickItem]) {
        prefixedLoad?.cancel()
        let asked = field.stringValue
        prefixedLoad = Task { [weak self] in
            let items = await rows(term)
            guard let self, !Task.isCancelled, field.stringValue == asked else { return }
            setRows(
                items.map { Self.item($0) }, grouped: false,
                heading: items.isEmpty ? String(localized: "No matches") : nil)
        }
    }

    /// Adds the built-ins' sections (`QuickSection`) under ⌘P's own matches, once they are read, and keeps the row
    /// chosen meanwhile.
    func addSections(_ query: String, after own: [Item]) async {
        var more: [Item] = []
        for section in app.extensions.all.quickSections {
            more += await section.rows(query).map { Self.item($0, kind: section.heading) }
            guard !Task.isCancelled else { return }
        }
        guard !more.isEmpty else { return }
        let kept = own.isEmpty ? -1 : table.selectedRow
        setRows(own + more, grouped: true)
        if rows.indices.contains(kept), rows[kept].isItem {
            table.selectRowIndexes([kept], byExtendingSelection: false)
        }
    }

    struct Match: Sendable { let title: String, command: Bool }
    static func key(_ it: Item) -> Match { Match(title: it.title, command: it.kind == "Command") }
    /// Returns the 200 best matches for `q`, best first, as indices into `items` and then `files` (counted on from
    /// `items.count`). Files match by fuzzy path. Everything else matches by the words of its title, so "them" finds
    /// Color Theme, not random letters.
    nonisolated static func best(_ items: [Match], _ query: String, files: [ProjectFiles.FuzzyPath] = []) -> [Int] {
        let fq = ProjectFiles.fuzzyQuery(query)
        var scored = items.indices.compactMap { index in
            wordScore(items[index].title, query).map { (index, $0 + (items[index].command ? 2 : 0)) }
        }
        for (i, fuzzy) in files.enumerated() {
            if let score = ProjectFiles.fuzzyScore(fuzzy, fq) { scored.append((items.count + i, score)) }
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(200).map(\.0)
    }

    /// Scores a title. It matches when it contains the query, or when each query word starts a word of the title.
    nonisolated static func wordScore(_ title: String, _ query: String) -> Int? {
        let name = title.lowercased(), typed = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return 0 }
        if name.hasPrefix(typed) { return 100 }
        let words = name.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        if words.contains(where: { $0.hasPrefix(typed) }) { return 80 }
        if name.contains(typed) { return 60 }
        let parts = typed.split(separator: " ").map(String.init)
        return parts.count > 1 && parts.allSatisfy({ p in words.contains { $0.hasPrefix(p) } }) ? 40 : nil
    }

    struct Match: Sendable {
        let title: String, command: Bool
        var keywords: [String] = []
    }
    static func key(_ it: Item) -> Match {
        Match(title: it.title, command: it.kind == "Command", keywords: it.keywords)
    }
    /// Returns the 200 best matches for `q`, best first, as indices into `items` and then `files` (counted on from
    /// `items.count`). Files match by fuzzy path. Everything else matches by the words of its title, so "them" finds
    /// Color Theme, not random letters.
    nonisolated static func best(_ items: [Match], _ query: String, files: [ProjectFiles.FuzzyPath] = []) -> [Int] {
        let fq = ProjectFiles.fuzzyQuery(query)
        var scored = items.indices.compactMap { index in
            score(items[index], query).map { (index, $0) }
        }
        for (i, fuzzy) in files.enumerated() {
            if let score = ProjectFiles.fuzzyScore(fuzzy, fq) { scored.append((items.count + i, score)) }
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(200).map(\.0)
    }

    /// How well `item` matches `query`: by its title, or a step lower by its keywords read with its title ("split"
    /// finds New Terminal to the Right, "reopen last tab" Reopen Closed Tab). A command is a little ahead of the rest.
    nonisolated static func score(_ item: Match, _ query: String) -> Int? {
        let byKeyword =
            item.keywords.isEmpty
            ? nil : wordScore(([item.title] + item.keywords).joined(separator: " "), query).map { $0 - 20 }
        guard let best = [wordScore(item.title, query), byKeyword].compactMap({ $0 }).max() else { return nil }
        return best + (item.command ? 2 : 0)
    }
}
