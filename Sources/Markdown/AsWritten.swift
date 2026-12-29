import Foundation

/// What people and agents write that cmark reads otherwise. One `~` means "about" and strikes nothing out ("5~10 min,
/// or 20~30 min"), and a file's path may have spaces ("![Chart](out/my chart.png)"), where cmark ends an address. It
/// can't be told so from Swift: two characters that nobody writes go through it in their place, and come back after it
/// everywhere, in code as well. Each is one byte, as what it stands for, so cmark's columns stay right, and the one for
/// `~` is the only control character that may stand in a `<https://…>`.
public enum AsWritten {
    private static let tilde = "\u{7F}", space = "\u{1F}"

    /// Hides each `~` that is no mark: `~~` strikes out, `~~~` opens code, and neither `\~` is a mark to cmark nor one
    /// in `<me~you@a.b>`, which it takes for an address only as it is. Nothing is looked for further than an address is
    /// long, or a long word would be read again from each `~` in it.
    static func hidingTildes(_ md: String) -> String {
        guard md.utf8.contains(UInt8(ascii: "~")) else { return md }
        return md.replacingOccurrences(
            of: #"(?<![~\\])~(?!~|[^\s<>@]{0,64}@[^\s<>@]{0,255}>)"#, with: tilde, options: .regularExpression)
    }

    /// Hides the spaces in the addresses that are paths.
    static func hidingSpaces(_ md: String) -> String {
        paths(in: md) { $0.replacingOccurrences(of: " ", with: space) }
    }

    /// A line with its paths that have spaces in `<…>`, where every program reads them. Code stays as it is.
    /// Limit: code between two backquotes on each side is taken for words.
    public static func bracketed(_ line: String) -> String {
        guard line.contains("](") else { return line }
        return line.components(separatedBy: "`").enumerated().map { index, part in
            index.isMultiple(of: 2) ? paths(in: part) { "<" + $0 + ">" } : part
        }.joined(separator: "`")
    }

    // An address that is a file's path: it starts at a folder, or ends in an extension and maybe a line. It may have
    // parentheses in it, and a title or spaces after it. It ends in no space, so many of them are read only once.
    // swiftlint:disable:next force_try
    private static let path = try! NSRegularExpression(
        pattern: #"""
            (?<= \]\( )
            (?: (?: file:// | ~?/ | \.{1,2}/ ) (?: [^()<>"\n] | \([^()<>"\n]*\) )*?
              | (?: [^(),<>"\n] | \([^()<>"\n]*\) )+? \.[A-Za-z]\w* (?: [:\x23][-:L\d]+ )? )
            (?<!\ ) (?= \ *\) | \ +"[^"\n]*"\) )
            """#, options: .allowCommentsAndWhitespace)

    /// Changes each path with a space that is the address of a link or a picture.
    private static func paths(in md: String, _ change: (String) -> String) -> String {
        guard md.contains("](") else { return md }
        let text = NSMutableString(string: md)
        for found in path.matches(in: md, range: NSRange(location: 0, length: text.length)).reversed() {
            let path = text.substring(with: found.range)
            if path.contains(" ") { text.replaceCharacters(in: found.range, with: change(path)) }
        }
        return text as String
    }

    static func shown(_ text: String) -> String {
        String(
            decoding: text.utf8.map { $0 == 0x7F ? UInt8(ascii: "~") : $0 == 0x1F ? UInt8(ascii: " ") : $0 },
            as: UTF8.self)
    }

    fileprivate static func shown(_ url: URL) -> URL {
        URL(string: url.absoluteString.replacing("%7F", with: "~").replacing("%1F", with: "%20")) ?? url
    }
}

extension AttributedString {
    /// Reads an agent's Markdown as it was meant (`AsWritten`).
    public init(asWritten md: String, options: MarkdownParsingOptions) throws {
        let hidden = AsWritten.hidingSpaces(AsWritten.hidingTildes(md))
        let parsed = try AttributedString(markdown: hidden, options: options)
        guard hidden != md else {
            self = parsed
            return
        }
        self = parsed.runs.reduce(into: AttributedString()) { whole, run in
            var attributes = run.attributes
            attributes.link = attributes.link.map(AsWritten.shown)
            attributes.imageURL = attributes.imageURL.map(AsWritten.shown)
            whole += AttributedString(
                AsWritten.shown(String(parsed[run.range].characters)), attributes: attributes)
        }
    }
}
