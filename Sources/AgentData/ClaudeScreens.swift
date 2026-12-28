import Core
import Foundation

/// Claude Code's screens for its model, effort and permission mode, as text without escapes.
public enum ClaudeScreens {
    private static let modeLine = HeldRegex(
        /(?:⏸|⏵⏵)\s*(manual mode|accept edits|plan mode|auto mode|bypass permissions|don['’]t ask)\s+on/)
    private static let banner = HeldRegex(/([A-Z][a-z]+ \d[\d.]*(?: \(1M context\))?)(?: with (\w+) effort)?\s·\s/)
    private static let atCursor = HeldRegex(/\n *❯ \d+\. (.+?)(?: ✔|  |\n)/)
    private static let effort = HeldRegex(/\n *[^\s\w] (\w+) effort\b/)
    private static let modelSet = HeldRegex(/Model set to (\S+)(?: \((\S+)\))? for this session only/)
    /// The efforts of its models, least first.
    public static let efforts = ["low", "medium", "high", "xhigh", "max"]

    /// The mode in the line under the prompt, by the last one printed.
    public static func mode(_ screen: String) -> ChatSetup.Mode? {
        guard let last = screen.matches(of: modeLine.regex).last else { return nil }
        return switch last.1.prefix(4) {
        case "manu": .manual
        case "acce": .acceptEdits
        case "plan": .plan
        case "auto": .auto
        case "bypa": .bypassPermissions
        default: .dontAsk
        }
    }

    /// The model and effort in the lines Claude Code opens with.
    public static func start(_ screen: String) -> (model: String, effort: String?)? {
        guard let from = screen.range(of: "Claude Code") else { return nil }
        let words = screen[from.upperBound...].prefix(2000).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.firstMatch(of: banner.regex).map { (String($0.1), $0.2.map(String.init)) }
    }

    /// The screen ⌥P opens over the prompt: the row its cursor is on ("Sonnet"), and the effort said under the rows.
    public struct Models: Sendable, Equatable {
        public var row: String, effort: String?
        public init(row: String, effort: String?) { (self.row, self.effort) = (row, effort) }
    }

    /// The model screen, when it is what the agent shows at the end of `screen`. Once it closes the prompt's frame is
    /// there again, and what the agent asks takes its place at once.
    public static func models(_ screen: String) -> Models? {
        guard let title = screen.range(of: "\n  Select model", options: .backwards) else { return nil }
        let open = screen[title.upperBound...]
        guard !open.contains("───"), let row = open.firstMatch(of: atCursor.regex) else { return nil }
        return Models(row: String(row.1), effort: open.firstMatch(of: effort.regex).map { $0.1.lowercased() })
    }

    /// Whether it asks once more before it changes the model or the effort of a chat it has cached, with its cursor on
    /// the yes ("❯ 1. Yes, switch to Sonnet 5.6").
    public static func asksAgain(_ screen: String) -> Bool { screen.contains("❯ 1. Yes, switch to ") }

    /// The models it says it set for this chat only, by their ids where it names them.
    public static func modelsSet(_ screen: String) -> [String] {
        let words = screen.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.matches(of: modelSet.regex).map { String($0.2 ?? $0.1) }
    }
}
