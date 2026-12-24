import SwiftMarkdown

extension MarkdownHTML {
    /// A table is its words in columns: thin lines between the rows, a stronger one under the head, the first column in
    /// line with the text around it.
    static let tableCSS = """
        table{border-collapse:collapse;display:block;width:max-content;max-width:100%;overflow:auto;
        font-variant-numeric:tabular-nums}
        th,td{padding:.55em 1.5em .55em 0;border-bottom:1px solid var(--border);text-align:left;vertical-align:top}
        th:last-child,td:last-child{padding-right:0}
        th{font-weight:600;border-bottom-color:color-mix(in srgb,var(--fg) 30%,var(--bg))}
        tbody tr:last-child>td{border-bottom:0}
        """
}

extension HTMLWriter {
    mutating func visitTable(_ table: Table) -> String {
        let aligns = table.columnAlignments.map { align -> String in
            switch align {
            case .left: " style=\"text-align:left\""
            case .center: " style=\"text-align:center\""
            case .right: " style=\"text-align:right\""
            case nil: ""
            }
        }
        var html = "<table>\n<thead>\n\(row(table.head, "th", aligns))\n</thead>\n"
        let body = table.body.children.map { row($0, "td", aligns) }
        if !body.isEmpty { html += "<tbody>\n\(body.joined(separator: "\n"))\n</tbody>\n" }
        return html + "</table>"
    }

    /// Writes a row with a cell for each column. A cell the row lacks is written empty.
    private mutating func row(_ row: Markup, _ tag: String, _ aligns: [String]) -> String {
        let cells = Array(row.children)
        let html = aligns.indices.map { column -> String in
            let html = column < cells.count ? inlines(cells[column].children) : ""
            return "<\(tag)\(aligns[column])\(staysWhole(html) ? " nowrap" : "")>\(html)</\(tag)>"
        }
        return "<tr>\(html.joined())</tr>"
    }

    /// Whether a cell is kept on one line: a phone number, a date or a name broken in two is hard to read, and a table
    /// too wide for the page scrolls.
    private func staysWhole(_ html: String) -> Bool {
        let words = stripTags(html)
        return words.count <= 24 && words.contains { $0 == " " || $0 == "-" }
    }
}
