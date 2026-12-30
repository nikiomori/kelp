import Foundation
import UniformTypeIdentifiers

/// `kelp browser`'s words read into an action's parameters, and its answer printed as lines. The `kelp` on this Mac
/// and kelpd, for the `kelp` on a host (`HostBrowser`), read and print them the same way.
public enum BrowserWords {
    public static let usage = """
        browser open <url> [--shared] | snapshot [ref] [--find text] | click <ref> | hover <ref> | type <ref> <text> [--submit]
                | drag <ref> <onto-ref|css> | press <key> [ref] | upload <ref> <file>… | dialog accept [text]|dismiss
                | scroll [down|up|top|bottom|<ref>] | back | reload | eval <js>|- | viewport <WxH>|reset
                | set size=390x844|pane cpu=4 network=offline|online gpu=off|on appearance=dark|light|default
                      sound=off|on flag.<name>=on|off|default | set reset
                | screenshot [file] | record [file.mp4|file.gif] | record stop
                | wait [--text t] [--selector css] [--timeout 10] | console [--clear] | network [--clear] | info
                | ask <what the user should do on the page>
                | login [account] | signup --user <name> --for <what the account is for>
                [--json] · no action: one a line from stdin (kelp browser <<'EOF' … EOF)
        """

    /// Words that don't make a command: what to say instead.
    public struct Wrong: Error, Equatable {
        public let message: String
        public init(_ message: String) { self.message = message }
    }

    /// Where the files a command names are, as the machine the agent runs on sees them.
    public struct Files {
        /// The absolute path of a path as typed.
        public var path: (String) -> String
        /// A file for `upload`: its bytes, or nil when it can't be read.
        public var read: (String) throws -> Data?
        /// The script of `eval -`.
        public var stdin: () -> String
        public init(
            path: @escaping (String) -> String, read: @escaping (String) throws -> Data?,
            stdin: @escaping () -> String
        ) {
            self.path = path
            self.read = read
            self.stdin = stdin
        }
    }

    /// Returns an action's parameters, read from the words after it. A flag is taken out of `words` wherever it stands.
    public static func params(_ action: BrowserAction, _ words: inout [String], _ files: Files) throws -> [String:
        JSONValue]
    {
        var params: [String: JSONValue] = [:]
        switch action {
        case .open:
            params["shared"] = .bool(words.take("--shared"))
            guard let url = words.first else { throw Wrong("browser open <url> [--shared]") }
            params["url"] = .string(address(url))
        case .click, .hover:
            guard let ref = words.first else { throw Wrong("browser \(action) <ref>") }
            params["ref"] = .string(ref)
        case .press:
            guard let key = words.first else {
                throw Wrong("browser press <key> [ref]  (Enter, Escape, Tab, Shift+Tab, ArrowDown, a…)")
            }
            params["key"] = .string(key)
            if words.count > 1 { params["ref"] = .string(words[1]) }
        case .drag:
            guard words.count == 2 else { throw Wrong("browser drag <ref> <onto-ref | css selector>") }
            params["ref"] = .string(words[0])
            params["onto"] = .string(words[1])
        case .scroll: params["to"] = .string(words.first ?? "down")
        case .type:
            params["submit"] = .bool(words.take("--submit"))
            guard words.count >= 2 else { throw Wrong("browser type <ref> <text> [--submit]") }
            params["ref"] = .string(words[0])
            params["text"] = .string(words.dropFirst().joined(separator: " "))
        case .eval:
            // `eval -` reads the script from stdin as written, because a heredoc keeps the shell off its quotes.
            params["js"] = .string(words == ["-"] ? files.stdin() : words.joined(separator: " "))
        case .screenshot:
            if let file = words.first { params["path"] = .string(files.path(file)) }
        case .record:
            if words.first == "stop" {
                params["stop"] = .bool(true)
            } else if let file = words.first {
                params["path"] = .string(files.path(file))
            }
        case .wait:
            if let text = words.take(after: "--text") { params["text"] = .string(text) }
            if let selector = words.take(after: "--selector") { params["selector"] = .string(selector) }
            if let timeout = words.take(after: "--timeout").flatMap(Double.init) {
                params["timeout"] = .double(timeout)
            }
        case .console, .network: params["clear"] = .bool(words.take("--clear"))
        case .snapshot:
            if let find = words.take(after: "--find") { params["find"] = .string(find) }
            if let ref = words.first { params["ref"] = .string(ref) }
        case .upload:
            guard words.count >= 2 else { throw Wrong("browser upload <ref> <file>…") }
            params["ref"] = .string(words[0])
            params["files"] = .array(try words.dropFirst().map { try uploaded($0, files) })
        case .dialog:
            guard let answer = words.first, ["accept", "dismiss"].contains(answer) else {
                throw Wrong("browser dialog accept [text] | dismiss")
            }
            params["answer"] = .string(answer)
            if words.count > 1 { params["text"] = .string(words.dropFirst().joined(separator: " ")) }
        case .viewport:
            guard let size = words.first else {
                throw Wrong("browser viewport <width>x<height> | reset  (390x844, 768x1024, 1440x900)")
            }
            params["size"] = .string(size)
        case .set:
            params = try conditions(&words)
        case .login:
            if !words.isEmpty { params["account"] = .string(words.joined(separator: " ")) }
        case .signup:
            params = try account(&words)
        case .info, .back, .reload, .ask: break
        }
        if case .eval = action, params["js"]?.string?.isEmpty != false {
            throw Wrong("browser eval <js> | eval - (from stdin)")
        }
        return params
    }

    private static func account(_ words: inout [String]) throws -> [String: JSONValue] {
        guard let user = words.take(after: "--user"), let purpose = words.take(after: "--for"), !user.isEmpty,
            !purpose.isEmpty
        else { throw Wrong("browser signup --user <name> --for <what the account is for>") }
        return ["user": .string(user), "for": .string(purpose)]
    }

    /// Reads the words of `browser set`: each `name=value`, and `reset`, which comes before them wherever it stands.
    private static func conditions(_ words: inout [String]) throws -> [String: JSONValue] {
        let reset = words.take("reset")
        let pairs = try words.map { word in
            let parts = word.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2 else {
                throw Wrong("browser set <name>=<value>… | reset  (cpu=4 network=offline)")
            }
            return (parts[0], JSONValue.string(parts[1]))
        }
        guard reset || !pairs.isEmpty else {
            throw Wrong("browser set <name>=<value>… | reset  (size=390x844 cpu=4 gpu=off)")
        }
        return ["reset": .bool(reset), "set": .object(Dictionary(pairs) { $1 })]
    }

    /// Reads a file for `browser upload` where the agent's files are, as its name, type and bytes in base64. It allows
    /// up to 10 MB, because the file crosses the socket and goes into the page as text.
    static func uploaded(_ typed: String, _ files: Files) throws -> JSONValue {
        let path = files.path(typed), name = (path as NSString).lastPathComponent
        guard let data = try files.read(path) else { throw Wrong("Can't read \(typed)") }
        guard data.count <= uploadLimit else { throw Wrong("\(name) is over 10 MB") }
        let type =
            UTType(filenameExtension: (path as NSString).pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        return .object(["name": .string(name), "type": .string(type), "data": .string(data.base64EncodedString())])
    }
    public static let uploadLimit = 10_000_000

    /// Returns an answer as an agent reads it at a glance: what was done to what and what came of it
    /// (`click e2 button "Idle" → nothing changed`), or where the page is, followed by the page's questions, downloads,
    /// and the lines it brought. Nil for an answer without that shape (a snapshot's text, eval's value), which is
    /// printed as it came.
    public static func text(_ action: BrowserAction, _ what: String, _ answer: JSONValue) -> String? {
        guard action != .eval, case .object(let fields) = answer else { return nil }   // Eval's value is the page's.
        if action == .screenshot { return fields["path"]?.string }
        if action == .record, let path = fields["path"]?.string {
            return fields["recording"]?.bool == true ? "recording → \(path) · kelp browser record stop ends it" : path
        }
        let page = "page \(ShellQuote.doubleQuoted(fields["title"]?.string ?? "")) \(fields["url"]?.string ?? "")"
        var lines: [String]
        switch action {
        case .ask:
            let said =
                switch fields["answer"]?.string {
                case "allow": "the user is done: the page is yours again"
                case "deny": "the user won't: the page stays theirs until they hand it back"
                case "gone": "asked no more: the page stays the user's until they hand it back"
                default: "no answer yet: the page stays the user's (kelp browser ask again waits more)"
                }
            lines = [said, page]
        case .login, .signup:
            let site = fields["site"]?.string ?? ""
            if let accounts = fields["accounts"]?.array {
                let rows = accounts.enumerated().map { at, account in
                    let purpose = account["for"]?.string.map { " (\($0))" } ?? ""
                    return "\(at + 1) \(account["user"]?.string ?? "")\(purpose)"
                }
                let more = fields["others"]?.string.map { places in
                    let first = places.prefix { $0 != " " }.lowercased()
                    return ["the user may have others in \(places): kelp browser login \(first) asks them"]
                }
                return ((rows.isEmpty ? ["no accounts for \(site)"] : ["accounts for \(site):"] + rows) + (more ?? []))
                    .joined(separator: "\n")
            }
            lines = (action == .signup ? ["password made and saved for \(site)"] : []) + ["signed in → \(page)"]
        case .open, .reload, .back, .info, .viewport, .wait:
            let found = action == .wait ? "shown · " : ""
            lines = [found + page + (fields["viewport"]?.string.map { " · viewport \($0)" } ?? "")]
        case .set:
            lines = fields["reopened"]?.bool == true ? ["the page opened again: its refs are new"] : []
        default:
            let came = [
                fields["upload"]?.string, fields["shows"]?.string.map { "shows " + ShellQuote.doubleQuoted($0) },
                fields["scroll"]?.string.map { "at " + $0 },
                fields["change"]?.string.map { $0 == "new page" ? "new " + page : $0 }
            ].compactMap { $0 }
            let head = [action.rawValue, what, fields["element"]?.string ?? ""].filter { !$0.isEmpty }.joined(
                separator: " ")
            lines = [head + " → " + (came.isEmpty ? "done" : came.joined(separator: ", "))]
        }
        if let conditions = fields["conditions"]?.string {
            lines.insert("page is " + conditions, at: action == .set ? 0 : 1)
        }
        if let form = fields["form"].flatMap(formLine) { lines.insert(form, at: min(1, lines.count)) }
        if let user = fields["userSignedIn"]?.string {
            lines.insert("the user signed your page in as \(user) (its refs are new)", at: 0)
        }
        if let runs = fields["runs"]?.string { lines.append(runs) }
        if fields["loading"]?.bool == true { lines.append("(still loading)") }
        if let error = fields["error"]?.string { lines.append("failed: " + error) }
        lines += (fields["dialogs"]?.array ?? []).compactMap(\.string).map { "dialog: " + $0 }
        lines += (fields["downloads"]?.array ?? []).compactMap(\.string).map { "download: " + $0 }
        if let shown = fields["page"]?.string ?? fields["new"]?.string, !shown.isEmpty { lines.append(shown) }
        return lines.joined(separator: "\n")
    }

    /// The line under a new page that shows a sign-in or sign-up form: what the agent signs in with there.
    static func formLine(_ form: JSONValue) -> String? {
        switch form["kind"]?.string {
        case "signIn":
            let count = form["accounts"]?.int ?? 0
            if count == 0, let others = form["others"]?.string {
                return
                    "sign-in form · none you may use yet: kelp browser login asks the user for theirs in \(others)"
            }
            guard count > 0 else {
                return "sign-in form · no accounts here: kelp browser signup on its sign-up page, or kelp browser ask"
            }
            return "sign-in form · \(count) account\(count == 1 ? "" : "s") you may use: kelp browser login"
        case "signUp": return "sign-up form · kelp browser signup --user … --for … makes an account Kelp keeps"
        default: return nil
        }
    }

    /// What an answer is about, for its line: the key pressed and the element (`press Enter e3`).
    public static func what(_ params: [String: JSONValue]) -> String {
        [params["key"]?.string, params["ref"]?.string ?? params["to"]?.string].compactMap { $0 }.joined(separator: " ")
    }

    /// Whether a URL's host is this Mac's loopback: localhost (or a name under it), 127.0.0.1, 0.0.0.0 or ::1.
    public static func isLoopback(host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return ["localhost", "127.0.0.1", "0.0.0.0", "::1", "[::1]"].contains(host) || host.hasSuffix(".localhost")
    }

    /// Whether a host is digits and dots alone.
    public static func isNumber(_ host: Substring) -> Bool {
        !host.isEmpty && host.allSatisfy { $0.isNumber || $0 == "." }
    }

    /// Returns the URL for an address as typed. A server on this Mac (`localhost:3000`, `app.localhost`) and a bare
    /// number (`192.168.1.4`) become http, and any other host https, one that begins with a digit (`9gag.com`) too.
    public static func address(_ typed: String) -> String {
        if typed.contains("://") || typed.hasPrefix("about:") || typed.hasPrefix("preview:") { return typed }
        let host = typed.prefix { !":/?#".contains($0) }
        return (isLoopback(host: String(host)) || isNumber(host) ? "http://" : "https://") + typed
    }
}
