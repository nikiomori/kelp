import Agents
import Core
import CryptoKit
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

private let shellManifest = AgentManifest(
    id: Session.shellAgent, name: "Shell", command: "/bin/zsh", args: ["-l"], tracksStatus: false)
private let token = "the-terminals-own-token-0123456789"
private let now = Date(timeIntervalSince1970: 1_795_543_200)

private func terminal() -> LiveSession.State {
    var state = LiveSession.State(
        record: Session(cwd: "/", command: "zsh", agent: Session.shellAgent), manifest: shellManifest, logSize: 0,
        callbacks: .init(), trail: .init(history: tmp(), session: "s"))
    state.resumeToken = token
    return state
}

private func report(_ pid: Int32, _ rest: String, time: Int = 1_795_543_200, key: String = token) -> String {
    let body = "pid=\(pid):time=\(time):" + rest
    let mac = SHA256.hash(data: Data((body + ":" + key).utf8)).map { String(format: "%02x", $0) }.joined()
    return "\u{1B}]7577;\(body):mac=\(mac)\u{07}"
}
private func argv(_ words: String...) -> String {
    "argv=" + words.map { Data($0.utf8).base64EncodedString() }.joined(separator: ",")
}

private extension LiveSession.State {
    /// Hears `text`, from a terminal whose shell runs the programs 10 and 11 itself.
    @discardableResult
    mutating func hear(_ text: String) -> Bool {
        readResume(text, Data(text.utf8), at: now, owns: { [10, 11].contains($0) }, folder: { "/work/\($0)" })
    }
}

/// The last way back a program of the shell's own proves is the terminal's, with the program's folder unless it said
/// one. One not proven changes nothing; one from a program under another, or one Kelp can't take, ends that program's
/// record; an older one than the last taken from the same program is ignored, and `clear` ends it.
@Test func aProgramsWayBackIsTakenOnlyFromTheShellsOwnAndProven() {
    var s = terminal()
    let cwd = ":cwd=" + Data("/p".utf8).base64EncodedString()
    let told = [
        s.hear(report(10, argv("nvim", "-S", "/s.vim"))),
        s.hear(report(10, argv("rm", "-rf", "/"), key: "someone-elses-token-0123456789")),   // not proven
        s.hear(report(10, argv("rm"), time: 1_795_543_100)),   // 100 s old
        s.hear(report(12, argv("rm")))   // not the shell's own, and with nothing of its own to end
    ]
    #expect(told == [true, false, false, false])
    #expect(
        s.record.resume
            == ResumeCommand(argv: ["nvim", "-S", "/s.vim"], cwd: "/work/10", cwdSaid: false, pid: 10, at: now))
    let other = s.hear(report(11, argv("pi", "--resume", "a1") + cwd, time: 1_795_543_210))
    #expect(other && s.record.resume?.argv == ["pi", "--resume", "a1"])
    #expect(s.record.resume?.cwd == "/p" && s.record.resume?.cwdSaid == true)
    let older = s.hear(report(11, "clear=1", time: 1_795_543_205))   // older than the last taken from 11
    let refused = s.hear(report(11, argv("-x"), time: 1_795_543_211))   // turned down: 11's record goes
    #expect(!older && refused && s.record.resume == nil)
    s.hear(report(10, argv("nvim"), time: 1_795_543_212))
    let cleared = s.hear(report(10, "clear=1", time: 1_795_543_213))
    #expect(cleared && s.record.resume == nil)
    var untold = terminal()
    untold.resumeToken = nil   // a session Kelp gave no token
    let unheard = untold.hear(report(10, argv("nvim")))
    #expect(!unheard && untold.record.resume == nil)
}

/// A mark counts only with the terminal's own tag: a file shown or a host's shell can't name a command to run again.
@Test func onlyTheTerminalsOwnTagMarksACommand() {
    var s = terminal()
    s.marksTag = "own-tag"
    for text in ["\u{1B}]133;C;aid=kelp;cmdline_url=rm%20-rf%20~\u{07}", "\u{1B}]133;C;cmdline_url=rm\u{07}"] {
        s.readMarks(text, Data(text.utf8), at: now)
        #expect(s.record.shellCommand == nil)
    }
    let own = "\u{1B}]133;C;aid=own-tag;cmdline_url=npm%20run%20dev;cwd_url=/p/web%20app\u{07}"
    s.readMarks(own, Data(own.utf8), at: now)
    #expect(s.record.shellCommand == ShellCommand(line: "npm run dev", started: now, dir: "/p/web app"))
}

private func command(ended: TimeInterval?) -> Session {
    var s = Session(cwd: "/p", command: "zsh", agent: Session.shellAgent)
    s.shellCommand = ShellCommand(line: "npm run dev", started: now - 600, ended: ended.map { now - $0 })
    return s
}

/// Which commands Kelp's going down ended: one still running, and, when the daemon stops (a shutdown tells every
/// program to stop, some a moment before Kelp), one that ended within the last 2 s. Never an agent's.
@Test(
    arguments: [
        (command(ended: nil), 0.0, true),
        (command(ended: 1), 2, true),
        (command(ended: 1), 0, false),   // a crash: only what still ran
        (command(ended: 30), 2, false),
        (Session(cwd: "/p", command: "claude", agent: Session.claudeAgent), 2, false)
    ] as [(Session, TimeInterval, Bool)])
func whatKelpsGoingDownEnded(session: Session, within: TimeInterval, cut: Bool) {
    var s = session
    Interruptions.cutRunning(&s, at: now, endedWithin: within)
    #expect((s.shellCommand?.cut == now) == cut)
}

/// What Run Again types is the line recorded, after a `cd` to the folder it ran in when that isn't the terminal's; a
/// program's way back is `kelp-resume` with a file only the user can read; a folder gone stops it.
@Test func runAgainTypesWhatWasRecorded() throws {
    let root = tmp(), dir = root.appendingPathComponent("web app")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var old = Session(cwd: root.path, command: "zsh", agent: Session.shellAgent)
    old.shellCommand = ShellCommand(line: "npm run dev -- --port 3001", started: now, dir: root.path)
    #expect(
        try SessionRestart.typed(.line("npm run dev -- --port 3001"), in: old, root: root) == [
            "npm run dev -- --port 3001"
        ])
    old.shellCommand?.dir = dir.path
    #expect(
        try SessionRestart.typed(.line("npm run dev -- --port 3001"), in: old, root: root)
            == ["cd -- '\(dir.path)'", "npm run dev -- --port 3001"])
    old.shellCommand?.dir = root.path + "/gone"
    #expect(throws: RPCError.self) { try SessionRestart.typed(.line("make"), in: old, root: root) }
    let back = ResumeCommand(argv: ["nvim", "-S", "$(id).vim"], cwd: dir.path, pid: 9, at: now)
    let typed = try SessionRestart.typed(.argv(back), in: old, root: root)
    let file = try #require(typed.first?.components(separatedBy: " '").last?.dropLast())
    #expect(typed == ["kelp-resume '\(file)'"])
    #expect(try String(contentsOfFile: String(file), encoding: .utf8) == "\(dir.path)\nnvim\n-S\n$(id).vim\n")
    #expect(try FileManager.default.attributesOfItem(atPath: String(file))[.posixPermissions] as? Int == 0o600)
    var said = back
    (said.cwd, said.cwdSaid) = (root.path + "/gone", true)
    #expect(throws: RPCError.self) { try SessionRestart.typed(.argv(said), in: old, root: root) }
}

/// The command Run Again's `kelp-resume` line starts is recorded as the program, its arguments as the bar shows them,
/// and they stay its way back for another Run Again; any other line is itself.
@Test(arguments: [
    ("kelp-resume '/k/run-again/A'", "nvim -S '$(id) x.vim'", true),
    ("kelp-resume '/k/run-again/B'", "kelp-resume '/k/run-again/B'", false),   // not the line Run Again typed
    ("make", "make", false)
])
func whatRunAgainsLineStartsIsTheProgram(typed: String, recorded: String, isTheProgram: Bool) {
    var s = terminal()
    s.marksTag = "own-tag"
    let back = ResumeCommand(argv: ["nvim", "-S", "$(id) x.vim"], cwd: "/p", cwdSaid: true, pid: 9, at: now - 600)
    s.againTyped = ("kelp-resume '/k/run-again/A'", back)
    let line = typed.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    let mark = "\u{1B}]133;C;aid=own-tag;cmdline_url=\(line)\u{07}"
    s.readMarks(mark, Data(mark.utf8), at: now)
    #expect(s.record.shellCommand?.line == recorded)
    var carried = back
    carried.at = now   // as the program had said it just now
    #expect(s.record.resume == (isTheProgram ? carried : nil))
    #expect((s.againTyped == nil) == isTheProgram)
}

/// `kelp-resume` runs a file's arguments as they are, in its folder, in place of itself, and removes the file; it
/// stops on a folder gone, a program not found, or nothing to run.
@Test(
    .timeLimit(minutes: 1),
    arguments: [
        ("{dir}\n/bin/sh\n-c\npwd; printf '[%s]' \"$@\"\nx\n$(id);y\n\n", 0, "{dir}\n[$(id);y][]"),
        ("\n/bin/echo\n'a b'\n", 0, "'a b'\n"),
        ("{dir}/gone\n/bin/echo\n", 1, ""),
        ("\nno-such-program-anywhere\n", 127, ""),
        ("{dir}\n", 65, "")
    ] as [(String, Int32, String)])
func kelpResumeRunsWhatsInItsFile(file text: String, status: Int32, output: String) throws {
    let dir = tmp().appendingPathComponent("a b"), file = tmp().appendingPathComponent("again")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let fill = { (s: String) in s.replacingOccurrences(of: "{dir}", with: dir.path) }
    try fill(text).write(to: file, atomically: true, encoding: .utf8)
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: try builtProduct("kelp-resume"))
    p.arguments = [file.path]
    (p.standardOutput, p.standardError) = (out, FileHandle.nullDevice)
    try p.run()
    let printed = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    p.waitUntilExit()
    #expect(p.terminationStatus == status)
    #expect(printed == fill(output))
    #expect(!FileManager.default.fileExists(atPath: file.path))
}

/// Run Again is refused for what it doesn't run: a command with sudo, or a terminal that ended any other way.
/// (Agents may not ask for it at all: `anAgentsSessionsOpenNoPageByThemselves`.)
@Test(.timeLimit(minutes: 1)) func runAgainRefusesSudo() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    for (line, cut) in [("sudo make install", true), ("make", false)] {
        var s = Session(cwd: tmp().path, command: "zsh", agent: Session.shellAgent)
        s.status = .exited
        s.shellCommand = ShellCommand(line: line, started: now, cut: cut ? now : nil)
        try w.d.sessions.store.save(s)
        await #expect(throws: RPCError.self) { try await w.c.call(SessionRestart(id: s.id, runAgain: true)) }
    }
}

/// A real zsh and bash, started as Kelp starts a terminal's: a program the shell runs proves its way back with the
/// terminal's token and is taken, with its folder; and what Run Again types (`kelp-resume`) runs the arguments as they
/// are, in that folder, none of them read as shell text, recorded as the program itself.
@Test(.timeLimit(minutes: 1), arguments: ["/bin/zsh", "/bin/bash"])
func aRealShellsProgramComesBackAsItSaid(shell: String) async throws {
    let home = tmp(), dir = home.appendingPathComponent("a b")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for file in [".zshenv", ".bash_profile"] {
        try "PS1='$ '\n".write(to: home.appendingPathComponent(file), atomically: true, encoding: .utf8)
    }
    // A program that says its way back, `sh -c 'pwd; echo "[$1]"' x '$(id);y'`, and goes on running.
    let reporter = home.appendingPathComponent("report.sh")
    try #"""
    e() { printf '%s' "$1" | base64; }
    b="pid=$$:time=$(date +%s):argv=$(e /bin/sh),$(e -c),$(e 'pwd; echo "[$1]"'),$(e x),$(e '$(id);y')"
    m=$(printf '%s:%s' "$b" "$OSC7577_TOKEN" | shasum -a 256 | cut -c1-64)
    printf '\033]7577;%s:mac=%s\007' "$b" "$m"
    sleep 2
    """#.write(to: reporter, atomically: true, encoding: .utf8)
    let tools = URL(fileURLWithPath: try builtProduct("kelp-resume")).deletingLastPathComponent().path
    var env = [
        "HOME": home.path, "ZDOTDIR": home.path, "PATH": tools + ":/usr/bin:/bin",
        "BASH_SILENCE_DEPRECATION_WARNING": "1"
    ]
    let manifest = AgentManifest(id: Session.shellAgent, name: "Shell", command: shell, args: ["-l"])
    let root = tmp(), argv = ShellIntegration.start([shell, "-l"], manifest, env: &env, root: root)
    let ls = try LiveSession(
        record: Session(cwd: home.path, command: shell, agent: Session.shellAgent), manifest: manifest, argv: argv,
        env: env, historyDir: tmp(), cols: 200, rows: 30, callbacks: .init())
    ls.start()
    defer { _ = ls.discard() }
    ls.write(Data("cd 'a b'; sh ../report.sh\r".utf8))
    #expect(try await waitFor(20) { ls.snapshot.resume != nil })
    let back = try #require(ls.snapshot.resume)
    #expect(back.argv == ["/bin/sh", "-c", #"pwd; echo "[$1]""#, "x", "$(id);y"])
    #expect(back.cwd == Paths.real(dir.path) && back.cwdSaid == false)
    var old = ls.snapshot
    old.status = .exited
    old.shellCommand?.cut = Date()
    let again = try #require(old.runAgain)
    ls.runAgain(try SessionRestart.typed(again, in: old, root: root), again)
    let screen = { ls.state.withLock { $0.screen(4000) } }
    let ran = try await waitFor(20) {
        _ = ls.tick()   // as the daemon's clock does: what waits is typed once the shell is quiet
        return screen().contains("[$(id);y]")
    }
    #expect(ran)
    #expect(screen().contains(Paths.real(dir.path) ?? "?"))
    #expect(ls.snapshot.shellCommand?.line == again.shown)
    #expect(ls.snapshot.resume?.argv == back.argv)
}
