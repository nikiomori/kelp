import Foundation

/// A command an agent ran with its shell tool (Claude Code's Bash, Droid's Execute), as the agent's hooks report it
/// (`kelp hook command`). It holds what ran, how that went and the end of what the command printed. The session's tab
/// lists these commands (`session.commands`), and the session's row shows the one running.
public struct AgentCommand: Codable, Sendable, Equatable, Identifiable {
    public enum Outcome: String, Codable, Sendable, CaseIterable {
        /// The command exited with 0.
        case ok
        /// The command exited with another code (`exitCode`), or the tool refused it or timed out (`output` says why).
        case failed
        /// The command was interrupted, or the turn ended without any hook reporting the command's end (a denied
        /// permission, a killed agent).
        case stopped
        /// The command moved to the background (`run_in_background`, or it ran past the tool's timeout). Its end isn't
        /// reported here.
        case background
    }

    /// The tool call's id.
    public var id: String
    public var command: String
    /// The agent's own description of the command ("Run the tests").
    public var description: String?
    public var started: Date
    public var ended: Date?
    /// nil while the command runs.
    public var outcome: Outcome?
    public var exitCode: Int?
    /// The last `outputLimit` bytes the command printed (stdout, then stderr).
    public var output: String?

    public init(
        id: String, command: String, description: String? = nil, started: Date = Date(), ended: Date? = nil,
        outcome: Outcome? = nil, exitCode: Int? = nil, output: String? = nil
    ) {
        self.id = id
        self.command = command
        self.description = description
        self.started = started
        self.ended = ended
        self.outcome = outcome
        self.exitCode = exitCode
        self.output = output
    }

    public static let outputLimit = 4096

    /// Whether the command still runs: it hasn't ended, or it went to the background and Claude Code hasn't said it
    /// ended there (`end(exit:at:)`).
    public var runs: Bool { outcome == nil || outcome == .background }

    /// Ends a command that ran in the background, when Claude Code says it ended: exit 0 is ok, another code failed,
    /// and none (it was stopped) is stopped.
    public mutating func end(exit: Int?, at now: Date = Date()) {
        ended = now
        exitCode = exit
        outcome = exit.map { $0 == 0 ? .ok : .failed } ?? .stopped
    }

    /// Reads a command from a Claude Code hook's payload. PreToolUse starts the command, and PostToolUse or
    /// PostToolUseFailure ends it. nil for any other tool or event.
    public init?(hook payload: JSONValue, now: Date = Date()) {
        guard ["Bash", "Execute"].contains(payload["tool_name"]?.string) else { return nil }
        guard let id = payload["tool_use_id"]?.string, let command = payload["tool_input"]?["command"]?.string else {
            return nil
        }
        self.init(id: id, command: command, description: payload["tool_input"]?["description"]?.string, started: now)
        switch payload["hook_event_name"]?.string {
        case "PreToolUse": return
        case "PostToolUse":
            let response = payload["tool_response"]
            if response?["backgroundTaskId"]?.string != nil {
                outcome = .background
            } else {
                outcome = response?["interrupted"]?.bool == true ? .stopped : .ok
                exitCode = outcome == .ok ? 0 : nil
            }
            output = Self.tail(
                [response?["stdout"]?.string, response?["stderr"]?.string].compactMap { $0 }.filter { !$0.isEmpty }
                    .joined(
                        separator: "\n"))
        case "PostToolUseFailure":
            // An exit reads "Exit code 1\n<what it printed>". Any other error (a refusal, a timeout) is the reason
            // itself.
            let error = payload["error"]?.string ?? ""
            if payload["is_interrupt"]?.bool == true { outcome = .stopped } else { outcome = .failed }
            if let match = error.prefixMatch(of: Self.exitCode.regex) {
                exitCode = Int(match.1)
                output = Self.tail(String(error[match.range.upperBound...]))
            } else {
                output = Self.tail(error)
            }
        default: return nil
        }
        ended = now
        if let ms = payload["duration_ms"]?.number { started = now.addingTimeInterval(-ms / 1000) }
    }

    /// Returns the end of the printed text, at most `outputLimit` bytes. nil when nothing was printed.
    static func tail(_ text: String) -> String? {
        guard !text.isEmpty else { return nil }
        guard text.utf8.count > outputLimit else { return text }
        return String(decoding: text.utf8.suffix(outputLimit), as: UTF8.self)
    }

    /// A one-line summary of what the command runs. It is the first step that does something, skipping the variables an
    /// agent's script sets first (`S=/tmp/x;`), `cd`, `export`, `set` and comments. Variables set for that step alone
    /// are dropped (`KELP_HOME=/tmp/k make` reads `make`), and the program is shown by name (`.build/debug/kelp` reads
    /// `kelp`). When no step is left, it is the command's first line.
    public var shortCommand: String { Self.short(command) }
    public static func short(_ command: String) -> String {
        for step in steps(command) {
            let run = withoutVariables(step), program = run.prefix { $0 != " " }
            if run.isEmpty || run.hasPrefix("#") || ["cd", "export", "set"].contains(program) { continue }
            return program.contains("/")
                ? (String(program) as NSString).lastPathComponent + run.dropFirst(program.count) : String(run)
        }
        return command.split(separator: "\n").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? command
    }
    // Made once: a literal is parsed again each time its line runs (`HeldRegex`).
    static let exitCode = HeldRegex(/Exit code (\d+)\n?/)

    /// What a step runs once it has set variables for itself: `make` of `A=1 B="x y" make`. By hand, as rows and tabs
    /// ask at every news of an agent: a pattern takes 20 µs.
    private static func withoutVariables(_ step: String) -> Substring {
        var rest = step[...]
        while let equals = rest.firstIndex(where: { !($0.isLetter || $0.isNumber || $0 == "_") }),
            rest[equals] == "=", let first = rest.first, first == "_" || first.isASCII && first.isLetter
        {
            var at = rest.index(after: equals)
            while at < rest.endIndex, !rest[at].isWhitespace {
                let from = rest.index(after: at)
                let close: Character? =
                    switch rest[at] {
                    case "\"", "'": rest[at]
                    case "$" where rest[from...].hasPrefix("("): ")"
                    default: nil
                    }
                at = close.flatMap { rest[from...].firstIndex(of: $0) }.map(rest.index(after:)) ?? from
            }
            rest = rest[at...].drop(while: \.isWhitespace)
        }
        return rest
    }

    /// The steps of a shell command, trimmed: it ends one at `;`, `&&`, `||` and new lines outside quotes and `$( )`.
    /// Each is looked for when it's asked for, as a long script's first ones say what it does.
    static func steps(_ command: String) -> AnyIterator<String> {
        let chars = command.unicodeScalars
        var next = chars.startIndex
        /// Takes the next character when it's the one asked for (nil: whichever it is).
        func take(_ wanted: Unicode.Scalar? = nil) -> Bool {
            guard next < chars.endIndex, wanted == nil || chars[next] == wanted else { return false }
            next = chars.index(after: next)
            return true
        }
        return AnyIterator {
            while next < chars.endIndex {
                let start = next
                var end = chars.endIndex, quote: Unicode.Scalar?, depth = 0
                while next < chars.endIndex, end == chars.endIndex {
                    let at = next, char = chars[at]
                    _ = take()
                    switch char {
                    case "\\" where quote != "'": _ = take()   // the next one stands for itself
                    case "'", "\"": quote = quote == nil ? char : quote == char ? nil : quote
                    case _ where quote != nil: break
                    case "(": depth += 1
                    case ")": depth = max(0, depth - 1)
                    case ";", "\n": if depth == 0 { end = at }
                    case "&", "|": if depth == 0, take(char) { end = at }
                    default: break
                    }
                }
                let step = String(chars[start..<end]).trimmingCharacters(in: .whitespaces)
                if !step.isEmpty { return step }
            }
            return nil
        }
    }
}
