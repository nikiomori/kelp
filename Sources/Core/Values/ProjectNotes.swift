import Foundation

/// What the manager knows about a project: a page of Markdown with a heading for each part. The user may write in the
/// file as they like, so a part Kelp doesn't know stays, and is shown too.
public struct ProjectNotes: Equatable, Sendable {
    public enum Part: String, CaseIterable, Sendable {
        case what = "What it is"
        case places = "Where things are"
        case lands = "How work lands here"
        /// What the user said, which goes before everything else on the page.
        case told = "From you"
    }
    public struct Section: Equatable, Sendable {
        public var title: String, lines: [String]
    }
    /// What stands over the first heading.
    public private(set) var top: [String] = []
    public private(set) var sections: [Section] = []

    public init(_ text: String) {
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if line.hasPrefix("## ") {
                sections.append(.init(title: line.dropFirst(3).trimmingCharacters(in: .whitespaces), lines: []))
            } else if line.allSatisfy(\.isWhitespace) {
                continue
            } else if sections.isEmpty {
                top.append(line)
            } else {
                sections[sections.count - 1].lines.append(line)
            }
        }
    }

    public var text: String {
        ([top] + sections.map { ["## " + $0.title] + $0.lines }).filter { !$0.isEmpty }
            .map { $0.joined(separator: "\n") + "\n" }.joined(separator: "\n")
    }
    /// Whether nobody has written anything on it.
    public var isEmpty: Bool { sections.allSatisfy(\.lines.isEmpty) }

    public subscript(part: Part) -> [String] {
        get { sections.first { $0.title == part.rawValue }?.lines ?? [] }
        set {
            if let at = sections.firstIndex(where: { $0.title == part.rawValue }) {
                sections[at].lines = newValue
            } else {
                sections.append(.init(title: part.rawValue, lines: newValue))
            }
        }
    }

    /// A line as an entry of a list, whatever it was given as.
    public static func entry(_ words: String) -> String { "- " + line(words) }
    /// "Sources/Card: the station card" as an entry that shows the place as one.
    public static func place(_ words: String) -> String {
        guard let colon = words.range(of: ": ") else { return entry(words) }
        return entry("`\(words[..<colon.lowerBound])` \(words[colon.upperBound...])")
    }
    /// Words as one line, which can't begin a part of its own.
    public static func line(_ words: String) -> String {
        words.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
