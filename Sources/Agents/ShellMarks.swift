import Foundation

/// OSC 133, the marks a shell puts around its prompt and each command: A where the prompt starts, B where your typing
/// starts, C as a command starts (`cmdline_url=` the line, percent-encoded) and D as it ends, with its exit code.
/// Kelp's own shell integration tags its marks with an `aid` of the terminal's own (`tagVariable`), which output from
/// elsewhere can't know: neither a shell inside (ssh to a host whose shell marks too) nor a file shown marks the
/// terminal's commands.
public enum ShellMarks {
    public static let prefix = "\u{1B}]133;"
    /// The variable that gives Kelp's integration its terminal's tag, a random one for each.
    public static let tagVariable = "KELP_SHELL_MARKS"

    public enum Mark: Equatable, Sendable {
        case prompt, input
        /// A command starts: its line and the folder it runs in, when the shell said them.
        case command(String?, dir: String? = nil)
        /// The command ended: its exit code, when the shell said it.
        case ended(Int?)
    }

    /// The marks in a chunk of output, each with its `aid` tag (nil when it has none). `carry` keeps a sequence cut off
    /// at the end of one read for the next.
    public static func scan(_ chunk: String, carry: inout String) -> [(mark: Mark, aid: String?)] {
        oscBodies(chunk, starts: [prefix], limit: 16384, carry: &carry).compactMap { body in
            let aid = body.split(separator: ";").first { $0.hasPrefix("aid=") }?.dropFirst(4)
            return parse(body).map { ($0, aid.map(String.init)) }
        }
    }

    /// Parses the text between `OSC 133;` and the terminator; nil when it isn't one of the four marks.
    public static func parse(_ body: String) -> Mark? {
        let fields = body.split(separator: ";", omittingEmptySubsequences: false)
        switch fields.first {
        case "A": return .prompt
        case "B": return .input
        case "C":
            func value(_ key: String) -> String? {
                fields.dropFirst().first { $0.hasPrefix(key + "=") }?.dropFirst(key.count + 1).removingPercentEncoding
            }
            return .command(value("cmdline_url"), dir: value("cwd_url"))
        case "D": return .ended(fields.count > 1 ? Int(fields[1]) : nil)
        default: return nil
        }
    }
}
