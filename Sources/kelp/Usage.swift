import Core
import Foundation

/// What `usage` says about one command. A command line it doesn't describe stops before anything runs: `--help` prints
/// these lines, and a typo exits 2 with them.
struct Usage {
    /// The command's lines, with the lines that continue them.
    let text: String
    let command: String

    /// The lines whose first word names `command` (`merge|push` names both), each with the lines that continue it:
    /// those indented further, or starting with `|` or `[`.
    init?(_ command: String, in all: String = usage) {
        var lines: [String] = [], mine = false, indent = 0
        for line in all.split(separator: "\n") {
            let spaces = line.prefix { $0 == " " }.count
            if let names = Usage.names(line) { (mine, indent) = (names.contains(command), spaces) }
            if mine { lines.append(String(line.dropFirst(min(spaces, indent)))) }
        }
        guard !lines.isEmpty else { return nil }
        (text, self.command) = (lines.joined(separator: "\n"), command)
    }

    /// Where a command's free text starts: how many words come before it that aren't flags (the subcommand counts).
    /// From there every word is text (`kelp terminal send x npm test -- --watch`), never a flag. `commit add` has
    /// none: its files, then `-m`.
    static let freeText: [String: Int] = [
        "terminal send": 2, "report": 1, "commit": 0, "commit add": .max, "comment add": 3, "worktree note": 1,
        "session rename": 2, "settings set": 2, "run": 1, "call": 1, "task add": 1, "artifact new": 2,
        "artifact ask": 3, "artifact reply": 3, "artifact suggest": 2, "browser type": 2, "browser eval": 1,
        "browser ask": 1, "vm type": 2, "vm run": 2, "db query": 1, "ext search": 1
    ]

    /// The commands a line of `usage` starts, or nil for a line that continues the one before.
    static func names(_ line: Substring) -> [String]? {
        let indent = line.prefix { $0 == " " }.count
        guard indent <= 6, let first = line.dropFirst(indent).first, first.isLetter || first == "-" else { return nil }
        let word = line.dropFirst(indent).prefix { $0 != " " }
        return word.split(separator: "|").map(String.init).filter { $0.allSatisfy { $0.isLetter || $0 == "-" } }
    }

    /// The lines of the commands that start like `word`, for a mistyped command (`sesion`); all of `usage` when none
    /// does.
    static func near(_ word: String, in all: String = usage) -> String {
        let names = Set(all.split(separator: "\n").flatMap { Usage.names($0) ?? [] })
        let close = names.filter { word.count >= 3 && $0.hasPrefix(word.prefix(3)) }.sorted()
        return close.isEmpty ? all : close.compactMap { Usage($0, in: all)?.text }.joined(separator: "\n")
    }

    enum Verdict: Equatable {
        case help
        case unknown(String)
    }

    /// Whether the words after the command ask for help or hold a flag these lines don't name. Words after `--` are
    /// the command's own, and so are the word after a flag that takes a value (`--arg --oss`) and the command's free
    /// text once it starts (`freeText`). A word with a space in it is text, not a flag.
    func verdict(_ words: [String]) -> Verdict? {
        let sub = words.first { !$0.hasPrefix("-") }
        let textStarts = sub.flatMap { Usage.freeText["\(command) \($0)"] } ?? Usage.freeText[command]
        let flags = Set(text.matches(of: /--[a-z][a-z-]*/).map { String($0.output) })
        // `[--name value]` and `--name <value>`: what prose says of a flag (`with --outlive it's a tab`) isn't a value.
        let valued = Set(
            text.matches(of: /\[(--[a-z][a-z-]*) [^\]|]|(--[a-z][a-z-]*) </).compactMap {
                ($0.output.1 ?? $0.output.2).map(String.init)
            })
        var value = false, before = 0
        for word in words {
            if value {
                value = false
                continue
            }
            if word == "--" { return nil }
            if word == "--help" || word == "-h" { return .help }
            if !word.hasPrefix("-") || word.contains(" ") {   // not a flag: past `textStarts` of them, the rest is text
                if let textStarts, before >= textStarts { return nil }
                before += 1
                continue
            }
            guard word.hasPrefix("--") else { continue }   // a command's own short flag (`-m`)
            guard flags.contains(word) else { return .unknown(word) }
            value = valued.contains(word)
        }
        return nil
    }
}

extension Main {
    /// Stops a command line that `usage` doesn't describe before anything runs: `--help` prints the command's lines,
    /// and an unknown command or flag exits 2 with them. (`kelp commit --help` once committed everything, with that
    /// message.)
    static func vet(_ cmd: String) {
        guard let lines = Usage(cmd) else { misuse("no command “\(cmd)”", Usage.near(cmd)) }
        switch lines.verdict(args) {
        case .help?:
            print(lines.text)
            exit(0)
        case .unknown(let flag)?: misuse("\(cmd) has no \(flag)", lines.text)
        case nil: break
        }
    }

    /// A subcommand `cmd` doesn't have, or none given: exits 2 with `cmd`'s lines.
    static func misuse(_ cmd: String, _ sub: String?) -> Never {
        misuse(sub.map { "no command “\(cmd) \($0)”" } ?? "\(cmd) needs a command", Usage(cmd)?.text ?? usage)
    }

    /// A command line kelp can't read: says why and how it goes, on stderr, and exits 2.
    static func misuse(_ why: String, _ lines: String) -> Never {
        FileHandle.standardError.write(Data("kelp: \(why)\nusage:\n\(lines)\n".utf8))
        exit(2)
    }

    /// Returns the one id `prefix` starts, or exits 3 listing what it could have meant: the ids it starts, or when it
    /// starts none, every id. `row` describes an id there.
    static func unique(_ prefix: String, among ids: [String], _ kind: String, row: (String) -> String) -> String {
        let found = ids.filter { $0.hasPrefix(prefix) }
        if found.count == 1 { return found[0] }
        notFound(
            found.isEmpty ? "no \(kind) \(prefix)" : "\(prefix) is more than one \(kind)",
            (found.isEmpty ? ids : found).map { "\($0.count > 8 ? String($0.prefix(8)) : $0)  \(row($0))" })
    }

    /// Exits 3 saying `why`, with what could have been meant.
    static func notFound(_ why: String, _ rows: [String]) -> Never { fail(listing(why, rows), code: 3) }

    /// `why`, then the rows (ten at most), each on a line of its own.
    static func listing(_ why: String, _ rows: [String]) -> String {
        let lines = rows.prefix(10).map { "  " + $0 } + (rows.count > 10 ? ["  … and \(rows.count - 10) more"] : [])
        return ([why + (rows.isEmpty ? "" : ":")] + lines).joined(separator: "\n")
    }

    /// `--version`: this kelp's, and the service's it talks to.
    static func version() async throws {
        print("kelp \(version(beside: URL(fileURLWithPath: daemonBinary())) ?? "dev build")")
        print("service \(serviceVersion(try await connect().call(DaemonInfo())))")
    }

    /// The version of the app a binary is in (its Contents/MacOS), or nil for one outside an app: a build's.
    static func version(beside binary: URL) -> String? {
        let plist = binary.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
        return NSDictionary(contentsOf: plist)?["CFBundleShortVersionString"] as? String
    }

    /// The running service's version: its app's, while it is still the binary on disk there. One an update replaced is
    /// older than that.
    static func serviceVersion(_ info: DaemonInfo.Result) -> String {
        let onDisk = FileManager.default.modified(info.path)?.timeIntervalSince1970
        guard let built = info.binaryMTime, let onDisk, abs(built - onDisk) < 1 else {
            return "older than the app: Kelp › Restart Background Service… updates it"
        }
        return version(beside: URL(fileURLWithPath: info.path)) ?? "dev build"
    }
}
