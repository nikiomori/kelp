import Core
import Foundation

/// A single, current permission dialog in a rendered terminal, not a byte stream. The caller must also have a
/// permission event for this action: a transcript alone cannot prove who printed the text.
public struct ApprovalMenu: Equatable, Sendable {
    public let allow: String
    public let deny: String
    public let selected: String
    public let allowKey: String
    public let denyKey: String
    public let question: String?
    public let command: String?

    /// Check the original action, before shortening it or putting it in a notification. Not a command allowlist.
    public static func isComplete(_ text: String) -> Bool {
        guard text.first?.isWhitespace == false, text.last?.isWhitespace == false,
            text.rangeOfCharacter(from: .controlCharacters) == nil, text.rangeOfCharacter(from: .newlines) == nil
        else { return false }
        let lower = text.lowercased()
        return !lower.contains(/…|⋯|\.\.\.|�|\*{3}|truncated|redacted|omitted|hidden lines|more lines/)
            && !lower.contains(
                /password|passwd|passphrase|credential|secret|token|bearer|api[ _-]?key|private[ _-]?key/)
            && !lower.contains(/auth|log[ _-]?in|sign[ _-]?in|keychain|keyring|trust|sudo|one.time.code|\botp\b/)
            && !lower.contains(/access[ _-]?key|session[ _-]?id|\bcookie\b|passcode|pin code|curl .*-(?:u|-user)\b/)
            && !lower.contains(/\.(env|ssh|aws|gnupg|netrc|npmrc|pypirc|pem|key|kube|docker)(?![a-z0-9])/)
            && !lower.contains(/id_(rsa|ecdsa|ed25519|dsa)/)
            && !lower.contains(#/:\/\/[^\s/]+@|\b(sk-|gh[pousr]_|github_pat_|akia|aiza|xox[baprs]-)/#)
    }

    private static let runTitle = "Would you like to run the following command?"

    /// Strip the transcript and verify the dialog borders. Keep the original indices for the cursor check.
    private static func dialog(_ screen: String, codex: Bool) -> (String, ArraySlice<String>, Int)? {
        let patch = "Would you like to make the following edits?"
        let titles = codex ? [runTitle, patch] : ["Command", "File access", "Create file", "Pending edit"]
        let marker = codex ? "› " : "> "
        var lines: [String] = []
        var cursor: Int?
        let padding = CharacterSet(charactersIn: " ")
        for raw in screen.split(whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            var line = raw.trimmingCharacters(in: padding)
            if line.isEmpty { continue }
            if line.starts(with: /[>›❯] *[0-9]+\./) {
                guard !lines.isEmpty, cursor == nil, line.hasPrefix(marker) else { return nil }
                line.removeFirst(marker.count)
                cursor = lines.count
            }
            if lines.isEmpty && !titles.contains(line) { continue }
            lines.append(line)
        }
        guard let cursor, let title = lines.first else { return nil }
        var rows = lines.dropFirst()
        if codex {
            guard rows.popLast() == "Press enter to confirm or esc to cancel" else { return nil }
        } else {
            guard let rule = rows.popFirst(), rule.hasPrefix("───"), rule.allSatisfy({ $0 == "─" }),
                let status = rows.popLast(), status == "esc to cancel" || status.hasPrefix("esc to cancel  "),
                let hint = rows.popLast()
            else { return nil }
            let navigate = "↑/↓ Navigate"
            let suffix =
                switch title {
                case "Command": " · ctrl+g edit/expand command"
                case "File access": ""
                default: " · f full diff"
                }
            guard hint == navigate + suffix || hint == navigate + " · tab Amend" + suffix else { return nil }
        }
        return (title, rows, cursor)
    }

    public static func parse(agent: String, screen: String) -> ApprovalMenu? {
        let codex = agent == Session.codexAgent
        guard codex || agent == "antigravity" else { return nil }
        guard let (title, body, cursor) = dialog(screen, codex: codex) else { return nil }
        var rows = body
        let question: String?, command: String?, yes: String, no: String
        if codex {
            yes = "Yes, proceed (y)"
            no = "No, and tell Codex what to do differently (esc)"
            if title == runTitle {
                if rows.first == "Environment: local" { rows.removeFirst() }
                if let reason = rows.first, reason.hasPrefix("Reason: ") {
                    guard isComplete(reason) else { return nil }
                    rows.removeFirst()
                }
                guard let line = rows.popFirst(), line.hasPrefix("$ ") else { return nil }
                command = String(line.dropFirst(2))
                question = nil   // The Codex hook supplies the original command and question.
            } else {
                guard let description = rows.popFirst(), description.hasPrefix("Description: "),
                    isComplete(description), let destination = rows.popFirst(), destination.hasPrefix("Destination: /"),
                    !destination.hasSuffix("/")
                else { return nil }
                question = "Allow editing \(destination.dropFirst("Destination: ".count))?"
                command = nil
            }
        } else if title == "Command" {
            guard rows.popFirst() == "Requesting permission for:", let action = rows.popFirst(),
                !action.hasPrefix("Reason:"), !action.hasPrefix("Full Command:"),
                rows.popFirst() == "Run this command?"
            else { return nil }
            command = action
            question = "Allow \(action)?"
            yes = "Yes, run command"
            no = "No, cancel"
        } else {
            command = nil
            let path: String
            if title == "File access" {
                guard let read = rows.popFirst(), read.hasPrefix("Read: ") else { return nil }
                path = String(read.dropFirst("Read: ".count))
                if rows.first == "Reason: outside workspace" { rows.removeFirst() }
                guard rows.popFirst() == "Allow access to this file?" else { return nil }
                question = "Allow reading \(path)?"
                yes = "Yes, allow access"
                no = "No, deny access"
            } else {
                let create = title == "Create file"
                guard let file = diff(&rows, create: create) else { return nil }
                path = file
                question = create ? "Allow writing \(path)?" : "Allow editing \(path)?"
                yes = create ? "Yes, allow creation" : "Yes, accept this change"
                no = create ? "No, deny creation" : "No, reject this change"
            }
            guard path.hasPrefix("/") || path.hasPrefix("~/"), !path.hasSuffix("/") else { return nil }
        }

        guard let action = command ?? question, isComplete(action), rows.indices.contains(cursor),
            let allow = rows.popFirst(), allow == "1. " + yes, let deny = rows.popLast(),
            let digit = deny.first, "234".contains(digit), let number = digit.wholeNumberValue,
            deny == "\(number). \(no)", alternatives(rows, count: number - 2, command: command, codex: codex)
        else { return nil }
        // Numbered choices are immediate in agy. Never send Return: the cursor may be on a persistent grant.
        return ApprovalMenu(
            allow: allow, deny: deny, selected: body[cursor], allowKey: codex ? "y" : "1",
            denyKey: codex ? "\u{1B}" : String(digit), question: question, command: command)
    }

    /// Only known extra rows may separate the two choices. agy wraps a long standing offer at word boundaries;
    /// the command itself must never be reconstructed from wrapped lines, a prefix or the transcript.
    private static func alternatives(_ rows: ArraySlice<String>, count: Int, command: String?, codex: Bool) -> Bool {
        guard let command else {
            if !codex && count == 0 { return rows.isEmpty }
            let extra =
                codex
                ? "2. Yes, and don't ask again for these files (a)" : "2. Yes, and always allow non-workspace access"
            return count == 1 && rows.count == 1 && rows.first == extra
        }
        var rows = rows
        for index in 0..<count {
            guard var label = rows.popFirst(), label.hasPrefix("\(index + 2). ") else { return false }
            label.removeFirst(3)
            if codex {
                if label == "Yes, and don't ask again for this command in this session (a)" && index == 0 {
                    continue
                }
                let offer = /Yes, and don't ask again for commands that start with `([^`]+)` \(p\)/
                guard index == count - 1, let match = label.wholeMatch(of: offer), command.starts(with: match.1)
                else { return false }
            } else {
                while let next = rows.first, !next.starts(with: /[0-9]+\./) { label += " " + rows.removeFirst() }
                let scope = index == 0 ? " in this conversation" : ""
                let start = "Yes, and always allow\(scope) for commands that start with '"
                let end = index == 0 ? "'" : "' (Persist to settings.json)"
                let prefix = label.dropFirst(start.count).dropLast(end.count)
                guard label.hasPrefix(start), label.hasSuffix(end), !prefix.isEmpty, command.starts(with: prefix)
                else { return false }
            }
        }
        return rows.isEmpty
    }

    /// The diff header carries the file name. A clipped preview, another file or a count mismatch stays local.
    private static func diff(_ rows: inout ArraySlice<String>, create: Bool) -> String? {
        guard let header = rows.popFirst(),
            let match = header.wholeMatch(of: /(.+?) +(?:\+([0-9]+)(?: +-([0-9]+))?|-([0-9]+))/)
        else { return nil }
        guard var added = Int(match.2 ?? "0"), var removed = Int(match.3 ?? match.4 ?? "0"),
            added > 0 || removed > 0, !create || removed == 0
        else { return nil }
        while let row = rows.first, row.starts(with: #/[0-9]+ /#) {
            if row.starts(with: /[0-9]+ +\+/) { added -= 1 }
            if row.starts(with: /[0-9]+ +-/) { removed -= 1 }
            rows.removeFirst()
        }
        if rows.first == "Reason: outside workspace" { rows.removeFirst() }
        if !create && rows.first == "shift+tab to auto-approve file edits" { rows.removeFirst() }
        guard added == 0, removed == 0,
            rows.popFirst() == (create ? "Allow creation of this file?" : "Accept this file edit?")
        else { return nil }
        return String(match.1)
    }
}
