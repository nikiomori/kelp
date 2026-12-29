import Agents
import Core
import Foundation
import GRDB
import GitKit
import Testing
import os

@testable import Daemon

/// A send to a paused agent that can't wake says so: the reply waits for the wake. It used to answer OK at once and log
/// the failure, so `kelp send` and the app showed nothing. An attach says why once: it isn't tried a second time on
/// the slow path.
@Test func aSendWhoseWakeFailsSaysSo() async throws {
    let w = try daemon(agents: [
        AgentManifest(
            id: "gone", name: "Gone", command: "/bin/zsh", args: ["-c", "echo ready; exec cat"],
            resumeArgs: ["--resume"])
    ])
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "gone"))
    w.d.sessions.pauseOne(s.id)
    #expect(try await w.c.call(SessionList()).first { $0.id == s.id }?.status == .paused)
    try FileManager.default.removeItem(at: w.root.appendingPathComponent("agents/gone.json"))   // nothing to wake it with
    let before = w.d.sessions.wakeTries.withLock { $0 }
    await #expect(throws: RPCError.self) { _ = try await w.c.call(SessionAttach(id: s.id)) }
    #expect(w.d.sessions.wakeTries.withLock { $0 } - before == 1)
    await #expect(throws: RPCError.self) { _ = try await w.c.call(SessionSend(id: s.id, text: "hello")) }
}

/// A write to a session whose program has ended says so, also before its exited record is saved and the session leaves
/// `live`: it used to go through then, so a client that saw the session listed as exited could still write to it.
@Test func aWriteAfterTheProgramEndedSaysSoBeforeItsRecordIsSaved() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, command: "echo ready; exec head -n 1"))
    #expect(try await waitFor(30) { w.d.sessions.existing(s.id)?.startedUp == true })
    let ls = try #require(w.d.sessions.existing(s.id))
    let held = DispatchSemaphore(value: 0)
    ls.inOrder { held.wait() }   // the exited record waits behind this, so the session stays in `live`
    defer { held.signal() }
    _ = try await w.c.call(SessionWrite(id: s.id, text: "x\r"))   // head reads its line and exits
    #expect(try await waitFor(10) { ls.snapshot.status == .exited })
    #expect(w.d.sessions.existing(s.id) === ls)
    do {
        _ = try await w.c.call(SessionWrite(id: s.id, text: "y"))
        Issue.record("the write went through")
    } catch let error as RPCError {
        #expect(error.message.contains("has ended"), "\(error.message)")
    }
}

/// A send with its Return never lands on a line the user is half-way through typing: it would send their line with it.
/// It's refused until they send or clear it; text that isn't sent (a reference) still goes in beside theirs.
@Test func aSendDoesntSendTheUsersHalfWrittenLine() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, command: "stty -echo; echo ready; exec cat"))
    func screen() async throws -> String { try await w.c.call(SessionRead(id: s.id)) }
    func keys(_ k: String) async throws {
        _ = try await w.c.call(SessionWrite(id: s.id, base64: Data(k.utf8).base64EncodedString()))
    }
    #expect(try await waitFor(10) { try await screen().contains("ready") })
    #expect(try await waitFor(30) { w.d.sessions.existing(s.id)?.startedUp == true })   // sends go straight in
    try await keys("half")
    await #expect(throws: RPCError.self) { _ = try await w.c.call(SessionSend(id: s.id, text: "hello")) }
    _ = try await w.c.call(SessionSend(id: s.id, text: " ref", enter: false))
    try await keys("\u{15}")   // ⌃U: their line is gone (the terminal's kill character for cat, too)
    _ = try await w.c.call(SessionSend(id: s.id, text: "hello"))
    #expect(try await waitFor(10) { try await screen().contains("hello") })
    #expect(!(try await screen()).contains("half"))
}

/// Keys the user presses while a send waits for its Return (up to 0.3 s, so the agent takes the text as typed) land after
/// that Return: they used to go in between, and the Return sent them with the prompt ("hellox").
@Test func keysPressedDuringASendComeAfterItsReturn() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, command: "stty -echo; echo ready; exec cat"))
    func screen() async throws -> String { try await w.c.call(SessionRead(id: s.id)) }
    #expect(try await waitFor(10) { try await screen().contains("ready") })
    #expect(try await waitFor(30) { w.d.sessions.existing(s.id)?.startedUp == true })   // the send is typed now
    _ = try await w.c.call(SessionSend(id: s.id, text: "hello"))
    _ = try await w.c.call(SessionWrite(id: s.id, base64: Data("x\r".utf8).base64EncodedString()))   // within its 0.3 s
    func lines() async throws -> [String] {
        try await screen().split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
    }
    #expect(try await waitFor(10) { try await lines().contains("x") })
    #expect(try await lines().suffix(2) == ["hello", "x"])
}

/// On a busy Mac an agent may draw something else (its logo blinks) long before it reads what was sent, and then the text
/// in two goes. An Enter read together with the text would be one more line of it, for Codex also one right after it, so
/// it comes once all of the text has stood in the agent's field for a moment.
@Test(arguments: [(Session.claudeAgent, "0"), ("codex", "0.1")])
func enterWaitsForABusyAgentToShowTheText(agent: String, tooSoon: String) async throws {
    let script = tmp().appendingPathComponent("busy.pl")
    try FileManager.default.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
    try #"""
    use Time::HiRes qw(sleep time); use IO::Select; $| = 1; system('stty raw -echo'); print "\e[?2004hready\r\n> ";
    my ($in, $field, $shown) = (IO::Select->new(\*STDIN), '', 0);
    while (sysread(STDIN, my $keys, 1000)) {
        my $isPart = time - $shown < \#(tooSoon);
        print "\e7\e[1;1H*\e8"; sleep 0.6;
        while ($in->can_read(0)) { sysread(STDIN, $keys, 1000, length $keys) or last }
        if ($keys eq "\r" && !$isPart) { print "\r\nheard $field;\r\n> "; $field = ''; next }
        $field .= $keys; my ($first, $rest) = $keys =~ /(...)(.*)/s ? ($1, $2) : ($keys, '');
        print $first; sleep 0.2; print $rest =~ s/\r/\r\n  /gr; $shown = time;
    }
    """#.write(to: script, atomically: true, encoding: .utf8)
    let w = try daemon(agents: [
        AgentManifest(id: agent, name: agent, command: "/usr/bin/perl", args: [script.path])
    ])
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, agent: agent))
    #expect(try await waitFor(30) { w.d.sessions.existing(s.id)?.startedUp == true })
    _ = try await w.c.call(SessionSend(id: s.id, text: "fix it"))
    #expect(try await waitFor(10) { try await w.c.call(SessionRead(id: s.id)).contains("heard fix it;") })
}

/// How many hundredths of a second after a send's text its Enter comes. Claude Code gets it as soon as it shows the text.
/// A command's or a file's list opens a moment later, a text may be drawn in a way of the agent's own, and Codex would
/// take so quick an Enter for a part of a paste: they get theirs 0.3 s on, and so does a picture sent alone, with nothing
/// typed after it. One that shows nothing hasn't read the text.
@Test(arguments: [
    ("claude", "fix it", "$keys", 0..<25), ("claude", "/context", "$keys", 28..<150),
    ("claude", "read @a.swift", "$keys", 28..<150), ("claude", "fix it", "it fix", 28..<150),
    ("claude", "fix it", "", 290..<500), ("codex", "fix it", "$keys", 28..<150), ("codex", "fix it", "..", 28..<150),
    ("claude", "/tmp/kelp-shot/a.png", "$keys", 28..<150), ("codex", "/tmp/kelp-shot/a.png", "$keys", 28..<150)
])
func enterComesOnceTheAgentShowsTheText(agent: String, text: String, shown: String, within: Range<Int>) async throws {
    let script = tmp().appendingPathComponent("gap.pl")
    try FileManager.default.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
    try #"""
    use Time::HiRes 'time'; $| = 1; system('stty raw -echo'); print "\e[?2004hready\r\n> "; my ($n, $at) = (0, 0);
    while (sysread(STDIN, my $keys, 1000)) {
        $at ||= time;
        if ($keys =~ /\r/) { $n++; printf "\r\ngap%d=%03d;\r\n> ", $n, 100 * (time - $at); $at = 0 }
        else { print "\#(shown)" }
    }
    """#.write(to: script, atomically: true, encoding: .utf8)
    let w = try daemon(agents: [
        AgentManifest(id: agent, name: agent, command: "/usr/bin/perl", args: [script.path], pictures: .bare)
    ])
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, agent: agent))
    #expect(try await waitFor(30) { w.d.sessions.existing(s.id)?.startedUp == true })
    var gaps: [Int] = []
    for sent in 1...5 where !gaps.contains(where: within.contains) {   // a busy Mac can be late once
        _ = try await w.c.call(SessionSend(id: s.id, text: text))
        var gap: Int?
        _ = try await waitFor(10) {
            let screen = try await w.c.call(SessionRead(id: s.id))
            gap = screen.components(separatedBy: "gap\(sent)=").dropFirst().first.flatMap { Int($0.prefix(3)) }
            return gap != nil
        }
        gaps.append(try #require(gap))
    }
    #expect(gaps.contains(where: within.contains), "\(gaps)")
}

/// Keys that mean something else when they come at once keep their time apart when the first of them waits, as its
/// terminal just got a new size (`PTY.toNotice`): a text and its Enter, a picture and the words after it, and the two
/// Esc that stop some agents. The agent here draws 0.02 s after a resize, and at once when it reads something.
@Test(
    arguments: [
        ("fix it", "fix it", #"\r"#, 40), ("PICTURE Look", #"a\.png"#, "Look", 140), (nil, #"\e"#, #"\e"#, 140)
    ] as [(String?, String, String, Int)])
func aResizeDoesntBringKeysTogether(sent: String?, first: String, then: String, apart: Int) async throws {
    // Says how many ms after `first` it read `then`.
    let run = #"""
        use Time::HiRes 'time'; use IO::Select; $| = 1; system('stty raw -echo'); print "\e[?2004hready\r\n";
        my ($in, $got, $n, $draw, @at) = (IO::Select->new(\*STDIN), '', 0, 0); $SIG{WINCH} = sub { $draw = time + 0.02 };
        while (1) {
            if ($draw && time > $draw) { print "."; $draw = 0 }
            $in->can_read(0.005) or next;
            sysread(STDIN, my $keys, 1000) or last; $got .= $keys; push @at, (time) x length $keys; print ".";
            $got =~ /FIRST.*?THEN/s or next;
            printf "gap%d=%d;\r\n", ++$n, 1000 * ($at[$+[0] - 1] - $at[$-[0]]); ($got, @at) = ('');
        }
        """#.replacingOccurrences(of: "FIRST", with: first).replacingOccurrences(of: "THEN", with: then)
    let w = try daemon(agents: [
        AgentManifest(
            id: "claude", name: "claude", command: "/usr/bin/perl", args: ["-e", run], stopKeys: ["\u{1B}", "\u{1B}"],
            pictures: .named)
    ])
    defer { w.d.stop() }
    let picture = w.root.appendingPathComponent("a.png")
    try Data().write(to: picture)
    let id = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "claude")).id
    let live = try #require(w.d.sessions.existing(id))
    #expect(try await waitFor(30) { live.startedUp && live.takesPastes })
    var gaps: [Int] = []
    for turn in 1...5 where gaps.max() ?? 0 < apart {   // on a busy Mac the agent can read both late, at once
        _ = try await w.c.call(SessionReport(id: id, state: sent == nil ? "working" : "idle"))
        live.state.withLock { $0.stopKeyAt = .distantPast }
        _ = try await w.c.call(SessionResize(id: id, cols: 90 + turn, rows: 30))
        if let sent {
            let text = sent.replacingOccurrences(of: "PICTURE", with: ShellQuote.escapedPath(picture.path))
            _ = try await w.c.call(SessionSend(id: id, text: text))
        } else {
            _ = try await w.c.call(SessionStop(id: id))
        }
        var gap: Int?
        _ = try await waitFor(10) {
            let said = try await w.c.call(SessionRead(id: id)).components(separatedBy: "gap\(turn)=")
            gap = said.dropFirst().first.flatMap { Int($0.prefix { $0 != ";" }) }
            return gap != nil
        }
        gaps.append(try #require(gap))
    }
    #expect(gaps.max() ?? 0 >= apart, "\(gaps)")
}

/// A dialog that opens between a send's text and its Return doesn't take that Return as its answer: the first option is
/// usually "Yes". The text stays a draft for the user to read.
@Test func aDialogOpeningDuringASendKeepsItsReturn() async throws {
    let script = tmp().appendingPathComponent("dialog.sh")
    try FileManager.default.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
    try #"""
    stty -echo -icanon -icrnl
    echo ready
    dd bs=1 count=1 2>/dev/null >/dev/null
    printf '\n\xe2\x9d\xaf 1. Yes\n  2. No\n'
    while :; do
      case "$(dd bs=1 count=1 2>/dev/null | od -An -c)" in *'\r'*|*'\n'*) echo ANSWERED;; *z*) echo SEEN;; esac
    done
    """#.write(to: script, atomically: true, encoding: .utf8)
    let w = try daemon()
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, command: "/bin/bash \(script.path)"))
    func screen() async throws -> String { try await w.c.call(SessionRead(id: s.id)) }
    #expect(try await waitFor(10) { try await screen().contains("ready") })
    #expect(try await waitFor(30) { w.d.sessions.existing(s.id)?.startedUp == true })
    _ = try await w.c.call(SessionSend(id: s.id, text: "hello"))
    #expect(try await waitFor(5) { try await screen().contains("2. No") })
    #expect(try await waitFor(5) { w.d.sessions.existing(s.id)?.state.withLock(\.kept.draftWaiting) == true })
    _ = try await w.c.call(SessionWrite(id: s.id, text: "z"))   // read after anything typed before it
    #expect(try await waitFor(5) { try await screen().contains("SEEN") })
    #expect(!(try await screen()).contains("ANSWERED"))
}

/// Numbered lines the send itself put beside the input box's cursor look like a menu, and they still get their Return,
/// also from an agent that puts each line in its place without a line break (Codex).
@Test(arguments: ["1. fix the tests", "1. fix the tests\n2. run them"])
func aSendThatLooksLikeAMenuIsStillSent(text: String) async throws {
    let script = #"""
        $| = 1; system('stty raw -echo'); print "\e[?2004hready\e[4;1H\xE2\x80\xBA ";
        while (sysread(STDIN, my $in, 1000)) {
            if ($in eq "\r") { print "\e[8;1Hsent"; next }
            $in =~ s/\e\[20[01]~//g; my $row = 4; print "\e[${\ $row++};3H$_" for split /\n/, $in;
        }
        """#
    let agent = AgentManifest(id: "list", name: "list", command: "/usr/bin/perl", args: ["-e", script])
    let w = try daemon(agents: [agent])
    defer { w.d.stop() }
    let id = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "list")).id
    let live = try #require(w.d.sessions.existing(id))
    #expect(try await waitFor(30) { live.startedUp && live.takesPastes })
    _ = try await w.c.call(SessionSend(id: id, text: text))
    #expect(try await waitFor(10) { try await w.c.call(SessionRead(id: id)).contains("sent") })
}

/// A CI read that failed (no network just after a wake) is tried again: it used to end the polling until a push. Till
/// then, the mark says what went wrong.
@Test func aFailedCIReadIsTriedAgain() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let (sent, again) = await w.d.topic(.init(topic: .ci, key: "no-such-workspace")).read(false)
    #expect(again != nil)
    let event = try JSONDecoder().decode(JSONValue.self, from: try #require(sent))
    #expect(event["method"]?.string == CIEvent.name && event["params"]?["error"]?.string?.isEmpty == false)
}

/// A banner answers the question it showed. Its session asks something else by now, or several things (the summary is the
/// newest, the screen the oldest): nothing is pressed, and the caller shows the agent.
@Test func aBannerAnswersOnlyTheQuestionItShowed() async throws {
    let script =
        #"stty -icanon -echo; printf 'Do you want to proceed?\n\xe2\x9d\xaf 1. Yes\n  2. No\n'; IFS= read -rsn1 k; [[ -z "$k" ]] && echo ALLOWED; sleep 30"#
    let p = try daemon(agents: [
        AgentManifest(id: "menu", name: "Menu", command: "/bin/bash", args: ["-c", script])
    ])
    defer { p.d.stop() }
    let s = try await p.c.call(SessionCreate(cwd: p.root.path, agent: "menu"))
    func screen() async throws -> String { try await p.c.call(SessionRead(id: s.id)) }
    #expect(try await waitFor(5) { try await screen().contains("2. No") })
    let ls = try #require(p.d.sessions.existing(s.id))
    ls.hook(.waiting, message: "Allow rm -rf build?", asker: "")
    #expect(try await p.c.call(SessionChoose(id: s.id, answer: "allow", question: "Allow npm test?")) == false)
    ls.hook(.waiting, message: "Allow rm -rf build?", asker: "a subagent")
    #expect(try await p.c.call(SessionChoose(id: s.id, answer: "allow", question: "Allow rm -rf build?")) == false)
    #expect(ls.state.withLock { $0.steering == nil })   // nothing set to press it later either
    #expect(!(try await screen()).contains("ALLOWED"))
    ls.state.withLock { $0.kept.asking["a subagent"] = nil }
    #expect(try await p.c.call(SessionChoose(id: s.id, answer: "allow", question: "Allow rm -rf build?")))
    #expect(try await waitFor(5) { try await screen().contains("ALLOWED") })
}

/// An idle pause ends the program: a half-typed line or an unread draft in its box would go with it.
@Test func anIdlePauseLeavesUnsentText() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, command: "exec cat"))
    let ls = try #require(w.d.sessions.existing(s.id))
    ls.state.withLock { $0.kept.typing = "half" }
    #expect(!ls.letGoIdle(seen: ls.inputs))
    ls.state.withLock {
        $0.kept.typing = ""
        $0.kept.draftWaiting = true
    }
    #expect(!ls.letGoIdle(seen: ls.inputs))
    ls.state.withLock { $0.kept.draftWaiting = false }
    #expect(ls.letGoIdle(seen: ls.inputs))
}

/// A worktree an agent just made has nothing in it yet, so it looks clean: Remove Clean Worktrees keeps it, however
/// the agent's folder is spelled (git prints /private/tmp for /tmp).
@Test func removingCleanWorktreesLeavesOneAnAgentRunsIn() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w),
        repo = try #require(try await w.c.call(RepoList()).first { $0.id == wt.repoId })
    let paths = ["linked", "respelled"].map { w.root.appendingPathComponent($0).path }
    for (path, spelled) in zip(paths, ["", "/private"]) {
        let branch = URL(fileURLWithPath: path).lastPathComponent
        _ = try Git.run(["worktree", "add", "-q", "-b", branch, path], cwd: repo.path, remotes: .none)
        #expect(path.hasPrefix("/tmp/"))
        _ = try await w.c.call(SessionCreate(cwd: spelled + path, worktreeId: wt.id, command: "exec cat"))
    }
    let listed = try await w.c.call(RepoWorktreeSizes(id: repo.id)).map(\.path)
    let kept = try await w.c.call(RepoRemoveWorktrees(id: repo.id, paths: listed))
    #expect(kept.removed.isEmpty && kept.kept.count == 2, "\(kept)")
    #expect(kept.kept.values.allSatisfy { $0.contains("agent") }, "\(kept)")
    #expect(paths.allSatisfy { FileManager.default.fileExists(atPath: $0) })
}

/// What the user typed and hasn't sent, followed from their keys.
@Test func theUsersUnsentLineIsFollowedFromTheirKeys() {
    var s = LiveSession.State(
        record: Session(cwd: "/", command: "cat"),
        manifest: AgentManifest(id: "custom", name: "Custom", command: "/bin/cat"),
        logSize: 0, callbacks: .init(), trail: .init(history: tmp(), session: "s"))
    func keys(_ k: String) -> String? { s.noteTyping(Data(k.utf8)) }
    _ = keys("fix the")
    #expect(s.kept.typing == "fix the")
    _ = keys("\u{7F}\u{7F}")
    #expect(s.kept.typing == "fix t")
    _ = keys("\u{17}")
    #expect(s.kept.typing == "fix ")   // ⌃W
    _ = keys("x\u{1B}\u{7F}")
    _ = keys("\u{1B}\u{7F}")
    #expect(s.kept.typing.isEmpty)   // "x", then ⌥⌫ twice
    _ = keys("\u{1B}[A")
    #expect(s.kept.typing.isEmpty)   // an arrow
    _ = keys("\u{1B}[200~two\rlines\u{1B}[201~")
    #expect(s.kept.typing == "two\nlines")   // a paste's newlines don't send it
    _ = keys("\u{3}")
    #expect(s.kept.typing.isEmpty)   // ⌃C
    #expect(keys("fix the login bug\r") == "fix the login bug")   // sent: the first prompt, which names the session
    #expect(s.kept.typing.isEmpty)
    #expect(keys("and the tests\r") == nil)
    // As the kitty keyboard protocol sends them (Claude Code turns it on): ⌃U, ⌥⌫ (not its release), ⇧Return, Return.
    _ = keys("half")
    _ = keys("\u{1B}[117;5u")
    #expect(s.kept.typing.isEmpty)
    _ = keys("half")
    _ = keys("\u{1B}[1075::117;5u")
    #expect(s.kept.typing.isEmpty)   // ⌃U on a Cyrillic layout
    _ = keys("ab cd")
    _ = keys("\u{1B}[127;3u")
    _ = keys("\u{1B}[127;3:3u")
    #expect(s.kept.typing == "ab ")
    _ = keys("\u{1B}[13;2u")
    #expect(s.kept.typing == "ab ")
    _ = keys("\u{1B}[13u")
    #expect(s.kept.typing.isEmpty)
}

/// A paste is followed across the pieces its keys come in, its start in one and its end in a later one with what was
/// typed next, so neither mark gets into the line, nor into the name the first prompt gives the session.
@Test(
    arguments: [
        (
            ["\u{1B}[200~", "/Users/me/shot.png \u{1B}[201~We need to do something\r"],
            "/Users/me/shot.png We need to do something"
        ),
        (["Y", "\u{1B}[200~", "посмотри записи Reprise\u{1B}[201~", "\r"], "Yпосмотри записи Reprise"),
        (["fix \u{1B}[200~the login\u{1B}[201~ bug\r"], "fix the login bug"),
        (["\u{1B}[200~two\rli", "nes\u{1B}[201~", "\r"], "two\nlines"),
        (["\u{1B}[201~an end without its start\r"], "an end without its start")
    ])
func aPasteInPiecesLeavesNoMarks(pieces: [String], prompt: String) {
    var s = LiveSession.State(
        record: Session(cwd: "/", command: "cat"),
        manifest: AgentManifest(id: "custom", name: "Custom", command: "/bin/cat"),
        logSize: 0, callbacks: .init(), trail: .init(history: tmp(), session: "s"))
    let sent = pieces.compactMap { s.noteTyping(Data($0.utf8)) }
    #expect(sent == [prompt] && s.kept.typing.isEmpty && !s.kept.pasting)
}

/// Names made with a paste's end mark in them, before it was followed, lose the mark.
@Test func namesWithAPastesMarkLoseIt() throws {
    let path = tmp().appendingPathComponent("kelp.db").path
    do {
        let old = try DatabaseQueue(path: path)
        try Store.migrator.migrate(old, upTo: "session.pages")
        try old.write { db in
            try Repo(id: "r", name: "p", path: "/p").insert(db)
            try Worktree(id: "w", repoId: "r", branch: "b", path: "/p", note: "[201~We need to do").insert(db)
            try db.alter(table: "session") { t in   // the record now has them
                t.add(column: "typed", .text)
                t.add(column: "plan", .text)
                t.add(column: "allowsForSession", .text)
                t.add(column: "lineSent", .boolean)
                t.add(column: "answered", .boolean)
                t.add(column: "choiceNotes", .text)
                t.add(column: "given", .text)
                t.add(column: "was", .text)
                t.add(column: "next", .text)
                t.add(column: "questions", .text)
                t.add(column: "nextHeld", .integer)
                t.add(column: "follow", .text)
                t.add(column: "earlier", .text)
                t.add(column: "asksWhole", .text)
                t.add(column: "asksNote", .text)
                t.add(column: "chosen", .text)
                t.add(column: "choiceKeys", .text)
                t.add(column: "choiceAt", .integer)
            }
            for (id, title) in [("a", "[201~We need to do something…"), ("b", "Fix the login bug")] {
                try Session(id: id, cwd: "/", command: "x", title: title).insert(db)
            }
            try db.alter(table: "session") { t in
                t.drop(column: "typed")
                t.drop(column: "plan")
                t.drop(column: "allowsForSession")
                t.drop(column: "lineSent")
                t.drop(column: "answered")
                t.drop(column: "choiceNotes")
                t.drop(column: "given")
                t.drop(column: "was")
                t.drop(column: "next")
                t.drop(column: "questions")
                t.drop(column: "nextHeld")
                t.drop(column: "follow")
                t.drop(column: "earlier")
                t.drop(column: "asksWhole")
                t.drop(column: "asksNote")
                t.drop(column: "chosen")
                t.drop(column: "choiceKeys")
                t.drop(column: "choiceAt")
            }
        }
    }
    let store = try Store(path: path)
    #expect(try store.session("a")?.title == "We need to do something…")
    #expect(try store.session("b")?.title == "Fix the login bug")
    #expect(try store.worktree("w")?.note == "We need to do")
}

/// Sessions that ended over a week ago go, records and logs, and logs nobody's record names; paused and newer ones stay.
@Test func endedSessionsGoAfterAWeek() throws {
    let (d, _, root) = try daemon()
    defer { d.stop() }
    let week = Sessions.keepEnded, history = root.appendingPathComponent("history"), fm = FileManager.default
    try fm.createDirectory(at: history, withIntermediateDirectories: true)
    let old = Session(cwd: "/tmp", command: "x", status: .exited, createdAt: Date() - week - 3600)
    var recent = Session(cwd: "/tmp", command: "x", status: .exited, createdAt: Date() - week - 3600)
    recent.statusAt = Date() - 3600
    let paused = Session(cwd: "/tmp", command: "x", status: .paused, createdAt: Date() - week * 4)
    for s in [old, recent, paused] {
        try d.store.save(s)
        try Data("out".utf8).write(to: history.appendingPathComponent("\(s.id).log"))
    }
    let trail = history.appendingPathComponent("\(old.id).trail")
    let orphan = history.appendingPathComponent("orphan.log"),
        orphanTrail = history.appendingPathComponent("orphan.trail")
    let fresh = history.appendingPathComponent("fresh.log")
    for f in [trail, orphan, orphanTrail, fresh] { try Data().write(to: f) }
    for f in [orphan, orphanTrail] {
        try fm.setAttributes([.modificationDate: Date() - 2 * 86400], ofItemAtPath: f.path)
    }
    d.sessions.pruneEnded()
    #expect(try d.store.sessions().map(\.id).sorted() == [recent.id, paused.id].sorted())
    #expect(!fm.fileExists(atPath: history.appendingPathComponent("\(old.id).log").path))
    #expect(fm.fileExists(atPath: history.appendingPathComponent("\(recent.id).log").path))
    #expect(
        !fm.fileExists(atPath: orphan.path) && !fm.fileExists(atPath: orphanTrail.path)
            && !fm.fileExists(atPath: trail.path))
    #expect(fm.fileExists(atPath: fresh.path))   // a session being created writes its log before its record
}

/// An agent asked for while the daemon stops isn't started: its pause has passed, so it would run on after the daemon
/// with nobody to pause it, and a wake later would start a second copy.
@Test func nothingStartsWhileTheDaemonStops() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    w.d.sessions.pauseAll()
    await #expect(throws: RPCError.self) {
        _ = try await w.c.call(SessionCreate(cwd: w.root.path, command: "exec sleep 30"))
    }
    #expect(try w.d.store.sessions().isEmpty)
    #expect(w.d.sessions.live.all.isEmpty)
}

/// A pause is the record's last word: a status change that read the record just before it, still on its way to the
/// database, isn't saved over it. It was, and the agent, gone, stayed "working" and could never be woken.
@Test func aPauseIsntWrittenOverByAnOlderStatus() async throws {
    let w = try daemon(agents: [
        AgentManifest(
            id: "sleepy", name: "Sleepy", command: "/bin/zsh", args: ["-c", "echo ready; exec cat"],
            resumeArgs: ["--resume"])
    ])
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "sleepy"))
    let ls = try #require(w.d.sessions.live[s.id])
    let gate = DispatchSemaphore(value: 0)
    ls.inOrder {
        let old = ls.snapshot
        gate.wait()
        _ = try? w.d.store.update(old)
    }   // held until the pause had its say
    let paused = OSAllocatedUnfairLock(initialState: false)
    Thread.detachNewThread {
        w.d.sessions.pauseOne(s.id)
        paused.withLock { $0 = true }
    }
    #expect(try await waitFor(5) { w.d.sessions.live[s.id] == nil })   // the pause took it out; its save waits behind the gate
    gate.signal()
    #expect(try await waitFor(10) { paused.withLock { $0 } })
    await withCheckedContinuation { c in ls.inOrder { c.resume() } }   // whatever was queued is saved by now
    #expect(try w.d.store.session(s.id)?.status == .paused)
}

/// A paused agent woken at once says it's running: a status change of its old program that was queued before the pause
/// doesn't save the pause again over the wake. It did when that change was queued a second time behind the pause.
@Test func aWakeIsntWrittenOverByThePausedProgram() async throws {
    let w = try daemon(agents: [
        AgentManifest(
            id: "sleepy", name: "Sleepy", command: "/bin/zsh", args: ["-c", "echo ready; exec cat"],
            resumeArgs: ["--resume"])
    ])
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "sleepy"))
    let old = try #require(w.d.sessions.live[s.id])
    let first = DispatchSemaphore(value: 0), second = DispatchSemaphore(value: 0)
    old.inOrder { first.wait() }
    old.hook(.working)   // its status change, queued behind `first`
    let paused = OSAllocatedUnfairLock(initialState: false)
    Thread.detachNewThread {
        w.d.sessions.pauseOne(s.id)
        paused.withLock { $0 = true }
    }
    #expect(try await waitFor(5) { w.d.sessions.live[s.id] == nil })   // the pause took it out; its own save is queued next
    // Whatever the status change queues again lands behind this. On a stalled Mac this can get ahead of the pause's save,
    // which would then wait behind it for good: it holds the queue only after that save.
    old.inOrder { if old.isFinal { second.wait() } }
    first.signal()
    #expect(try await waitFor(10) { paused.withLock { $0 } })
    let woken = try w.d.sessions.liveSession(s.id)
    await withCheckedContinuation { c in woken.inOrder { c.resume() } }
    second.signal()
    await withCheckedContinuation { c in old.inOrder { c.resume() } }
    #expect(try w.d.store.session(s.id)?.status != .paused)
}

/// Input that came after an idle pause looked keeps the agent running: the pause would stop the program it was just
/// given to, and the text, answered OK, would be gone.
@Test func anIdlePauseLeavesAnAgentThatJustGotInput() async throws {
    let w = try daemon(agents: [
        AgentManifest(
            id: "sleepy", name: "Sleepy", command: "/bin/zsh", args: ["-c", "echo ready; exec cat"],
            resumeArgs: ["--resume"])
    ])
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "sleepy"))
    let ls = try #require(w.d.sessions.live[s.id])
    let seen = ls.inputs
    _ = try await w.c.call(SessionWrite(id: s.id, text: "hello\r"))
    w.d.sessions.pauseIdle(ls, inputs: seen)
    #expect(w.d.sessions.live[s.id] === ls)
}

/// Input that comes while an idle pause stops the program waits for it and wakes the agent: it used to be refused
/// ("has ended") because the pause hadn't been saved yet.
@Test func inputDuringAnIdlePauseWakesTheAgent() async throws {
    let w = try daemon(agents: [
        AgentManifest(
            id: "sleepy", name: "Sleepy", command: "/bin/zsh", args: ["-c", "echo ready; exec cat"],
            resumeArgs: ["--resume"])
    ])
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "sleepy"))
    let ls = try #require(w.d.sessions.live[s.id])
    let gate = DispatchSemaphore(value: 0)
    ls.inOrder { gate.wait() }   // the pause's last save waits behind this: it's out of `live`, not yet saved as paused
    Thread.detachNewThread { w.d.sessions.pauseIdle(ls, inputs: ls.inputs) }
    #expect(try await waitFor(5) { w.d.sessions.live[s.id] == nil })
    let sent = Task { try await w.c.call(SessionWrite(id: s.id, text: "hello\r")) }
    #expect(try await waitFor(5) { !w.d.sessions.lanes.isClear(s.id) })   // the write waits on the session's lane
    gate.signal()
    _ = try await sent.value
    let now = try #require(w.d.sessions.live[s.id])
    #expect(now !== ls)
}

/// Whether a pause can bring a session back: an agent that resumes can, a plain command can't, a tmux terminal can
/// (its tmux session outlives it).
@Test func aSessionKnowsWhetherAPauseCanBringItBack() {
    let sleepy = AgentManifest(
        id: "sleepy", name: "Sleepy", command: "/bin/zsh", args: ["-c", "exec cat"], resumeArgs: ["--resume"])
    let agent = Session(cwd: "/tmp", command: "sleepy", agent: "sleepy")
    #expect(Sessions.resumable(agent, [sleepy]))
    #expect(!Sessions.resumable(agent, []))   // an agent that can't resume
    #expect(!Sessions.resumable(Session(cwd: "/tmp", command: "exec cat"), [sleepy]))
    #expect(Sessions.resumable(Session(cwd: "/tmp", command: "work", argv: Tmux.argv("work")), []))
}

@Test func cutShortTurnsAreRecognisedOnScreen() {
    #expect(LiveSession.printedStopped("⎿ Interrupted · What should Claude do instead?"))
    #expect(LiveSession.printedStopped("● User declined to answer   questions"))
    #expect(LiveSession.printedStopped("⏺ Declined to answer Claude's   questions:\n ⎿ · Which colour?"))   // since 2.1.35x
    #expect(LiveSession.printedStopped("■ Conversation   interrupted - tell the model\nwhat to do differently."))
    #expect(!LiveSession.printedStopped("Reading the interrupt handler in main.swift"))
}

/// A question's answer picked by its label (the Dock strip's card): the cursor's option is confirmed there; a label the menu
/// doesn't show presses nothing.
@Test func aQuestionsAnswerIsPickedByItsLabel() async throws {
    let script =
        #"stty -icanon -echo; printf 'Which layout?\n\xe2\x9d\xaf 1. Grid\n  2. List\n'; IFS= read -rsn1 k; [[ -z "$k" ]] && echo PICKED; sleep 30"#
    let p = try daemon(agents: [
        AgentManifest(id: "menu", name: "Menu", command: "/bin/bash", args: ["-c", script])
    ])
    defer { p.d.stop() }
    let s = try await p.c.call(SessionCreate(cwd: p.root.path, agent: "menu"))
    func screen() async throws -> String { try await p.c.call(SessionRead(id: s.id)) }
    #expect(try await waitFor(5) { try await screen().contains("2. List") })
    let ls = try #require(p.d.sessions.existing(s.id))
    ls.hook(.waiting, message: "Which layout?", choices: ["Grid", "List"])
    #expect(ls.snapshot.choices == ["Grid", "List"])
    #expect(try await p.c.call(SessionChoose(id: s.id, answer: "Table", question: "Which layout?")) == false)
    #expect(ls.state.withLock { $0.steering == nil })
    #expect(try await p.c.call(SessionChoose(id: s.id, answer: "Grid", question: "Which layout?")))
    #expect(try await waitFor(5) { try await screen().contains("PICKED") })
    ls.hook(.working)
    #expect(ls.snapshot.choices == nil)   // answered: nothing left to pick
}

/// session.redraw, Reset Terminal's second half: the program in front sees its terminal change size and come back, as
/// after a resize, so it draws its whole screen again. A SIGWINCH at the same size isn't enough: programs that read the
/// size see no change and draw nothing. A program slow to read the first (here a shell that runs its trap once its
/// `sleep` ends; on a busy Mac, any) still sees both. Sizes a terminal sends meanwhile (`kelp attach` does as it
/// attaches, just as the ring's repaint shrinks: the frame its view was made with, then its own) don't undo the shrink
/// before the program read it; the last one is the size it gets back.
@Test(arguments: [("0.02", [String]()), ("0.4", ["97x28", "own"])])
func aRedrawReachesTheProgramInFront(sleep: String, terminalSends: [String]) async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let s = try await w.c.call(
        SessionCreate(
            cwd: w.root.path,
            command: "trap 'echo WINCHED $(stty size)' WINCH; echo ready $(stty size); while :; do sleep \(sleep); done"
        ))
    #expect(try await waitFor(10) { try await w.c.call(SessionRead(id: s.id)).contains("ready ") })
    let ready = try #require(
        try await w.c.call(SessionRead(id: s.id)).split(whereSeparator: \.isNewline).first { $0.hasPrefix("ready ") })
    let size = ready.split(separator: " ").dropFirst().compactMap { Int($0) }
    try #require(size.count == 2)
    let (rows, cols) = (size[0], size[1])
    _ = try await w.c.call(SessionRedraw(id: s.id))
    for sent in terminalSends {
        let size = sent == "own" ? [cols, rows] : sent.split(separator: "x").compactMap { Int($0) }
        _ = try await w.c.call(SessionResize(id: s.id, cols: size[0], rows: size[1]))
    }
    #expect(
        try await waitFor(10) {
            let out = try await w.c.call(SessionRead(id: s.id))
            guard let smaller = out.range(of: "WINCHED \(rows - 1) \(cols)") else { return false }
            return out[smaller.upperBound...].contains("WINCHED \(rows) \(cols)")
        })
}

/// A program started with no terminal attached gets its questions answered, so Pi started by another agent knows
/// ⇧Return from Return; once a terminal is attached, that one answers.
@Test func aProgramWithNoTerminalAttachedIsAnswered() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let asks = #"stty raw -echo; printf '\033[>7u\033[?u\033[c'; head -c 14 | od -An -c | tr -d ' \n'; echo; exec cat"#
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, command: asks))
    #expect(
        try await waitFor(10) { try await w.c.call(SessionRead(id: s.id)).contains(#"033[?7u033[?62;22"#) })
}

/// Text to send beside a line the user typed and left is refused, and the error tells the app which it is, across the
/// socket too. Once the line is cleared, the text goes in.
@Test func whatIsSentBesideAHalfTypedLineIsRefused() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, command: "stty raw -echo; echo ready; exec cat"))
    #expect(try await waitFor(10) { try await w.c.call(SessionRead(id: s.id)).contains("ready") })
    let ls = try #require(w.d.sessions.existing(s.id))
    ls.userInput(Data("also check the".utf8))
    let error = await #expect(throws: RPCError.self) {
        try await w.c.call(SessionSend(id: s.id, text: "use the guide"))
    }
    #expect(error?.isHalfTyped == true && error?.isRefusal == false)
    ls.userInput(Data("\u{15}".utf8))   // ⌃U
    _ = try await w.c.call(SessionSend(id: s.id, text: "use the guide"))
    #expect(try await waitFor(10) { try await w.c.call(SessionRead(id: s.id)).contains("use the guide") })
}

/// The mouse moving over an agent leaves its box as it was, so a child's report is still typed and a draft stays a
/// draft; a click does too, and a key doesn't.
@Test func theMouseOverAnAgentTypesNothing() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, command: "stty raw -echo; echo ready; exec cat"))
    #expect(try await waitFor(10) { try await w.c.call(SessionRead(id: s.id)).contains("ready") })
    let ls = try #require(w.d.sessions.existing(s.id))
    ls.state.withLock {
        $0.kept.boxEmpty = true
        $0.kept.draftWaiting = true
    }
    for keys in ["\u{1B}[<35;10;5M", "\u{1B}[<64;10;5M", "\u{1B}[<0;10;5M", "\u{1B}[<0;10;5m", "\u{1B}[27;1:3u"] {
        ls.userInput(Data(keys.utf8))
        #expect(ls.state.withLock { $0.kept.boxEmpty && $0.kept.draftWaiting }, "\(keys.debugDescription)")
    }
    ls.userInput(Data("a".utf8))
    #expect(ls.state.withLock { !$0.kept.boxEmpty && !$0.kept.draftWaiting })
}

/// A question an agent without hooks reports itself (Pi's "Trust project folder?") holds back what is sent, whose Enter
/// would pick its first answer; it goes in once the question is over. A terminal's program gets it: it may be the answer.
@Test(arguments: [true, false]) func whatIsSentWaitsForAnAgentsOwnQuestion(agent: Bool) async throws {
    let w = try await world(
        agents: [AgentManifest(id: "fake", name: "Fake", command: "/bin/zsh", args: ["-c", "stty -echo; exec cat"])])
    defer { w.d.stop() }
    let s = try await w.c.call(
        agent
            ? SessionCreate(cwd: w.root.path, agent: "fake")
            : SessionCreate(cwd: w.root.path, command: "stty -echo; exec cat"))
    let ls = try #require(w.d.sessions.existing(s.id))
    #expect(try await waitFor(10) { ls.state.withLock { $0.startedUp } })
    func say(_ state: String) {
        ls.state.withLock {
            $0.apply(ProgramStatus.Report(state: state, msg: "Trust project folder?", app: "pi"))
            _ = $0.sync()
        }
    }
    say("blocked")
    _ = try await w.c.call(SessionSend(id: s.id, text: "fix the tests"))
    #expect(ls.state.withLock { $0.pendingPrompts.map(\.text) } == (agent ? ["fix the tests"] : []))
    say("idle")
    #expect(try await waitFor(10) { try await w.c.call(SessionRead(id: s.id)).contains("fix the tests") })
}
