import Foundation

/// A task's or a group's page in the parts its view shows apart: the title and its facts, the words the person writes
/// on, and on a group's page the tasks. Only the words are written on; the rest goes back to the file as it was.
public struct TaskText: Equatable, Sendable {
    private let head: String, tail: String
    public var body: String
    /// The file had no words: the ones written get blank lines around them.
    private let wasEmpty: Bool

    /// The words of `text` start after its title, its **Done when:** line and Kelp's hidden comments. On a group's page
    /// they end at the heading over its tasks; a task's go on to the end, its steps among them.
    public init(_ text: String) {
        let lines = text.components(separatedBy: "\n")
        func isBlank(_ at: Int) -> Bool { lines[at].allSatisfy(\.isWhitespace) }
        var from = 0
        if let title = lines.indices.first(where: { !isBlank($0) }), lines[title].hasPrefix("# ") {
            from = title + 1
            while from < lines.count, isBlank(from) || Self.isFact(lines[from]) { from += 1 }
        }
        var to = lines.count
        if TaskLines.isGroup(text) { to = max(from, TaskLines.tasksHeading(lines) ?? to) }
        while to > from, isBlank(to - 1) { to -= 1 }
        // A line break is of the part before it, but the one after the last word isn't the person's to write on.
        head = lines[..<from].joined(separator: "\n") + (from > 0 && from < lines.count ? "\n" : "")
        var words = lines[from..<to].joined(separator: "\n"),
            rest = (to < lines.count && to > from ? "\n" : "") + lines[to...].joined(separator: "\n")
        if words.hasSuffix("\r") {   // of the last word's \r\n
            words.unicodeScalars.removeLast()
            rest = "\r" + rest
        }
        (body, tail, wasEmpty) = (words, rest, words.isEmpty)
    }

    /// What stands before and after the words in the file.
    private var around: (head: String, tail: String) {
        guard wasEmpty, !body.isEmpty else { return (head, tail) }
        func breaks(_ most: Int, _ text: some Sequence<Character>) -> String {
            String(repeating: "\n", count: max(0, most - text.prefix(while: \.isNewline).count))
        }
        let isLast = tail.allSatisfy(\.isWhitespace)
        return (head + (head.isEmpty ? "" : breaks(2, head.reversed())), breaks(isLast ? 1 : 2, tail) + tail)
    }

    /// The whole file.
    public var text: String { around.head + body + around.tail }

    /// The page's title, as its first line says it.
    public var title: String? {
        let first = head.split(separator: "\n").first { !$0.allSatisfy(\.isWhitespace) }
        return first.flatMap { $0.hasPrefix("# ") ? $0.dropFirst(2).trimmingCharacters(in: .whitespaces) : nil }
    }

    /// The line of the file that a line of the words is, both from 1.
    public func line(_ own: Int) -> Int { around.head.utf8.count { $0 == 10 } + own }

    /// A line under the title that isn't shown among the words: what "done" means, and Kelp's hidden comments.
    private static func isFact(_ line: String) -> Bool {
        if TaskLines.isGoal(line) { return true }
        let words = line.trimmingCharacters(in: .whitespaces)
        return words.hasPrefix("<!--") && words.hasSuffix("-->")
    }
}

extension TaskLines {
    /// "Tasks" in each language Kelp speaks, as the heading over a group's tasks is named.
    public static let listLabels: Set<String> = ["Tasks", "Задачи", "Aufgaben", "Tareas", "タスク", "任务"]

    /// The heading a group's tasks are under, among `lines`. The words over it can have headings and boxes of their
    /// own, so it's known by its name; one that was renamed is the last with a task under it, or the last of all.
    static func tasksHeading(_ lines: [String]) -> Int? {
        let headings = lines.indices.filter { lines[$0].firstMatch(of: sectionStart.regex) != nil }
        let named = headings.last {
            lines[$0].firstMatch(of: sectionName.regex).map { listLabels.contains(String($0.output.1)) } == true
        }
        return named ?? headings.last { at in
            let end = headings.first { $0 > at } ?? lines.count
            return lines[at..<end].contains { line($0) != nil }
        } ?? headings.last
    }

    /// Whether a line says what "done" means, in any of Kelp's languages.
    static func isGoal(_ line: String) -> Bool {
        line.firstMatch(of: goalLine.regex).map { goalLabels.contains(String($0.output.1)) } == true
    }

    /// What a task's or a group's page says besides its title, its facts and its tasks, as an agent is told it: the
    /// tasks are told apart, and a heading with nothing else under it goes with them. nil when there's nothing.
    public static func notes(_ text: String) -> String? {
        guard text.hasPrefix("# ") || text.contains("\n# ") else { return nil }
        let all = TaskText(text).body.components(separatedBy: "\n")
        var lines: [String] = [], at = 0
        while at < all.count {
            if line(all[at]) == nil {
                lines.append(all[at])
                at += 1
            } else {
                at = belonging(to: at, in: all).upperBound
            }
        }
        for index in lines.indices.reversed() where lines[index].firstMatch(of: anyHeading.regex) != nil {
            let next = lines[(index + 1)...].first { !$0.allSatisfy(\.isWhitespace) }
            if next == nil || next.map({ level($0) > 0 && level($0) <= level(lines[index]) }) == true {
                lines.remove(at: index)
            }
        }
        let words = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard words.count > notesLimit else { return words.isEmpty ? nil : words }
        return words.prefix(notesLimit).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
    /// How much of a long page an agent is told at once, and every list of tasks carries: it can read the rest itself.
    static let notesLimit = 4000

    /// How deep a heading is; 0 for any other line.
    private static func level(_ line: String) -> Int {
        line.firstMatch(of: anyHeading.regex) == nil ? 0 : line.prefix { $0 == "#" }.count
    }
}
