import AppKit
import DesignKit
import EditorKit

/// A match of the words looked for in a table: its row among the file's and as shown, its column, and where in the
/// cell's value it is (UTF-16).
struct RowsMatch: Equatable, Sendable {
    let row: Int, shown: Int, column: Int, range: NSRange

    /// More matches than this aren't kept, as in the editor's find.
    static let most = 10_000

    /// Every match of `words` in the cells of `rows`, in the order shown: `order` is the rows' indexes in it.
    @concurrent static func all(of words: String, in rows: [[String]], order: [Int]) async -> [RowsMatch] {
        var all: [RowsMatch] = []
        for (shown, row) in order.enumerated() {
            if Task.isCancelled { return [] }
            for (column, cell) in rows[row].enumerated() {
                for range in ranges(of: words, in: cell) {
                    all.append(RowsMatch(row: row, shown: shown, column: column, range: range))
                    if all.count == most { return all }
                }
            }
        }
        return all
    }

    /// Where `words` are in a cell's value, in any case.
    static func ranges(of words: String, in cell: String) -> [NSRange] {
        let cell = cell as NSString
        var ranges: [NSRange] = [], from = 0
        while from < cell.length {
            let rest = NSRange(location: from, length: cell.length - from)
            let match = cell.range(of: words, options: .caseInsensitive, range: rest)
            guard match.length > 0 else { break }
            ranges.append(match)
            from = NSMaxRange(match)
        }
        return ranges
    }

    func isBefore(_ other: RowsMatch) -> Bool {
        (shown, column, range.location) < (other.shown, other.column, other.range.location)
    }
}

/// ⌘F in a table of text: every match is marked in its cell, all the rows stay, and ↩ / ⇧↩ or ⌘G / ⇧⌘G step through
/// the matches in the order shown, a row's cells left to right, each step choosing the match's row. When the rows or
/// their order change it looks again (`lookAgain`) and stays at its match.
/// Limit: a match past what a narrow column shows of a long value is out of sight; its row is chosen all the same.
@MainActor
final class RowsFind {
    private let grid: RowsGrid
    private var card: FindCard?
    private var words = ""
    private var found: [RowsMatch] = []
    /// The match stepped to last. Once it is gone (typed over), `at` is the place of the one after it.
    private var last: RowsMatch?
    private var at = 0, isAtMatch = false
    /// The search under way, off the main thread: a file that is only read may have millions of cells.
    private var searching: Task<Void, Never>?
    /// Whether that search goes to its first match, as new words do and rows that changed don't.
    private var goesToFirst = false

    init(_ grid: RowsGrid) { self.grid = grid }

    /// Edit › Find's items.
    func perform(_ action: NSFindPanelAction?) {
        if let card, !card.isHidden, action == .next || action == .previous { return step(next: action == .next) }
        let card = shownCard()
        card.begin(nil)
        // Opened again it still has the words it was closed with.
        if card.field.stringValue != words { search(card.field.stringValue) }
    }

    private func shownCard() -> FindCard {
        if let card { return card }
        let made = FindCard()
        made.onSearch = { [weak self] in self?.search($0) }
        made.onStep = { [weak self] in self?.step(next: $0) }
        made.onClose = { [weak self] in
            guard let self else { return }
            search("")
            grid.table.window?.makeFirstResponder(grid.table)
        }
        // Under the columns' names, which it would cover.
        let names = grid.table.headerView?.frame.height ?? 0
        made.float(
            in: grid.area, top: grid.scroll,
            inset: NSSize(width: Metrics.gapWide * 2, height: names + Metrics.gapWide))
        card = made
        return made
    }

    private func search(_ words: String) {
        self.words = words
        (found, last, at, isAtMatch, goesToFirst) = ([], nil, 0, false, true)
        grid.mark(words, at: nil)
        look()
    }

    /// The rows, or the order they are shown in, are others now.
    func lookAgain() { if !words.isEmpty { look() } }

    private func look() {
        searching?.cancel()
        searching = nil
        guard !words.isEmpty else { return showCount() }
        let words = words, rows = grid.rows, order = grid.order
        searching = Task { [weak self] in
            let found = await RowsMatch.all(of: words, in: rows, order: order)
            guard !Task.isCancelled, let self else { return }
            searching = nil
            take(found)
        }
    }

    private func take(_ matches: [RowsMatch]) {
        found = matches
        if let was = last {
            let shown = grid.order.firstIndex(of: was.row) ?? grid.order.count
            let now = RowsMatch(row: was.row, shown: shown, column: was.column, range: was.range)
            at = found.partitionPoint { $0.isBefore(now) }
            isAtMatch = found.indices.contains(at) && found[at] == now
            last = now
        }
        grid.mark(words, at: isAtMatch ? last : nil)
        showCount()
        if goesToFirst, !found.isEmpty { go(next: true) }
        goesToFirst = goesToFirst && grid.order.isEmpty   // it is blank until sorted
    }

    /// Goes to the next match or the one before, once a search under way is over. A cell typed in is left first, as the
    /// row it's in may go out of sight.
    private func step(next: Bool) {
        grid.commit()
        guard let searching else { return go(next: next) }
        Task { [weak self] in
            await searching.value
            self?.step(next: next)
        }
    }

    private func go(next: Bool) {
        guard !found.isEmpty else { return NSSound.beep() }
        let by = !next ? found.count - 1 : isAtMatch ? 1 : 0
        at = (at + by) % found.count
        isAtMatch = true
        let match = found[at]
        last = match
        grid.mark(words, at: match)
        show(match)
        showCount()
    }

    /// Chooses the match's row and scrolls to it, clear of the card, which stands over the first rows in view.
    /// Limit: the table's own first rows can't be scrolled out from under it.
    private func show(_ match: RowsMatch) {
        let table = grid.table, covered = (card?.fittingSize.height ?? 0) + Metrics.gapWide
        table.selectRowIndexes([match.shown], byExtendingSelection: false)
        table.scrollRowToVisible(max(0, match.shown - Int((covered / table.rowHeight).rounded(.up))))
        table.scrollRowToVisible(match.shown)
        table.scrollColumnToVisible(match.column)
    }

    private func showCount() {
        guard let card else { return }
        card.total = words.isEmpty ? -1 : found.count
        card.selected = isAtMatch ? at : -1
        guard found.count == RowsMatch.most else { return }
        card.show(
            count: isAtMatch
                ? String(localized: "\(at + 1) of \("\(found.count)+")") : String(localized: "\(found.count)+ found"),
            canStep: true)
    }
}
