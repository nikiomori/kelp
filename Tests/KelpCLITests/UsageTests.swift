import Core
import Foundation
import Testing

@testable import kelp

/// A command's lines are those its usage starts, with what continues them; `merge|push` starts both.
@Test func aCommandsUsageIsTheLinesItStarts() throws {
    let session = try #require(Usage("session")?.text)
    #expect(session.hasPrefix("session new") && session.contains("session stop") && session.contains("--outlive"))
    #expect(!session.contains("wait <session>"))
    #expect(Usage("merge")?.text == Usage("push")?.text && Usage("merge") != nil)
    #expect(Usage("vm")?.text.contains("| run <name>") == true)   // a sub-usage's own `|` lines continue it
    #expect(Usage("nope") == nil && Usage("usage") != nil)
    #expect(Usage.near("sesion").hasPrefix("session new"))   // a typo gets the lines of what it was meant to be
    #expect(Usage.near("zzz") == usage)
}

/// `--help` anywhere before `--` asks for help; a flag the command's usage doesn't name stops it, but not the value of
/// a flag that takes one, not words after `--`, and not text with a space in it.
@Test(
    arguments: [
        ("session", ["new", "--help"], Usage.Verdict.help),
        ("session", ["new", "-h"], .help),
        ("commit", ["--help"], .help),
        ("session", ["new", "--splt", "right"], .unknown("--splt")),
        ("session", ["new", "--outlive", "--bogus"], .unknown("--bogus")),   // `with --outlive it's` is prose, no value
        ("open", ["a.swift", "--wait"], .unknown("--wait")),
        ("open", ["a.swift", "--split=right"], .unknown("--split=right")),
        ("session", ["new", "--agent", "codex", "--arg", "--oss"], nil),
        ("vm", ["run", "box", "--", "ls", "--all"], nil),
        ("terminal", ["send", "ab12", "ls --all"], nil),
        ("terminal", ["send", "ab12", "ls", "--all"], nil),   // free text: never a flag
        ("terminal", ["send", "ab12", "npm", "test", "--", "--watch"], nil),
        ("terminal", ["send", "--splt", "ab12", "hi"], .unknown("--splt")),   // before the text, a flag is read
        ("terminal", ["send", "ab12", "--help"], .help),
        ("terminal", ["send", "ab12", "say", "--help"], nil),
        ("report", ["working", "fixing", "the", "--verbose", "flag"], nil),
        ("commit", ["fix", "--verbose", "parsing"], nil),
        ("commit", ["--amend", "fix"], .unknown("--amend")),
        ("commit", ["add", "a.swift", "--bogus", "-m", "x"], .unknown("--bogus")),
        ("vm", ["run", "box", "ls", "--all"], nil),
        ("wait", ["ab12", "--fr", "url"], .unknown("--fr")),   // no free text: flags after the session are read
        ("wait", ["ab12", "--for", "url", "--timeout", "1m"], nil),
        ("edit", ["--wait", "COMMIT_EDITMSG"], nil),
        ("browser", ["type", "e3", "hi", "--submit"], nil)
    ] as [(String, [String], Usage.Verdict?)])
func aCommandLineIsReadBeforeAnythingRuns(command: String, words: [String], verdict: Usage.Verdict?) throws {
    #expect(try #require(Usage(command)).verdict(words) == verdict)
}

/// Every flag the CLI reads is in its usage, or it would be refused as unknown.
@Test func everyFlagTheCLIReadsIsInItsUsage() throws {
    let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Sources/kelp")
    var read: Set<String> = []
    for file in try FileManager.default.contentsOfDirectory(atPath: folder.path) where file.hasSuffix(".swift") {
        let text = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
        read.formUnion(text.matches(of: /(?:flag|has|all|contains)\("(--[a-z][a-z-]*)"\)/).map { String($0.output.1) })
    }
    #expect(read.count > 40)
    #expect(read.subtracting(["--no-answer", "--told"]).filter { !usage.contains($0) }.sorted() == [])   // `hook`'s, unchecked
}

/// What a wrong id could have meant: ten rows at most, and how many more.
@Test func aWrongIdListsWhatItCouldMean() {
    #expect(Main.listing("no session zz", []) == "no session zz")
    #expect(
        Main.listing("ab is more than one session", ["ab12  a", "ab34  b"])
            == "ab is more than one session:\n  ab12  a\n  ab34  b")
    let many = Main.listing("no task x", (1...12).map(String.init)).split(separator: "\n")
    #expect(many.count == 12 && many.last == "  … and 2 more")
}

/// `--version` reads the app a binary is in; the service's is its app's while it is still the binary on disk there.
@Test func versionsComeFromTheAppTheBinaryIsIn() throws {
    let app = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("v-\(UUID().uuidString)/Kelp.app")
    defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
    let bin = app.appendingPathComponent("Contents/MacOS")
    try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    try (["CFBundleShortVersionString": "1.2.3"] as NSDictionary).write(
        to: app.appendingPathComponent("Contents/Info.plist"))
    let kelpd = bin.appendingPathComponent("kelpd")
    FileManager.default.createFile(atPath: kelpd.path, contents: Data())
    #expect(Main.version(beside: kelpd) == "1.2.3" && Main.version(beside: URL(fileURLWithPath: "/tmp/kelpd")) == nil)
    let built = try #require(FileManager.default.modified(kelpd.path)).timeIntervalSince1970
    func info(_ mtime: Double?) -> DaemonInfo.Result {
        .init(path: kelpd.path, binaryMTime: mtime, pid: 1, liveSessions: 0)
    }
    #expect(Main.serviceVersion(info(built)) == "1.2.3")
    #expect(Main.serviceVersion(info(built - 60)).hasPrefix("older than the app"))   // an update replaced it since
    #expect(Main.serviceVersion(info(nil)).hasPrefix("older than the app"))
}

/// `kelp terminal key`: a key by name (any case) is the bytes a terminal sends for it, ctrl+ a letter its control
/// code, alt+ a key Esc before it, one character itself; anything else isn't a key.
@Test(
    arguments: [
        ("esc", "\u{1B}"), ("Enter", "\r"), ("tab", "\t"), ("shift+tab", "\u{1B}[Z"), ("backspace", "\u{7F}"),
        ("up", "\u{1B}[A"), ("left", "\u{1B}[D"), ("pagedown", "\u{1B}[6~"), ("ctrl+c", "\u{03}"), ("CTRL+D", "\u{04}"),
        ("ctrl+[", "\u{1B}"), ("alt+b", "\u{1B}b"), ("alt+enter", "\u{1B}\r"), ("y", "y"), ("Y", "Y"),
        ("ctrl+1", nil), ("ctrl+", nil), ("f13", nil), ("enterr", nil)
    ] as [(String, String?)])
func aKeyByNameIsTheBytesATerminalSends(key: String, bytes: String?) {
    #expect(TerminalKeys.bytes(key) == bytes)
}
