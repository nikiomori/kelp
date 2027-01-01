import Foundation

extension Character {
    /// Whether it ends a line of Markdown: "\n", or Windows' "\r\n", which is one character here. `isNewline` is more:
    /// a form feed or U+2028, which stand inside a line.
    package var endsLine: Bool { self == "\n" || self == "\r\n" }

    /// A space or a tab.
    package var isBlank: Bool { self == " " || self == "\t" }

    /// A letter or a digit: what a mark can't tell itself from a word next to.
    package var isWordly: Bool { isLetter || isNumber }
}

extension String {
    /// Markdown's words with their backslashes taken out, but for one before a bar, which keeps it from ending a
    /// table's cell.
    package var withoutEscapes: String { replacing(/\\([!-\/:-@\[-`{}~])/) { String($0.1) } }
    /// The words with a backslash before each character that could be a mark in Markdown.
    package var markdownEscaped: String { replacing(/[\\*_`~\[\]<]/) { "\\" + $0.output } }
}
