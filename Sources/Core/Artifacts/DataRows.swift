import Foundation

/// One page, many copies (Canva's Bulk Create, Remotion's dataset render): an element takes a column of a CSV file
/// beside the page, `data-field="clients.csv:name"` (its text, or a picture's `src`), and the page is shown and
/// exported once a row.
public enum DataRows {
    /// The rows of a CSV file (`CSVText`), the first being the names, without those that have nothing in them.
    public static func parse(_ text: String) -> [[String]] {
        CSVText(text).rows.filter { !$0.allSatisfy(\.isEmpty) }
    }

    /// `rows` as CSV split by `separator`, a cell quoted when it holds one, a quote or a line break.
    public static func write(_ rows: [[String]], separator: Character = ",") -> String {
        rows.map { CSVText.line($0, separator) + "\n" }.joined()
    }

    /// The CSV files the page's elements take columns of, in the order they first appear.
    public static func files(in html: String) -> [String] {
        var seen: [String] = []
        for match in html.matches(of: /\sdata-field="([^":]+):[^"]*"/) where !seen.contains(String(match.output.1)) {
            seen.append(String(match.output.1))
        }
        return seen
    }

    /// `html` with row `row` (1 is the first after the names) of `tables` in each element that takes a column: its
    /// text, or a picture's `src`, as the page shows it live (`kelpRow`). A row past the end is the last.
    public static func fill(_ html: String, row: Int, tables: [String: [[String]]]) -> String {
        var out = html, from = 0
        while let match = out[out.index(out.startIndex, offsetBy: from)...].firstMatch(
            of: /<([a-zA-Z][\w-]*)\b[^>]*?\sdata-field="([^":]+):([^"]*)"[^>]*>/)
        {
            let tag = match.range, at = out.distance(from: out.startIndex, to: tag.lowerBound)
            from = out.distance(from: out.startIndex, to: tag.upperBound)
            guard let table = tables[String(match.output.2)], table.count > 1,
                let column = table[0].firstIndex(of: String(match.output.3))
            else { continue }
            let cells = table[min(max(row, 1), table.count - 1)], value = column < cells.count ? cells[column] : ""
            if match.output.1.lowercased() == "img" {
                let src = #" src=""# + BoardEdit.escape(value).replacingOccurrences(of: "\"", with: "&quot;") + "\""
                var opening = String(out[tag]).replacing(/\ssrc="[^"]*"/, with: "")
                opening.insert(
                    contentsOf: src, at: opening.index(opening.startIndex, offsetBy: match.output.1.count + 1))
                out.replaceSubrange(tag, with: opening)
                from = at + opening.count
            } else if let whole = BoardEdit.elementRange(out, tag: tag),
                let close = out[..<whole.upperBound].range(of: "</", options: .backwards),
                close.lowerBound >= tag.upperBound
            {
                let text = BoardEdit.escape(value)
                out.replaceSubrange(tag.upperBound..<close.lowerBound, with: text)
                from += text.count
            }
        }
        return out
    }

    /// A file name made of a row's first cell, without what a folder can't hold (`a/b` is `ab`); `row-7` without one.
    public static func name(_ row: [String], index: Int) -> String {
        let cleaned = (row.first ?? "").components(separatedBy: CharacterSet(charactersIn: "/\\:?*\"<>|"))
            .joined().trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "row-\(index)" : String(cleaned.prefix(80))
    }
}
