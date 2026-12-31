import AppKit
import DesignKit
import SwiftUI

/// A table in an answer. Its columns are as wide as their words while there is room for all. Where there isn't, the
/// widest give way first, none below its longest word, and a table that is too wide even so scrolls sideways.
struct ChatTable: View {
    let rows: [[AttributedString]], files: [String: URL], code: Color, needle: String

    var body: some View {
        let count = rows.map(\.count).max() ?? 0
        ViewThatFits(in: .horizontal) {
            ChatColumns(count: count) { cells(count) }
            ChatSideways {
                ChatColumns(count: count, most: ChatText.of(Metrics.wordsRoom)) { cells(count) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, Metrics.gap)
        .blockTools(copy: String(localized: "Copy Table")) { Self.cells(rows) }
    }

    /// The table with a tab between cells, which a spreadsheet pastes as cells.
    static func cells(_ rows: [[AttributedString]]) -> String {
        rows.map { row in
            row.map { String($0.characters).split(whereSeparator: \.isWhitespace).joined(separator: " ") }
                .joined(separator: "\t")
        }.joined(separator: "\n")
    }

    /// Row by row, with the line under each but the last.
    private func cells(_ count: Int) -> some View {
        ForEach(0..<max(0, rows.count * (count + 1) - 1), id: \.self) { index in
            let (row, column) = index.quotientAndRemainder(dividingBy: count + 1)
            if column == count {   // the one under the head is stronger
                Divider().overlay(row == 0 ? Color(nsColor: .tertiaryLabelColor) : .clear)
            } else if column < rows[row].count {
                ChatCell(
                    words: AnswerWords(
                        text: rows[row][column], files: files, code: code, needle: needle, bold: row == 0))
            } else {
                Color.clear.frame(width: 0, height: 0)
            }
        }
    }
}

/// A cell, which is measured when its own words change: a table grows word by word while it is written.
struct ChatCell: View {
    let words: AnswerWords
    /// How many were measured, for tests.
    static var measured = 0

    var body: some View {
        words.layoutValue(key: ChatColumns.Least.self, value: Self.least(words.text, bold: words.bold))
    }

    /// How wide its longest word is. A number keeps its unit beside it. A path or a name longer than 16 letters may
    /// break after them, and so may the words of a script without spaces after four.
    static func least(_ text: AttributedString, bold: Bool) -> CGFloat {
        measured += 1
        let styled = NSMutableAttributedString()
        for run in text.runs {
            let intent = run.inlinePresentationIntent ?? [], strong = intent.contains(.stronglyEmphasized)
            let font: NSFont =
                intent.contains(.code)
                ? .chatMono(TextSize.row)
                : .chat(TextSize.reading, weight: strong ? .bold : bold ? .semibold : .regular)
            styled.append(NSAttributedString(string: String(text[run.range].characters), attributes: [.font: font]))
        }
        let all = styled.string, line = CTLineCreateWithAttributedString(styled)
        let isNumber = all.contains(where: \.isNumber) && all.count(where: \.isLetter) <= 4
        let words = isNumber ? [all[...]] : all.split(whereSeparator: \.isWhitespace)
        return words.map { word in
            let whole = word.prefix(word.unicodeScalars.contains(where: hasNoSpaces) ? 4 : 16)
            let range = NSRange(whole.startIndex..<whole.endIndex, in: all)
            let from = CTLineGetOffsetForStringIndex(line, range.location, nil)
            return abs(CTLineGetOffsetForStringIndex(line, NSMaxRange(range), nil) - from).rounded(.up) + 1
        }.max() ?? 0
    }

    /// Of Chinese, Japanese, Thai, Lao, Burmese or Khmer.
    private static func hasNoSpaces(_ letter: Unicode.Scalar) -> Bool {
        switch letter.value {
        case 0xE00...0xEFF, 0x1000...0x109F, 0x1780...0x17FF, 0x2E80...0xA4CF, 0xF900...0xFAFF, 0x20000...0x3FFFF: true
        default: false
        }
    }
}

/// The cells of a table row by row, and after each row but the last the line under it.
struct ChatColumns: Layout {
    let count: Int
    /// How wide a column gets in a scroll view, which gives the table all the width it wants.
    var most: CGFloat?

    /// The narrowest a cell may get.
    struct Least: LayoutValueKey { static let defaultValue: CGFloat = 0 }
    struct Column { var natural: CGFloat = 0, least: CGFloat = 0 }

    func makeCache(subviews: Subviews) -> [Column] {
        var columns = Array(repeating: Column(), count: count)
        for (index, view) in subviews.enumerated() where index % (count + 1) < count {
            let column = index % (count + 1), natural = view.sizeThatFits(.unspecified).width.rounded(.up)
            columns[column].natural = max(columns[column].natural, natural)
            columns[column].least = max(columns[column].least, min(view[Least.self], natural))
        }
        return columns
    }

    /// How wide `columns` get in `width`, and how far apart they stand. The widest are cut to one width, the greatest
    /// with which all fit; they stand closer only where their longest words need it.
    static func fit(_ columns: [Column], in width: CGFloat) -> (widths: [CGFloat], gap: CGFloat) {
        let between = CGFloat(columns.count - 1), least = columns.map(\.least).reduce(0, +)
        let gap = least + between * Metrics.pageInset <= width ? Metrics.pageInset : Metrics.inset
        func widths(_ most: Int) -> [CGFloat] { columns.map { max($0.least, min($0.natural, CGFloat(most))) } }
        var fits = 0, most = columns.map { Int($0.natural) }.max() ?? 0
        while fits < most {
            let middle = (fits + most + 1) / 2
            if widths(middle).reduce(0, +) + between * gap <= width { fits = middle } else { most = middle - 1 }
        }
        return (widths(fits), gap)
    }

    private func fit(_ columns: [Column], in width: CGFloat?) -> (widths: [CGFloat], gap: CGFloat) {
        guard let most else { return Self.fit(columns, in: width ?? 0) }
        return (columns.map { max($0.least, min($0.natural, most)) }, Metrics.pageInset)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [Column]) -> CGSize {
        let (widths, gap) = fit(cache, in: proposal.width)
        let width = widths.reduce(0, +) + CGFloat(count - 1) * gap
        // Whether it fits is all that is asked, so no cell is measured at a width it won't have.
        guard most != nil || proposal.width != nil else { return CGSize(width: width, height: 0) }
        return CGSize(width: width, height: frames(widths, gap, subviews).last?.maxY ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [Column]) {
        let (widths, gap) = fit(cache, in: bounds.width)
        for (view, frame) in zip(subviews, frames(widths, gap, subviews)) {
            let at = CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY)
            view.place(at: at, proposal: ProposedViewSize(width: frame.width, height: nil))
        }
    }

    private func frames(_ widths: [CGFloat], _ gap: CGFloat, _ subviews: Subviews) -> [CGRect] {
        var frames: [CGRect] = [], y: CGFloat = 0
        for first in stride(from: 0, to: subviews.count, by: count + 1) {
            let height =
                widths.enumerated().map { column, width in
                    subviews[first + column].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
                }.max() ?? 0
            var x: CGFloat = 0
            for width in widths {
                frames.append(CGRect(x: x, y: y, width: width, height: height))
                x += width + gap
            }
            y += height + Metrics.gapWide
            frames.append(CGRect(x: 0, y: y, width: x - gap, height: 1))
            y += 1 + Metrics.gapWide
        }
        return Array(frames.prefix(subviews.count))
    }
}
