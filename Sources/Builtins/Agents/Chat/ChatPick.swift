import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// The word at the caret that a list over the field completes: a slash command at the start of the message, after "@" a
/// file or folder, a symbol, a chat, the problems, the changes or a terminal, or after "#" an issue or a pull request.
struct ChatPick: Equatable {
    /// `skill`: a slash command or a skill in the middle of the message, for the agents that take one there.
    enum Kind { case command, skill, file, item }
    var kind: Kind, query: String
    /// The word with its sign, in UTF-16 units.
    var range: NSRange

    static func at(_ caret: Int, in text: String) -> ChatPick? {
        let all = text as NSString
        guard caret <= all.length else { return nil }
        let space = all.rangeOfCharacter(
            from: .whitespacesAndNewlines, options: .backwards, range: NSRange(location: 0, length: caret))
        let start = space.location == NSNotFound ? 0 : NSMaxRange(space)
        let range = NSRange(location: start, length: caret - start), word = all.substring(with: range)
        guard let sign = word.first else { return nil }
        switch sign {
        case "/" where start == 0:   // with more of them, a command in a folder ("/team/review")
            return ChatPick(kind: .command, query: String(word.dropFirst()), range: range)
        case "/" where !word.dropFirst().contains("/"):
            return ChatPick(kind: .skill, query: String(word.dropFirst()), range: range)
        case "$": return ChatPick(kind: .skill, query: word, range: range)   // part of the name, as Codex has it
        case "@": return ChatPick(kind: .file, query: String(word.dropFirst()), range: range)
        case "#": return ChatPick(kind: .item, query: String(word.dropFirst()), range: range)
        default: return nil
        }
    }

    /// One line of the list: what it's called, a word on it, and what goes in the field.
    struct Row: Equatable, Identifiable {
        var title: String, note: String, insert: String
        /// ↩ sends it as it is: nothing has to follow it.
        var runs = false
        var section: Section?, symbol = "doc"
        /// The chat it links to, and the text it stands for.
        var chat: String?, extra: ChatExtra?
        var id: String { (extra?.terminal ?? extra?.kind?.rawValue ?? "") + insert }
    }
    static let most = 50

    /// How near a command's name is to what's typed. A skill's counts with its sign ("$tidy", "/skill:tidy") and
    /// without it.
    private enum Nearness: Int { case same, begins, beginsAWord, within }
    private static func nearness(_ row: Row, _ query: String) -> Nearness? {
        let name = row.title.trimmingPrefix("/").lowercased(), query = query.lowercased()
        let names = [name, String(name.trimmingPrefix(/skill:|\$/))]
        if names.contains(query) { return .same }
        if names.contains(where: { $0.hasPrefix(query) }) { return .begins }
        if name.split(whereSeparator: { "/$:-_".contains($0) }).contains(where: { $0.hasPrefix(query) }) {
            return .beginsAWord
        }
        return name.contains(query) ? .within : nil
    }

    /// The commands that match what's typed, the nearest first.
    static func commands(_ all: [Row], _ query: String) -> [Row] {
        guard !query.isEmpty else { return Array(all.prefix(most)) }
        let ranked = all.enumerated().compactMap { place, row in
            nearness(row, query).map { (rank: $0.rawValue, place: place, row: row) }
        }
        return ranked.sorted { ($0.rank, $0.place) < ($1.rank, $1.place) }.prefix(most).map(\.row)
    }

    /// The row that is lit before ↑ ↓, which is the one ↩ takes. A command's only once a letter is typed, and when its
    /// name begins with what is: one the agent has and Kelp doesn't list goes as it is typed. In the middle of a
    /// message "/" lights none, as it may begin a path ("Put it in /docs"). A number after "#" lights its own row
    /// alone.
    func lit(in rows: [Row]) -> Int? {
        guard let first = rows.first else { return nil }
        switch kind {
        case .file: return 0
        case .item: return Int(query).map { number in rows.firstIndex { $0.extra?.number == number } } ?? 0
        case .skill where !query.hasPrefix("$"): return nil
        case .command, .skill:
            let name = query.trimmingPrefix("$").lowercased()
            guard !name.isEmpty, let nearness = Self.nearness(first, query) else { return nil }
            return nearness == .same || nearness == .begins && !AgentCommands.isUnlisted(name) ? 0 : nil
        }
    }

    /// The folders that `paths` are in, each with a "/" at its end.
    static func folders(of paths: [String]) -> [String] {
        var found: Set<Substring> = []
        for path in paths {
            var folder = path[...]
            while let slash = folder.utf8.dropLast().lastIndex(of: UInt8(ascii: "/")) {
                folder = folder[...slash]
                guard found.insert(folder).inserted else { break }   // and so are those it is in
            }
        }
        return found.map(String.init).sorted()
    }
    private static func isFolder(_ path: String) -> Bool { path.utf8.last == UInt8(ascii: "/") }

    /// The project's files and folders that match, best first, as Quick Open ranks files. Until a "/" is typed, the
    /// folders stand after the best files, so ↩ takes the file it always did.
    static func files(
        _ paths: [String], _ fuzzy: [ProjectFiles.FuzzyPath], _ query: String, to agent: String?
    ) -> [Row] {
        let query = ProjectFiles.fuzzyQuery(query)
        let found = fuzzy.enumerated().compactMap { place, path in
            ProjectFiles.fuzzyScore(path, query).map { (score: $0, place: place) }
        }
        var best = found.sorted { ($0.score, $1.place) > ($1.score, $0.place) }.map { paths[$0.place] }
        if !query.isEmpty, !query.contains("/") {
            let folders = best.filter(isFolder)
            best.removeAll(where: isFolder)
            best.insert(contentsOf: folders.prefix(fewFolders), at: min(fewFiles - fewFolders, best.count))
            best += folders.dropFirst(fewFolders)
        }
        return best.prefix(most).map { found in
            let path = found as NSString
            if Bot.id(ofAgent: agent) != nil {   // it may see no file here, so its text goes along
                let extra = ChatExtra(word: "@" + (path as String), kind: .file)
                return Row(
                    title: path.lastPathComponent, note: path.deletingLastPathComponent, insert: extra.word + " ",
                    section: .files, extra: extra)
            }
            return Row(
                title: path.lastPathComponent, note: path.deletingLastPathComponent,
                insert: ChatDraft.mention(found, to: agent) + " ", section: .files,
                symbol: isFolder(found) ? "folder" : "doc")
        }
    }
}

/// What the list over the field shows, and the row that is lit in it.
@MainActor
@Observable
final class ChatPicker {
    private(set) var rows: [ChatPick.Row] = []
    private(set) var pick: ChatPick?
    /// The row that ↩ takes, not the one under the pointer, which may rest there. nil: ↩ sends the message as it is
    /// typed, and only ⇥ takes the first.
    private(set) var chosen: Int?
    @ObservationIgnored private let model: ChatModel
    /// The word whose list ⎋ closed: it stays closed until another word is typed.
    @ObservationIgnored private var closed: Int?
    @ObservationIgnored private var search: Task<Void, Never>?
    @ObservationIgnored private var files: (paths: [String], fuzzy: [ProjectFiles.FuzzyPath])?
    /// The symbols last found. While the next letter's are looked for, those of them that match stay in the list.
    @ObservationIgnored private var symbols: [ChatPick.Row] = []

    /// `edits`: it is for the message being changed (`ChatEditBox`).
    init(model: ChatModel, edits: Bool = false) { (self.model, self.edits) = (model, edits) }
    private let edits: Bool
    var isOpen: Bool { !rows.isEmpty }
    /// The face of the bot a row names.
    func face(_ row: ChatPick.Row) -> NSImage? {
        row.extra?.bot.flatMap { model.app.catalog.icon(Bot(id: $0, name: "").agent, size: Metrics.iconSlot) }
    }

    func typed(_ text: String, caret: Int) {
        let next = ChatPick.at(caret, in: text)
        if next?.range.location != closed { closed = nil }
        guard let next, closed == nil, !model.waitsForAnswer else { return hide() }
        guard next != pick else { return }
        // Read again for each "@": the agent makes files as it goes.
        if pick?.kind != next.kind { (files, symbols, rows) = (nil, [], []) }
        pick = next
        if next.kind == .command || next.kind == .skill {   // ↩ may come before they are read again
            rows = ChatPick.commands(rows, next.query)
            chosen = next.lit(in: rows)
        }
        search?.cancel()
        search = Task {
            let found = await rows(for: next)
            guard !Task.isCancelled else { return }
            (rows, chosen) = (found, next.lit(in: found))
            guard next.kind == .file else { return }
            // They come after the rest, because a language server may take its time.
            let symbols = await model.symbolsToMention(next.query)
            guard !Task.isCancelled, symbols != self.symbols else { return }
            self.symbols = symbols
            let all = await rows(for: next)
            guard !Task.isCancelled else { return }
            let taken = chosen.flatMap { rows.indices.contains($0) ? rows[$0].id : nil }
            (rows, chosen) = (all, all.firstIndex { $0.id == taken } ?? 0)
        }
    }

    private func rows(for pick: ChatPick) async -> [ChatPick.Row] {
        switch pick.kind {
        case .command, .skill:
            return ChatPick.commands(await model.commands(anywhere: pick.kind == .skill), pick.query)
        case .file:
            if files == nil, let workspace = model.workspace {
                var paths = model.app.latest(FilesEvent.self, workspace)?.paths ?? []
                if paths.isEmpty { paths = await model.app.quiet(FilesList(id: workspace)) ?? [] }
                let listed = paths, isBot = model.isBot   // sent a file's text, and a folder has none
                files = await Task.detached {
                    let all = isBot ? listed : listed + ChatPick.folders(of: listed)
                    return (all, all.map(ProjectFiles.FuzzyPath.init))
                }.value
            }
            let agent = model.session?.agent, (paths, fuzzy) = files ?? ([], [])
            let found = await Task.detached { ChatPick.files(paths, fuzzy, pick.query, to: agent) }.value
            return ChatPick.mentions(
                bots: model.botsToMention(), pages: model.pagesToMention(), files: found, symbols: symbols,
                chats: model.chatsToMention(),
                project: model.projectToMention(),
                pick.query)
        case .item: return model.itemsToMention(pick.query)
        }
    }

    /// Moves the chosen row, round at the ends.
    func move(_ by: Int) { chosen = ((chosen ?? (by > 0 ? -1 : 0)) + by + rows.count) % max(1, rows.count) }
    /// A row was put in the field.
    func took(_ row: ChatPick.Row) {
        close()
        model.mentioned(row, inEdit: edits)
    }
    /// Closes the list for the word it's about.
    func close() {
        closed = pick?.range.location
        hide()
    }
    private func hide() {
        search?.cancel()
        guard pick != nil || !rows.isEmpty else { return }
        (pick, rows) = (nil, [])
    }
}

/// The list over the message field.
struct ChatPickList: View {
    let picker: ChatPicker
    let take: (ChatPick.Row) -> Void
    @State private var hovered: Int?
    private static let shown: CGFloat = 8, shownInSections: CGFloat = 13

    var body: some View {
        let titled = Set(picker.rows.map(\.section)).count > 1 ? titled : [:]
        let shown = titled.isEmpty ? Self.shown : Self.shownInSections
        let height = min(CGFloat(picker.rows.count + titled.count), shown) * Metrics.rowSection + 2 * Metrics.gapTight
        ScrollViewReader { scroll in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(picker.rows.enumerated()), id: \.element.id) { place, row in
                        if let title = titled[place] {
                            Text(verbatim: title).sectionTitle().padding(.horizontal, Metrics.gapWide)
                                .frame(maxWidth: .infinity, minHeight: Metrics.rowSection, alignment: .leading)
                        }
                        line(row)
                            .rowPlate(hovered: place == hovered, selected: place == picker.chosen)
                            .contentShape(Rectangle())
                            .onHover { hovered = $0 ? place : hovered == place ? nil : hovered }
                            .onTapGesture { take(row) }
                            .accessibilityAddTraits(.isButton)
                    }
                }
                .padding(Metrics.gapTight)
            }
            .onChange(of: picker.chosen) { _, place in
                if let place, picker.rows.indices.contains(place) { scroll.scrollTo(picker.rows[place].id) }
            }
        }
        .frame(height: height)
        .floatingCard()
    }

    /// The sections' titles, by the place of the row each stands over.
    private var titled: [Int: String] {
        let rows = picker.rows
        return rows.indices.reduce(into: [:]) { titles, place in
            if place == 0 || rows[place].section != rows[place - 1].section {
                titles[place] = rows[place].section?.title
            }
        }
    }

    private func title(_ row: ChatPick.Row) -> some View {
        Text(verbatim: row.title).font(.chat(TextSize.row, weight: .medium)).lineLimit(1)
    }

    private func words(_ row: ChatPick.Row) -> some View {
        HStack(spacing: Metrics.gapWide) {
            title(row).layoutPriority(1)
            Spacer(minLength: Metrics.inset)
            Text(verbatim: row.note).foregroundStyle(.secondary).lineLimit(1)
                .truncationMode(row.section == .files || row.section == .symbols ? .head : .tail)
        }
    }

    private func line(_ row: ChatPick.Row) -> some View {
        HStack(spacing: Metrics.gapWide) {
            if let face = picker.face(row) {
                Image(nsImage: face)
            } else if picker.pick?.kind == .file || picker.pick?.kind == .item {
                SymbolIcon(row.symbol).foregroundStyle(.secondary).frame(width: Metrics.iconSlot)
            }
            if row.extra?.number == nil {
                words(row)
            } else {   // a long title takes the whole line in a narrow pane, rather than leave its note one letter
                ViewThatFits(in: .horizontal) {
                    words(row)
                    title(row).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .font(.chat(TextSize.row))
        .padding(.horizontal, Metrics.gapWide).frame(height: Metrics.rowSection)
    }
}
