import Core
import Foundation

/// OSC 0 / OSC 2, the window title a program sets. Claude Code puts a short topic of the conversation there
/// ("✳ Ревью и оценка приложения"), and some others do beside a mark of theirs ("OC | Fix login"). The rest put
/// their own name or folder there ("grok", "π - Kelp", "Qwen - shop"), which say nothing about the task.
public enum TerminalTitle {
    static let starts = ["\u{1B}]0;", "\u{1B}]2;"]

    /// The marks of the agents that name the chat, which its icon shows already, and what they add to the name of a
    /// copy, which a chat taken back goes on in.
    private static let mark = HeldRegex(
        /^(?:OC \||Kilo CLI \||π(?: >)?)(?: |$)| \(fork #\d+\)$|(?: \(fork[ \d]*\))? - GitHub Copilot$/)
    private static let qwenCopy = HeldRegex(/\(\d+\)$/)

    /// Titles set in a chunk of output, in order. `carry` keeps a sequence cut off at the end of one read for the next.
    public static func scan(_ chunk: String, carry: inout String) -> [String] {
        oscBodies(chunk, starts: starts, limit: 512, carry: &carry)
    }

    /// Returns the topic in a title, without the spinner in front. Returns nil when the title only names the program
    /// (`names` holds its id and name) or the folder, or reads like a path. A spinner after the program's mark ("π ⠧ 󰊗
    /// Fix login", omp) and icon-font glyphs are removed wherever they are, because each frame would otherwise rename
    /// the session and its workspace, ~12 times a second.
    ///
    /// `namesChats` is for an agent whose title is always the conversation's name (Claude Code): a name may then
    /// mention the program or the folder ("Kelp merge status") and hold a slash inside a word ("CI/CD time").
    public static func topic(_ title: String, names: [String], namesChats: Bool = false) -> String? {
        var bare = String(
            String.UnicodeScalarView(
                title.plainLine.unicodeScalars.filter {
                    !(0x2800...0x28FF).contains($0.value) && $0.properties.generalCategory != .privateUse
                })
        ).split(separator: " ").joined(separator: " ").replacing(mark.regex, with: "")
        if names.contains("qwen") { bare.replace(qwenCopy.regex, with: "") }
        let trimmed = String(bare.drop { !($0.isLetter || $0.isNumber) }).trimmingCharacters(in: .whitespaces)
        let low = trimmed.lowercased()
        let path = namesChats ? #"(^|[^\p{L}\p{N}])/|~"# : "[/~]"
        guard !trimmed.isEmpty, trimmed.count <= 80, bare.range(of: path, options: .regularExpression) == nil else {
            return nil
        }
        if namesChats { return names.contains { $0.lowercased() == low } ? nil : trimmed }
        return names.contains { $0.count >= 2 && low.contains($0.lowercased()) } ? nil : trimmed
    }
}

/// The bodies of OSC sequences opened by one of `starts` (BEL or ESC ends one), in order. `carry` keeps a sequence cut
/// off at the end of one read for the next; one still open after `limit` bytes is dropped.
func oscBodies(_ chunk: String, starts: [String], limit: Int, carry: inout String) -> [String] {
    oscMessages(chunk, starts: starts, limit: limit, carry: &carry).map(\.body)
}

/// `oscBodies`, each with the start that opened it.
func oscMessages(
    _ chunk: String, starts: [String], limit: Int, carry: inout String
) -> [(start: String, body: String)] {
    var rest = carry + chunk
    carry = ""
    var out: [(start: String, body: String)] = []
    while let start = starts.compactMap({ rest.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound }) {
        let opened = String(rest[start]), body = rest[start.upperBound...]
        guard let end = body.firstIndex(where: { $0 == "\u{07}" || $0 == "\u{1B}" }) else {
            if body.utf8.count < limit { carry = String(rest[start.lowerBound...]) }   // unfinished: wait for the rest
            return out
        }
        out.append((opened, String(body[..<end])))
        rest = String(body[body.index(after: end)...])
    }
    // A "…\u{1B}]" at the very end is the start of a sequence that the next read completes.
    if let escape = rest.lastIndex(of: "\u{1B}"), starts.contains(where: { $0.hasPrefix(String(rest[escape...])) }) {
        carry = String(rest[escape...])
    }
    return out
}
