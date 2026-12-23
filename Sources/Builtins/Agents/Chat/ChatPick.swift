import Core
import DesignKit
import KelpKit
import SwiftUI

/// The word at the caret that a list over the field completes: a slash command at the start of the message, or a file
/// after "@".
struct ChatPick: Equatable {
    enum Kind { case command, file }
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
        case "/" where start == 0 && !word.dropFirst().contains("/"):   // "/Users/me" is a path
            return ChatPick(kind: .command, query: String(word.dropFirst()), range: range)
        case "@": return ChatPick(kind: .file, query: String(word.dropFirst()), range: range)
        default: return nil
        }
    }

    /// One line of the list: what it's called, a word on it, and what goes in the field.
    struct Row: Equatable, Identifiable {
        var title: String, note: String, insert: String
        /// ↩ sends it as it is: nothing has to follow it.
        var runs = false
        var id: String { insert }
    }
    static let most = 50

    /// The commands whose name starts with what's typed, then those with it at the start of a word, then anywhere.
    static func commands(_ all: [Row], _ query: String) -> [Row] {
        guard !query.isEmpty else { return Array(all.prefix(most)) }
        let ranked = all.enumerated().compactMap { place, row -> (rank: Int, place: Int, row: Row)? in
            let name = row.title.drop { "/$".contains($0) }.lowercased(), query = query.lowercased()
            if name.hasPrefix(query) { return (0, place, row) }
            let words = name.split { ":-_".contains($0) }
            if words.contains(where: { $0.hasPrefix(query) }) {
                return (1, place, row)
            }
            return name.contains(query) ? (2, place, row) : nil
        }
        return ranked.sorted { ($0.rank, $0.place) < ($1.rank, $1.place) }.prefix(most).map(\.row)
    }

    /// The project's files that match, best first, as Quick Open ranks them.
    static func files(
        _ paths: [String], _ fuzzy: [ProjectFiles.FuzzyPath], _ query: String, to agent: String?
    ) -> [Row] {
        let query = ProjectFiles.fuzzyQuery(query)
        let found = fuzzy.enumerated().compactMap { place, path in
            ProjectFiles.fuzzyScore(path, query).map { (score: $0, place: place) }
        }
        return found.sorted { ($0.score, $1.place) > ($1.score, $0.place) }.prefix(most).map { found in
            let path = paths[found.place] as NSString
            return Row(
                title: path.lastPathComponent, note: path.deletingLastPathComponent,
                insert: ChatDraft.mention(path as String, to: agent) + " ")
        }
    }
}

/// What the list over the field shows, and the row ↩ takes.
@MainActor
@Observable
final class ChatPicker {
    private(set) var rows: [ChatPick.Row] = []
    private(set) var pick: ChatPick?
    var chosen = 0
    @ObservationIgnored private let model: ChatModel
    /// The word whose list ⎋ closed: it stays closed until another word is typed.
    @ObservationIgnored private var closed: Int?
    @ObservationIgnored private var search: Task<Void, Never>?
    @ObservationIgnored private var files: (paths: [String], fuzzy: [ProjectFiles.FuzzyPath])?

    init(model: ChatModel) { self.model = model }
    var isOpen: Bool { !rows.isEmpty }

    func typed(_ text: String, caret: Int) {
        let next = ChatPick.at(caret, in: text)
        if next?.range.location != closed { closed = nil }
        guard let next, closed == nil, !model.waitsForAnswer else { return hide() }
        guard next != pick else { return }
        if pick?.kind != next.kind { files = nil }   // read again for each "@": the agent makes files as it goes
        pick = next
        search?.cancel()
        search = Task {
            let found = await rows(for: next)
            guard !Task.isCancelled else { return }
            (rows, chosen) = (found, 0)
        }
    }

    private func rows(for pick: ChatPick) async -> [ChatPick.Row] {
        switch pick.kind {
        case .command: return ChatPick.commands(await model.commands(), pick.query)
        case .file:
            if files == nil, let workspace = model.session?.worktreeId {
                var paths = model.app.latest(FilesEvent.self, workspace)?.paths ?? []
                if paths.isEmpty { paths = await model.app.quiet(FilesList(id: workspace)) ?? [] }
                let all = paths
                files = (all, await Task.detached { all.map(ProjectFiles.FuzzyPath.init) }.value)
            }
            guard let files else { return [] }
            let agent = model.session?.agent
            return await Task.detached { ChatPick.files(files.paths, files.fuzzy, pick.query, to: agent) }.value
        }
    }

    /// Moves the chosen row, round at the ends.
    func move(_ by: Int) { chosen = (chosen + by + rows.count) % max(1, rows.count) }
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
    private static let shown: CGFloat = 8

    var body: some View {
        let height = min(CGFloat(picker.rows.count), Self.shown) * Metrics.rowSection + 2 * Metrics.gapTight
        ScrollViewReader { scroll in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(picker.rows.enumerated()), id: \.element.id) { place, row in
                        line(row, chosen: place == picker.chosen)
                            .contentShape(Rectangle())
                            .onHover { if $0 { picker.chosen = place } }
                            .onTapGesture { take(row) }
                            .accessibilityAddTraits(.isButton)
                    }
                }
                .padding(Metrics.gapTight)
            }
            .onChange(of: picker.chosen) { _, place in
                if picker.rows.indices.contains(place) { scroll.scrollTo(picker.rows[place].id) }
            }
        }
        .frame(height: height)
        .floatingCard()
    }

    private func line(_ row: ChatPick.Row, chosen: Bool) -> some View {
        HStack(spacing: Metrics.gapWide) {
            if picker.pick?.kind == .file { Image(systemName: "doc").foregroundStyle(.secondary) }
            Text(verbatim: row.title).font(.ui(TextSize.row, weight: .medium)).lineLimit(1).layoutPriority(1)
            Spacer(minLength: Metrics.inset)
            Text(verbatim: row.note).foregroundStyle(.secondary).lineLimit(1)
                .truncationMode(picker.pick?.kind == .file ? .head : .tail)
        }
        .font(.ui(TextSize.row))
        .padding(.horizontal, Metrics.gapWide).frame(height: Metrics.rowSection)
        .rowPlate(hovered: false, selected: chosen)
    }
}
