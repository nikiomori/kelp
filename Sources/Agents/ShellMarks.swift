import Foundation

/// OSC 133, the marks a shell puts around its prompt and each command: A where the prompt starts, B where your typing
/// starts, C as a command starts (`cmdline_url=` the line, percent-encoded) and D as it ends, with its exit code.
/// Kelp's own shell integration tags its marks `aid=kelp`, so a shell inside (ssh to a host whose shell marks too)
/// doesn't end the command that started it.
public enum ShellMarks {
    public static let prefix = "\u{1B}]133;"
    /// The tag on the marks of Kelp's own integration.
    public static let kelp = "aid=kelp"

    public enum Mark: Equatable, Sendable {
        case prompt, input
        /// A command starts: its line, when the shell said it.
        case command(String?)
        /// The command ended: its exit code, when the shell said it.
        case ended(Int?)
    }

    /// The marks in a chunk of output, with whether each is Kelp's own. `carry` keeps a sequence cut off at the end of
    /// one read for the next.
    public static func scan(_ chunk: String, carry: inout String) -> [(mark: Mark, kelp: Bool)] {
        oscBodies(chunk, starts: [prefix], limit: 16384, carry: &carry).compactMap { body in
            parse(body).map { ($0, body.split(separator: ";").contains { $0 == kelp }) }
        }
    }

    /// Parses the text between `OSC 133;` and the terminator; nil when it isn't one of the four marks.
    public static func parse(_ body: String) -> Mark? {
        let fields = body.split(separator: ";", omittingEmptySubsequences: false)
        switch fields.first {
        case "A": return .prompt
        case "B": return .input
        case "C":
            let line = fields.dropFirst().lazy.compactMap { field -> String? in
                guard field.hasPrefix("cmdline_url=") else { return nil }
                return String(field.dropFirst("cmdline_url=".count)).removingPercentEncoding
            }.first
            return .command(line)
        case "D": return .ended(fields.count > 1 ? Int(fields[1]) : nil)
        default: return nil
        }
    }
}
