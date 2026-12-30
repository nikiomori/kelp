import Core
import Foundation

/// OSC 7501, "Program Status": agents (Claude Code, Codex, Grok, pi…) report their own state through the terminal
/// once the terminal answers their probe. No hooks, nothing written to the agent's config.
/// Spec: https://www.superlogical.com/rex/docs/build/program-status
public enum ProgramStatus {
    public static let prefix = "\u{1B}]7501;"
    /// The only bytes a terminal that understands the protocol writes back to the `?` probe.
    public static let queryReply =
        "\u{1B}]7501;?:states=idle,working,done,blocked,error:kinds=permission,question,auth\u{1B}\\"
    /// Pi and Droid count the protocol as there only if that reply comes before the terminal's answer to the device
    /// attributes query they send with the probe (`ESC [ c`), and wait for that answer only 150 ms. With no terminal
    /// attached nobody else answers it, so Kelp does (as a VT220, which is all they read from it).
    public static let attributesReply = "\u{1B}[?62;22c"
    public static let states: Set<String> = ["idle", "working", "done", "blocked", "error", "clear"]
    /// What a blocked program waits for; any other `kind` counts as none.
    public static let kinds: Set<String> = ["permission", "question", "auth"]

    public struct Report: Equatable, Sendable {
        /// nil for the program itself, or else the id of one of its children (a subagent).
        public var id: String?
        public var state: String
        public var kind: String?
        public var msg: String?
        /// What the child does, shown beside it.
        public var title: String?
        /// Progress from 0 to 100, while the program works.
        public var progress: Int?
        /// The program that reports, by the id it gives itself ("codex"), as its hover card says.
        public var app: String?
        /// Sent from a remote project's host (`Hooks.hostReport`): the input that the hook of a dialog or a failed turn
        /// got, and the conversation the agent is in.
        public var hook: JSONValue?, conv: String?
        /// The host's last report, said once more to a connection that may have missed it and others before it
        /// (`RemoteHost.command(_:inTmux:)`).
        public var again = false
        public init(
            id: String? = nil, state: String, kind: String? = nil, msg: String? = nil, title: String? = nil,
            progress: Int? = nil, app: String? = nil, hook: JSONValue? = nil, conv: String? = nil
        ) {
            self.app = app
            self.hook = hook
            self.conv = conv
            self.id = id
            self.state = state
            self.kind = kind
            // OSC 7501 and `kelp report` both come here: what a program says shows on its row and in notifications.
            self.msg = msg?.plainLine
            self.title = title?.plainLine
            self.progress = progress
        }
    }
    public enum Message: Equatable, Sendable { case query, report(Report) }

    /// Messages in a chunk of output. `carry` keeps a sequence cut off at the end of one read for the next.
    public static func scan(_ chunk: String, carry: inout String) -> [Message] {
        oscBodies(chunk, starts: [prefix], limit: 4096, carry: &carry).compactMap(parse)
    }

    /// Parses the text between `OSC 7501;` and the terminator. Returns nil when it isn't a report, which is then
    /// ignored.
    public static func parse(_ body: String) -> Message? {
        guard body.utf8.count <= 4096 else { return nil }
        if body.trimmingCharacters(in: .whitespaces) == "?" { return .query }
        var pairs: [String: String] = [:]
        for pair in body.split(separator: ":") {
            guard let eq = pair.firstIndex(of: "=") else { continue }
            let key = pair[..<eq].trimmingCharacters(in: .whitespaces),
                value = pair[pair.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            guard key.count <= 16, key.allSatisfy({ $0.isLowercase && $0.isASCII }) else { continue }
            pairs[key] = value
        }
        guard let state = pairs["state"], states.contains(state) else { return nil }
        func text(_ key: String) -> String? {
            pairs[key].flatMap { $0.count <= 2732 ? Data(base64Encoded: padded($0)) : nil }
                .flatMap { String(data: $0, encoding: .utf8) }
                .flatMap {
                    $0.unicodeScalars.contains { $0.value < 0x20 || (0x7F...0x9F).contains($0.value) } ? nil : $0
                }
        }
        let progress = state == "working" ? pairs["progress"].flatMap { Int($0) }.map { min(100, max(0, $0)) } : nil
        let kind = state == "blocked" ? pairs["kind"].flatMap { kinds.contains($0) ? $0 : nil } : nil
        // An id, shown as it is: letters, digits, "." "_" "-", up to 64.
        let app = pairs["app"].flatMap {
            (1...64).contains($0.count)
                && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) } ? $0 : nil
        }
        var report = Report(
            id: pairs["id"], state: state, kind: kind, msg: text("msg"), title: text("title"), progress: progress,
            app: app)
        report.again = pairs["again"] == "1"
        report.conv = pairs["conv"].flatMap { UUID(uuidString: $0) == nil ? nil : $0 }
        if state == "blocked" || state == "error", let hook = text("hook") {
            // A hook payload that doesn't decode counts as none, and the row says what it can.
            do { report.hook = try JSONDecoder().decode(JSONValue.self, from: Data(hook.utf8)) } catch {}
        }
        return .report(report)
    }

    /// The ask line of a blocked program that said only what it waits for ("Needs a password" for `auth`).
    public static func ask(_ kind: String?) -> String? {
        switch kind {
        case "permission": "Needs your permission"
        case "question": "Needs your answer"
        case "auth": "Needs a password"
        default: nil
        }
    }

    /// What starts a program's desktop notification: iTerm2's OSC 9, urxvt's OSC 777, also Ghostty's, and kitty's
    /// OSC 99.
    public static let notificationStarts = ["\u{1B}]9;", "\u{1B}]777;notify;", "\u{1B}]99;"]
    /// kitty's notifications not finished yet (OSC 99 parts with `d=0`), by their id: the title and body so far.
    public typealias NotificationParts = [String: (title: String, body: String)]

    /// The line of each desktop notification in a chunk: OSC 9's text, or OSC 777's and OSC 99's body (its title when
    /// it has none). ConEmu's OSC 9 commands (`9;4;…`, a progress bar) aren't notifications, and a line with control
    /// characters is dropped. `carry` keeps one cut off at the end of a read for the next, `parts` the kitty ones sent
    /// in parts until their last.
    public static func notifications(_ chunk: String, carry: inout String, parts: inout NotificationParts) -> [String] {
        oscMessages(chunk, starts: notificationStarts, limit: 4096, carry: &carry).compactMap { start, body in
            let text: Substring
            switch start {
            case notificationStarts[0]:
                guard body.prefixMatch(of: #/\d+(;|$)/#) == nil else { return nil }
                text = body[...]
            case notificationStarts[1]:
                let fields = body.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
                text = fields.count > 1 && !fields[1].isEmpty ? fields[1] : fields[0]
            default:
                guard let done = kittyPart(body, &parts) else { return nil }
                text = done.body.isEmpty ? done.title[...] : done.body[...]
            }
            let line = text.trimmingCharacters(in: .whitespaces)
            let control = line.unicodeScalars.contains { $0.value < 0x20 || (0x7F...0x9F).contains($0.value) }
            return line.isEmpty || control ? nil : line
        }
    }

    /// One OSC 99 part, `<key=value:…>;<payload>`: adds its payload to the title (`p=title`, the default) or body
    /// (`p=body`) of notification `i`, base64 when `e=1`. Returns the notification once this part is its last (no
    /// `d=0`). Other kinds of part (an icon, buttons, a query) add nothing.
    static func kittyPart(_ body: String, _ parts: inout NotificationParts) -> (title: String, body: String)? {
        let fields = body.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
        var keys: [Substring: Substring] = [:]
        for pair in fields[0].split(separator: ":") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            if kv.count == 2 { keys[kv[0]] = kv[1] }
        }
        let id = String(keys["i"] ?? "")
        var payload = fields.count > 1 ? String(fields[1]) : ""
        if keys["e"] == "1" {
            payload = Data(base64Encoded: padded(payload)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        }
        var note = parts.removeValue(forKey: id) ?? ("", "")
        switch keys["p"] ?? "title" {
        case "title": note.title = String((note.title + payload).prefix(4096))
        case "body": note.body = String((note.body + payload).prefix(4096))
        default: break
        }
        guard keys["d"] == "0" else { return note }
        if parts.count >= 16 { parts.removeAll() }   // ids a program never finished
        parts[id] = note
        return nil
    }

    public static let conEmuPrefix = "\u{1B}]9;4;"
    /// ConEmu's progress bar, `OSC 9;4;<state>;<percent>`, which build tools such as cargo write: each one's percent in
    /// order, or nil where the bar went away or has none (state 0 removes it, 3 is indeterminate, 2 an error).
    public static func conEmuProgress(_ chunk: String) -> [Int?] {
        chunk.components(separatedBy: conEmuPrefix).dropFirst().compactMap { body -> Int?? in
            // A sequence cut off between two reads is skipped, because the tool writes the next one soon.
            guard let end = body.firstIndex(where: { $0 == "\u{07}" || $0 == "\u{1B}" }) else { return nil }
            let fields = body[..<end].split(separator: ";", omittingEmptySubsequences: false)
            guard fields.first == "1" || fields.first == "4", fields.count > 1, let percent = Int(fields[1]) else {
                return .some(nil)
            }
            return min(100, max(0, percent))
        }
    }

    private static func padded(_ text: String) -> String {
        let bare = text.trimmingCharacters(in: CharacterSet(charactersIn: "="))
        return bare + String(repeating: "=", count: (4 - bare.count % 4) % 4)
    }
}

/// Pi's reports of its /compact, known by their words alone.
extension ProgramStatus.Report {
    public var compacts: Bool { state == "working" && msg == "Compacting context" }
    /// Why there was nothing to do. Pi reports it as an error, and it is none.
    public var foundNothingToDo: String? {
        guard state == "error" else { return nil }
        return ["Nothing to compact (session too small)", "Already compacted"].first {
            msg == "Compaction failed: " + $0
        }
    }
}
