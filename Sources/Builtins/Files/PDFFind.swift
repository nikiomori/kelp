import AppKit
import DesignKit
import PDFKit

/// ⌘F in a PDF, which PDFKit's view doesn't answer: the find card floats over the document, every match in sight is
/// marked, and ⌘G / ⇧⌘G step through them, from the page being read on.
@MainActor
final class PDFFind {
    private weak var pdf: LinkedPDFView?
    private(set) var card: FindCard?
    private(set) var found: [PDFWords.Match] = []
    /// The match stepped to, -1 for none.
    private var at = -1
    private var words: PDFWords?
    /// The search on its way (tests wait for it).
    private(set) var searching: Task<Void, Never>?
    /// More than this isn't counted, as on a web page (`WebFind`).
    static let most = 1000
    private var isMore = false

    init(_ pdf: LinkedPDFView) { self.pdf = pdf }

    func perform(_ action: NSFindPanelAction?) {
        switch action {
        case .next?: step(next: true)
        case .previous?: step(next: false)
        case .setFindString?: begin(pdf?.currentSelection?.string)
        default: begin(nil)
        }
    }

    private func begin(_ needle: String?) {
        guard let card = card ?? made() else { return NSSound.beep() }
        let words = card.field.stringValue
        card.begin(needle)
        // Closed and opened again, the card still has its words, and what they found was let go of.
        if found.isEmpty, card.field.stringValue == words { search(words) }
    }

    private func made() -> FindCard? {
        guard let pdf, let over = pdf.superview else { return nil }
        let card = FindCard()
        card.onSearch = { [weak self] in self?.search($0) }
        card.onStep = { [weak self] in self?.step(next: $0) }
        card.onClose = { [weak self] in
            guard let self else { return }
            clear()
            self.pdf?.window?.makeFirstResponder(self.pdf)
        }
        card.float(in: over, top: pdf)
        self.card = card
        return card
    }

    // MARK: the search

    /// Looks for `needle` in every page. With `goes` it shows the first match from the last one shown on, so typing a
    /// longer word stays where it is, or from the page being read.
    func search(_ needle: String, goes: Bool = true) {
        guard let pdf, !needle.isEmpty else { return clear() }
        searching?.cancel()
        let words = words ?? PDFWords(pdf.bytes)
        self.words = words
        searching = Task { [weak self] in
            let found = await words.find(needle, most: Self.most)
            if !Task.isCancelled { self?.take(found, goes: goes) }
        }
    }

    private func clear() {
        searching?.cancel()
        (found, at) = ([], -1)
        mark()
    }

    /// The document was made again: what was looked for is looked for in the new one, whose page stays as it is.
    func again() {
        words = nil
        found = []   // places in the old one
        if let card, !card.isHidden { search(card.field.stringValue, goes: false) }
    }

    private func take(_ all: [PDFWords.Match], goes: Bool) {
        var from = PDFWords.Match(page: 0, range: NSRange(location: 0, length: 0))
        if found.indices.contains(at) {
            from = found[at]
        } else if let page = pdf?.currentPage, let document = pdf?.document {
            from.page = document.index(for: page)
        }
        isMore = all.count > Self.most
        found = Array(all.prefix(Self.most))
        if goes {
            let next = found.firstIndex { ($0.page, $0.range.location) >= (from.page, from.range.location) }
            at = next ?? min(0, found.count - 1)   // past the last one, the first
            showMatch()
        } else {
            at = min(at, found.count - 1)
        }
        count()
        mark()
    }

    private func count() {
        guard let card, !card.field.stringValue.isEmpty else { return }
        if isMore { return card.show(count: String(localized: "\(Self.most)+ found"), canStep: true) }
        (card.total, card.selected) = (found.count, at)
    }

    // MARK: the matches

    private func step(next: Bool) {
        guard let card, !card.isHidden else { return begin(nil) }
        guard !found.isEmpty else { return NSSound.beep() }
        at = next ? (at + 1) % found.count : (max(at, 0) - 1 + found.count) % found.count
        showMatch()
        count()
        mark()
    }

    /// Selects the match stepped to, so ⌘C copies it once the card is closed, and brings it in sight.
    private func showMatch() {
        guard found.indices.contains(at), let selection = selection(found[at]) else { return }
        selection.color = .selectedTextBackgroundColor   // it would be grey while the card has the keys
        pdf?.setCurrentSelection(selection, animate: false)
        pdf?.scrollSelectionToVisible(nil)
    }

    /// Marks the other matches on the pages in sight, and again as others come in sight: to lay out the text of every
    /// page with a match would hold the window in a long document.
    func mark() {
        guard let pdf, let document = pdf.document else { return }
        guard !found.isEmpty else {
            if pdf.highlightedSelections != nil { pdf.highlightedSelections = nil }
            return
        }
        let pages = Set(pdf.visiblePages.map { document.index(for: $0) })
        let marks = found.indices.filter { $0 != at && pages.contains(found[$0].page) }
            .compactMap { selection(found[$0]) }
        for mark in marks { mark.color = .findHighlightColor }
        pdf.highlightedSelections = marks
    }

    private func selection(_ match: PDFWords.Match) -> PDFSelection? {
        pdf?.document?.page(at: match.page)?.selection(for: match.range)
    }
}

/// The words of a PDF, read off the main thread from a document of its own: PDFKit draws the one on screen there, and
/// the two can't share it.
/// Limit: a PDF opened with a password stays locked here, so nothing is found in it.
actor PDFWords {
    struct Match: Equatable, Sendable { var page: Int, range: NSRange }

    private let bytes: Data
    private lazy var document = PDFDocument(data: bytes)

    init(_ bytes: Data) { self.bytes = bytes }

    /// The places of `needle` in any case, page after page, until there are more than `most`. A line may end between
    /// two of its words.
    func find(_ needle: String, most: Int) -> [Match] {
        let pattern = needle.split(whereSeparator: \.isWhitespace)
            .map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "\\s+")
        guard let document, !pattern.isEmpty else { return [] }
        var found: [Match] = []
        for index in 0..<document.pageCount {
            guard !Task.isCancelled, found.count <= most else { break }
            autoreleasepool {
                let text = (document.page(at: index)?.string ?? "") as NSString
                var rest = NSRange(location: 0, length: text.length)
                while case let match = text.range(of: pattern, options: Self.options, range: rest), match.length > 0 {
                    found.append(Match(page: index, range: match))
                    rest = NSRange(location: NSMaxRange(match), length: text.length - NSMaxRange(match))
                }
            }
        }
        return found
    }
    private static let options: NSString.CompareOptions = [.regularExpression, .caseInsensitive]
}
