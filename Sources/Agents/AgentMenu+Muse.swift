// What Muse shows of the command it asks about, and of its questions.

extension AgentMenu {
    /// The answers of the page after Muse's questions, which tells the keys over them.
    static let museSends = ["Submit answers", "Interrupt turn"]

    /// The command Muse asks to run, as far as it is shown: after a "$", each of its next lines after a bar, and what
    /// the window's edge broke off set in under it.
    static func run(above first: Int, _ rows: [Row]) -> (rows: Range<Int>, lines: [String], isCut: Bool)? {
        guard
            let title = rows[..<first].lastIndex(where: { $0.words == runs }),
            let start = rows[title..<first].firstIndex(where: { $0.words.hasPrefix("$ ") })
        else { return nil }
        var end = start + 1, lines = [String(rows[start].words.dropFirst(2))], isCut = false
        while end < first {
            let row = rows[end]
            if row.words.hasPrefix("… ") {
                isCut = true
            } else if row.frame == nil, row.indent <= rows[start].indent {
                break
            } else if row.frame != nil, !isCut {
                lines.append(String(row.text.dropFirst(4)))
            } else if !isCut {
                lines[lines.count - 1] += " " + row.words
            }
            end += 1
        }
        return (start..<end, lines, isCut)
    }
}
