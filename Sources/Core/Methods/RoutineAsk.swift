import Foundation

/// What an agent's row asks before a routine the agent wants is made (`RoutineSet`), with its command
/// (`Routine.onlyIf`) at the end when it has one: "Allow a routine, Morning triage: “Label the new issues.” (Claude
/// Code, weekdays at 9:00)?". The user decides by these words, so all of the routine is in them, and the cards show
/// every part.
public struct RoutineAsk: Equatable, Sendable {
    public let name: String, prompt: String
    /// Who runs it and when: "Claude Code, weekdays at 9:00".
    public let who: String
    public let command: String?
    /// Whether it runs every hour.
    public var hourly: Bool { who.contains(", every hour at ") }

    /// "Claude Code" and "Weekdays at 9:00", out of `who`.
    public var agent: String { parts.dropLast().joined(separator: ", ") }
    public var when: String { parts.last.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "" }
    private var parts: [String] {
        String(who[..<(who.range(of: ", in ")?.lowerBound ?? who.endIndex)]).components(separatedBy: ", ")
    }
    /// What it is about, when Agents Overview is to come back to it: "all projects" or a project's name.
    public var place: String? { who.range(of: ", in ").map { String(who[$0.upperBound...]) } }

    /// `place` is what Agents Overview's own is about.
    public static func question(_ routine: Routine, agent: String, place: String? = nil) -> String {
        func oneLine(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let minute = String(format: "%02d", routine.time % 60), at = "\(routine.time / 60):\(minute)"
        var english = Calendar(identifier: .gregorian)
        english.locale = Locale(identifier: "en_US")
        let when =
            switch routine.every {
            case .hourly: "every hour at :\(minute)"
            case .daily: "every day at \(at)"
            case .weekdays: "weekdays at \(at)"
            case .weekly: "\(english.weekdaySymbols[routine.weekday - 1])s at \(at)"
            }
        let about = place.map { ", in \(oneLine($0))" } ?? ""
        let who = [agent, routine.model].compactMap { $0 }.joined(separator: " ") + ", \(when)\(about)"
        let only = routine.onlyIf.map { ", only if “\($0)” prints something" } ?? ""
        return
            "Allow a routine, \(oneLine(routine.name)): “\(oneLine(routine.prompt))” (\(who))\(only)?"
    }

    /// Whether a command can be asked about: one line, shown as it is, without the quotes that mark where it ends, so
    /// no command can pass a part of itself off as the prompt.
    public static func canAsk(_ command: String) -> Bool {
        !command.unicodeScalars.contains {
            $0 == "“" || $0 == "”"
                || [.control, .format, .lineSeparator, .paragraphSeparator].contains(
                    $0.properties.generalCategory)
        }
    }

    /// Reads a question back. The command is its last words, so a prompt that ends the same way can't stand for it.
    public init?(_ question: String) {
        let form = /Allow a routine, (.+?): “(.+)” \((.+?)\)(?:, only if “([^“”]+)” prints something)?\?/
        guard let match = question.wholeMatch(of: form) else { return nil }
        (name, prompt, who) = (String(match.1), String(match.2), String(match.3))
        command = match.4.map(String.init)
    }
}
