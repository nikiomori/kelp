import Foundation

extension String {
    /// The words without their Markdown, for a line that draws none: a chat's row, the strip, a banner. Code stays as
    /// it is, and so do stars that mark nothing ("5 * 3", "src/**/*.swift") and every underscore ("__init__.py").
    public var withoutMarkdown: String {
        guard utf8.contains(where: "`*[#->".utf8.contains) else { return self }
        let start = #"^\s*(?:#{1,6}|[-*>])\s+"#, code = #"(`+[^`]*`+)"#
        let stars = #"(?<![\w*])\*{1,3}(?=[\w("“«`])((?:`[^`]*`|[^*`])+)(?<!\s)\*{1,3}(?![\w*])"#
        let link = #"!?\[([^\]\[]+)\]\((?:<[^>]*>|[^()\s]*)\)"#
        return replacingOccurrences(
            of: [start, code, stars, link].joined(separator: "|"), with: "$1$2$3", options: .regularExpression
        ).replacing("`", with: "")
    }
}
