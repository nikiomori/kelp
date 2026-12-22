import Core
import Foundation

/// Claude Code's screens for its model, effort and permission mode, as text without escapes.
public enum ClaudeScreens {
    /// The keys' line of the model and effort screens. Without it, Return would save the choice for every new chat.
    public static let sessionOnly = "s to use this session only"
    private static let modeLine = HeldRegex(
        /(?:⏸|⏵⏵)\s*(manual mode|accept edits|plan mode|auto mode|bypass permissions|don['’]t ask)\s+on/)
    private static let banner = HeldRegex(/([A-Z][a-z]+ \d[\d.]*(?: \(1M context\))?)(?: with (\w+) effort)?\s·\s/)
    private static let levels = ["low", "medium", "high", "xhigh", "max"]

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

    private static let row = HeldRegex(/(❯)?\s+(\d+)\.\s+(\S.*)/)

    /// How many rows down `model` ("opus") is from the cursor on the model screen ("2. Opus   Opus 5.6 · For complex
    /// work"), whose arrows go round. nil when it has no such row.
    public static func steps(to model: String, _ screen: String) -> Int? {
        guard let from = screen.range(of: "Select model", options: .backwards) else { return nil }
        let model = model.lowercased()
        // By the numbers printed, so a row that can't be read doesn't move those under it.
        let rows = screen[from.upperBound...].matches(of: row.regex).compactMap { row in
            Int(row.2).map { (number: $0, name: row.3.lowercased(), marked: row.1 != nil) }
        }
        let found = rows.first { row in
            let rest = row.name.dropFirst(model.count)
            // "Opus (1M context)" is another model.
            return row.name.hasPrefix(model) && rest.first?.isLetter != true && !rest.hasPrefix(" (")
        }
        guard let found, let cursor = rows.first(where: \.marked), let last = rows.map(\.number).max()
        else { return nil }
        return (found.number - cursor.number + last) % last
    }

    /// The efforts the effort screen shows, least first.
    public static func efforts(_ screen: String) -> [String] {
        guard let from = screen.range(of: "Smarter", options: .backwards) else { return [] }
        let words = Set(screen[from.upperBound...].split { !$0.isLetter }.map(String.init))
        return levels.filter(words.contains)
    }
}
