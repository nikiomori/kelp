import Agents
import Core
import Foundation
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

@Test func ptyKillReportsExit() async throws {
    let box = Box()
    let p = try PTY(argv: ["/bin/sh", "-c", "echo ready; cat"], cwd: "/tmp", env: [:])   // not a login shell: no profile of the user's runs
    p.onOutput = { box.add(String(bytes: $0, encoding: .utf8) ?? "") }
    p.onExit = { box.exit($0) }
    p.start()
    #expect(try await waitFor(10) { box.text.contains("ready") })
    p.kill()
    #expect(try await waitFor(10) { box.code != nil })
}
final class Box: @unchecked Sendable {
    let l = NSLock()
    var t = ""
    var c: Int32?
    func add(_ s: String) {
        l.lock()
        t += s
        l.unlock()
    }
    func exit(_ x: Int32) {
        l.lock()
        c = x
        l.unlock()
    }
    var text: String {
        l.lock()
        defer { l.unlock() }
        return t
    }
    var code: Int32? {
        l.lock()
        defer { l.unlock() }
        return c
    }
}

/// Text in a session is UTF-8 even when the daemon has no locale (launchd starts it without one): pbcopy reads it that way.
@Test func aSessionGetsAUTF8LocaleWhenTheDaemonHasNone() {
    #expect(PTY.environment(["HOME": "/u"], [:])["LANG"] == "en_US.UTF-8")
    #expect(PTY.environment(["LANG": "ru_RU.UTF-8"], [:])["LANG"] == "ru_RU.UTF-8")   // the user's own stays
    #expect(PTY.environment(["LC_ALL": "C"], [:])["LANG"] == nil)
    #expect(PTY.environment([:], ["LC_CTYPE": "UTF-8"])["LANG"] == nil)
}

/// Programs print ⌘-clickable links (OSC 8) only when told the terminal shows them.
@Test func aSessionIsToldLinksWork() {
    for key in ["FORCE_HYPERLINK", "PI_HYPERLINKS"] {
        #expect(PTY.environment([:], [:])[key] == "1")
        #expect(PTY.environment([key: "0"], [:])[key] == "0")
    }
}

/// Agents must own the PTY as controlling terminal, or resizes (SIGWINCH) never reach them.
@Test func resizeReachesChild() async throws {
    let kelp = try builtProduct("kelp")
    let box = Box()
    let p = try PTY(
        argv: [
            "/bin/sh", "-c",
            "trap 'stty size; exit' WINCH; echo ready tty=$(ps -o tty= -p $$) size=$(stty size); while :; do sleep 0.1; done"
        ],
        cwd: "/tmp", env: [:], cols: 100, rows: 30, trampoline: kelp)
    p.onOutput = { box.add(String(bytes: $0, encoding: .utf8) ?? "") }
    p.start()
    // Wait for the child rather than a fixed time: a busy machine (parallel builds) starts it late.
    #expect(try await waitFor(5) { box.text.contains("ready") })
    #expect(!box.text.contains("tty=??"), "no controlling terminal: \(box.text.debugDescription)")
    #expect(box.text.contains("size=30 100"), "initial size lost: \(box.text.debugDescription)")
    p.resize(cols: 50, rows: 20)
    #expect(try await waitFor(5) { box.text.contains("20 50") }, "\(box.text.debugDescription)")   // a busy machine is slow, not wrong
    p.kill()
}

/// What can happen in a program's terminal before the program asks it something.
enum BeforeAsking { case resize, sameSize, report, readsIt }

/// An answer to a program waits a moment while the program may not have noticed a resize: Grok takes one of two things
/// that wait for it and leaves the other until the next key, so the answers to its questions became the start of the
/// user's first message. The size the terminal has already (`kelp attach` sends it more than once) is no resize, and
/// once the program has read something written since, it has noticed. What's typed waits only right after the resize:
/// Esc twice, pressed later into an agent that prints all along, would come at once.
@Test(
    arguments: [
        ([], true, false), ([.sameSize], true, false), ([.resize], true, true),
        // The terminal says it has the focus, later than `toNotice` after the resize, and the program hasn't read that.
        ([.resize, .report], true, true), ([.resize, .report, .readsIt], true, false),
        ([.resize], false, true), ([.resize, .report], false, false)
    ] as [([BeforeAsking], Bool, Bool)])
func whatsWrittenWaitsUntilAResizeCanBeNoticed(before: [BeforeAsking], answers: Bool, waits: Bool) async throws {
    let box = Box()
    let p = try PTY(
        argv: ["/bin/sh", "-c", "stty raw -echo; echo ready; exec sleep 30"], cwd: "/tmp", env: [:], cols: 80, rows: 30)
    let written = DispatchSemaphore(value: 0)
    p.onOutput = { [weak p] in
        box.add(String(decoding: $0, as: UTF8.self))
        // At once, as kelpd answers.
        guard $0.last == UInt8(ascii: "?") else { return }
        p?.write(Data("x".utf8), answers: answers, completion: { _ in written.signal() })
    }
    p.start()
    defer { p.kill() }
    #expect(try await waitFor(10) { box.text.contains("ready") })
    // The program's side of the terminal, used here: how fast a program gets its turn isn't in the measure.
    var name = [CChar](repeating: 0, count: 128)
    try #require(ptsname_r(p.primaryFD, &name, name.count) == 0)
    let program = open(name, O_RDWR | O_NOCTTY)
    defer { close(program) }
    func waitForWritten() throws { try #require(written.wait(timeout: .now() + 10) == .success) }
    var times: [Duration] = []
    for turn in UInt16(1)...8 {
        for step in before {
            switch step {
            case .resize: p.resize(cols: 80 + turn, rows: 30)
            case .sameSize: p.resize(cols: 80, rows: 30)
            case .report:
                p.write(Data("f".utf8))
                var fds = pollfd(fd: program, events: Int16(POLLIN), revents: 0)
                try #require(poll(&fds, 1, 10_000) == 1)
            case .readsIt:
                var byte: UInt8 = 0
                try #require(read(program, &byte, 1) == 1)
            }
        }
        let asked = ContinuousClock.now
        try #require(write(program, "?", 1) == 1)
        try waitForWritten()   // reading nothing meanwhile: what it has read, it has noticed
        times.append(asked.duration(to: .now))
        tcflush(program, TCIFLUSH)   // the rest is read
    }
    // Every answer waits, or the busy Mac this is about loses one. What needn't wait can be held up by a busy Mac, and
    // what's typed waits from the resize on, which can be long ago then: once in eight is enough.
    let time = try #require(waits && !answers ? times.max() : times.min())
    // Grok looks at its input 2 to 9 ms after it asked, and lost nothing that came 20 ms after.
    #expect((time >= .milliseconds(20)) == waits, "\(times)")
}

/// An agent that prints all along has no quiet moment. An answer to it waits a tenth of a second, no longer.
@Test func anAnswerWaitsForAQuietMomentButNotForLong() async throws {
    let agent = #"""
        use IO::Select; $| = 1; system('stty raw -echo'); print "ready"; my $in = IO::Select->new(\*STDIN);
        while (1) { print "."; $in->can_read(0.01) or next; sysread(STDIN, my $keys, 1000) or last }
        """#
    let box = Box()
    let p = try PTY(argv: ["/usr/bin/perl", "-e", agent], cwd: "/tmp", env: [:], cols: 80, rows: 30)
    p.onOutput = { box.add(String(decoding: $0, as: UTF8.self)) }
    p.start()
    defer { p.kill() }
    #expect(try await waitFor(10) { box.text.contains("ready") })
    var times: [Duration] = []
    for turn in UInt16(1)...5 {   // a busy Mac can hold up any of them
        p.resize(cols: 80 + turn, rows: 30)
        let began = ContinuousClock.now
        await withCheckedContinuation { done in
            p.write(Data("x".utf8), answers: true, completion: { _ in done.resume() })
        }
        times.append(began.duration(to: .now))
    }
    let (least, most) = (try #require(times.min()), try #require(times.max()))
    #expect(most >= .milliseconds(75) && least < .milliseconds(400), "\(times)")   // `toNotice` alone is 50
}

/// A paused agent woken by a terminal the app hasn't laid out yet wakes at that terminal's first size; the real one,
/// sent while it woke, went nowhere (aResizeNeverWakesAPausedAgent). It still reaches the agent once it runs, or the
/// agent draws for a smaller screen than the one it's shown on, and its redraws leave the rest of the old screen behind.
@Test func theSizeATerminalGotWhileItsAgentWokeReachesTheAgent() async throws {
    let kelp = try builtProduct("kelp")
    let sizer = AgentManifest(
        id: "sizer", name: "Sizer", command: "/bin/sh",
        args: ["-c", "trap 'echo SIZE=$(stty size)' WINCH; echo SIZE=$(stty size); while :; do sleep 0.1; done", "x"],
        resumeArgs: ["--resume"])
    let w = try daemon(agents: [sizer])
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "sizer"))
    w.d.sessions.pauseOne(s.id)
    #expect(w.d.sessions.existing(s.id) == nil)
    // Its wake waits here while the terminal gets its real size.
    let held = Box(), release = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
        w.d.sessions.wakeLocks.withLock(s.id) {
            held.add("held")
            release.wait()
        }
    }
    #expect(try await waitFor(5) { held.text == "held" })
    let term = try PTY(
        argv: [kelp, "attach", s.id], cwd: "/tmp",
        env: ["KELP_SOCKET": w.root.appendingPathComponent("kelp.sock").path],
        cols: 47, rows: 16, trampoline: kelp)
    let box = Box()
    term.onOutput = { box.add(String(decoding: $0, as: UTF8.self)) }
    term.start()
    defer { term.kill() }
    #expect(try await waitFor(10) { box.text.contains("\u{1B}[3J") })   // it asked for the session (it clears the screen next)
    term.resize(cols: 100, rows: 30)
    // The new size goes out while the wake is held, and the daemon drops it (nothing runs yet): what's tested is that
    // the agent still gets it once it runs (attach sends it again), not when it was sent. Half a second (times
    // `testSlowness`) lets it go out.
    try await Task.sleep(for: .milliseconds(500 * testSlowness))
    release.signal()
    #expect(try await waitFor(10) { box.text.contains("SIZE=30 100") }, "\(box.text.debugDescription)")
}

/// When the session's program ends, the attach in a Kelp pane hides the cursor as it goes, after the program's last
/// output, so the pane shows that output under its "Session ended" bar and no cursor box; in a terminal of the user's
/// own, which goes on to its shell, the cursor stays.
@Test(arguments: [(["KELP_PANE": "1"], true), ([:], false)])
func anEndedAttachHidesTheCursorOnlyInAPane(env: [String: String], hides: Bool) async throws {
    let kelp = try builtProduct("kelp")
    let brief = AgentManifest(
        id: "brief", name: "Brief", command: "/bin/sh", args: ["-c", "echo DONE", "x"], resumeArgs: ["--resume"])
    let w = try daemon(agents: [brief])
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "brief"))
    // Ended before the attach: one that comes while the program still runs stays on its last screen.
    #expect(try await waitFor(10) { w.d.sessions.existing(s.id) == nil })
    let term = try PTY(
        argv: [kelp, "attach", s.id], cwd: "/tmp",
        env: env.merging(["KELP_SOCKET": w.root.appendingPathComponent("kelp.sock").path]) { a, _ in a },
        trampoline: kelp)
    let box = Box()
    term.onOutput = { box.add(String(decoding: $0, as: UTF8.self)) }
    term.onExit = { box.exit($0) }
    term.start()
    defer { term.kill() }
    let hidden = { box.text.components(separatedBy: "DONE").dropFirst().last?.contains("\u{1B}[?25l") == true }
    // Its output is read on after it exits: wait for the hiding too where it's due.
    #expect(try await waitFor(10) { box.code != nil && (!hides || hidden()) }, "\(box.text.debugDescription)")
    #expect(box.text.contains("DONE") && hidden() == hides, "\(box.text.debugDescription)")
}

/// The limits probe drops its PTY right after signalling the agent, which still writes as it quits. As the terminal's
/// controlling process it then waits in exit for that output to be read, and nobody read it any more: it hung there
/// for good, each one holding a PTY until the daemon ran out of file descriptors.
@Test func droppedPTYLetsItsProgramExit() async throws {
    let kelp = try builtProduct("kelp")
    let pid: pid_t
    do {
        let box = Box()
        let p = try PTY(
            argv: ["/bin/sh", "-c", "trap 'echo bye; exit 0' TERM HUP; echo ready; while :; do sleep 0.1; done"],
            cwd: "/tmp", env: [:], trampoline: kelp)
        p.onOutput = { box.add(String(bytes: $0, encoding: .utf8) ?? "") }
        p.start()
        #expect(try await waitFor(5) { box.text.contains("ready") })
        pid = p.pid
        p.terminate()
    }
    #expect(try await waitFor(5) { kill(pid, 0) != 0 }, "still there: stuck exiting on a terminal nobody reads")
}

/// Once its program has exited a PTY's fd (and pid) may be someone else's: typing into it reaches nobody.
@Test func endedPTYWritesNowhere() async throws {
    let box = Box()
    let p = try PTY(argv: ["/bin/sh", "-c", "exit 0"], cwd: "/tmp", env: [:])
    p.onExit = { box.exit($0) }
    p.start()
    #expect(try await waitFor(5) { box.code != nil })
    // The freed fd number goes to whatever opens next: socket pairs, so anything written to one end shows at the other.
    var pairs: [[Int32]] = []
    for _ in 0..<16 {
        var sv: [Int32] = [0, 0]
        _ = socketpair(AF_UNIX, SOCK_STREAM, 0, &sv)
        pairs.append(sv)
    }
    defer { pairs.joined().forEach { close($0) } }
    p.write(Data("typed-after-exit".utf8))
    p.resize(cols: 10, rows: 10)
    p.kill()
    #expect(p.foregroundProgram == nil)
    var got = 0
    for fd in pairs.joined() {
        var b = [UInt8](repeating: 0, count: 64)
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        if read(fd, &b, b.count) > 0 { got += 1 }
    }
    #expect(got == 0)
}

/// A shell running `sleep` is busy with it; at its prompt it is not (closing it would stop that program).
@Test func aShellRunningAProgramReportsItAsForeground() async throws {
    let kelp = try builtProduct("kelp")
    let box = Box()
    let p = try PTY(argv: ["/bin/zsh", "-f", "-i"], cwd: "/tmp", env: [:], trampoline: kelp)   // job control needs the controlling terminal
    p.onOutput = { box.add(String(bytes: $0, encoding: .utf8) ?? "") }
    p.start()
    defer { p.kill() }
    #expect(try await waitFor(10) { box.text.contains("%") })   // its prompt is drawn
    #expect(p.foregroundProgram == nil)   // at the prompt
    p.write(Data("sleep 30\n".utf8))
    // Until it is sleep: just after the fork the foreground is briefly a copy of the shell, not yet the program. Up to
    // 20 s on a loaded machine.
    #expect(try await waitFor(20) { p.foregroundProgram == "sleep" })
}

@Test func aTerminalThatCantBeOpenedYetIsRetriedButOtherErrorsAreNot() throws {
    var calls = 0
    let ok = try PTY.retrying { () throws -> String in
        calls += 1
        if calls < 3 { throw PTYError(step: "spawn", code: EIO) }
        return "started"
    }
    #expect(ok == "started" && calls == 3)   // two refusals, then it worked
    calls = 0
    #expect(throws: PTYError.self) {
        try PTY.retrying { () throws -> Int in
            calls += 1
            throw PTYError(step: "spawn", code: ENOENT)
        }
    }
    #expect(calls == 1)   // a missing program won't appear by trying again
    calls = 0
    _ = try PTY.retrying { () throws -> Int in
        calls += 1
        if calls < 2 { throw PTYError(step: "openpty", code: ENXIO) }
        return 1
    }
    #expect(calls == 2)   // openpty's own transient refusal is retried too
    calls = 0
    #expect(throws: PTYError.self) {
        try PTY.retrying(attempts: 3) { () throws -> Int in
            calls += 1
            throw PTYError(step: "spawn", code: EIO)
        }
    }
    #expect(calls == 3)   // and it gives up in the end, with the real error
}

@Test func theErrorSaysWhichStepFailed() {
    let e = PTYError(step: "openpty", code: EMFILE)
    #expect(e.description.contains("openpty") && e.description.contains("errno \(EMFILE)"))
    #expect(e.localizedDescription == e.description)   // what the app shows, not "The operation couldn't be completed"
}

@Test func theProgramBeingStartedThatDoesntExistFailsWithAClearError() {
    #expect(throws: PTYError.self) {
        _ = try PTY(argv: ["/definitely/not/a/program"], cwd: "/tmp", env: [:], trampoline: nil)
    }
}

/// `daemon.shutdown` ends the process, so it is tried on a real `kelpd` of its own.
@Test func shutdownStopsTheDaemonProcessAndRemovesItsSocket() async throws {
    let kelp = try #require(ProcessInfo.processInfo.environment["KELP_TRAMPOLINE"])   // the build under test's, whatever its folder
    let kelpd = URL(fileURLWithPath: kelp).deletingLastPathComponent().appendingPathComponent("kelpd").path
    try #require(FileManager.default.isExecutableFile(atPath: kelpd), "build kelpd first: swift build")
    let home = tmp()
    let p = Process()
    p.executableURL = URL(fileURLWithPath: kelpd)
    var env = ProcessInfo.processInfo.environment
    env["KELP_HOME"] = home.path
    p.environment = env
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    try p.run()
    defer { if p.isRunning { p.terminate() } }   // only the daemon this test started
    let sock = home.appendingPathComponent("kelp.sock").path
    var answering: RPCClient?   // its file is there a moment before it listens
    _ = try await waitFor(10) {
        answering = try? RPCClient(socket: sock)
        return answering != nil
    }
    let c = try #require(answering)
    #expect(try await c.call("ping").string == "pong")
    _ = try await c.call("daemon.shutdown")
    #expect(try await waitFor(10) { !p.isRunning })
    #expect(p.terminationStatus == 0)   // a clean exit, not a crash
    #expect(!FileManager.default.fileExists(atPath: sock))   // the next one doesn't find a dead socket
}

/// A paste into a program that isn't reading (a build in the foreground) holds up nothing: not the caller (a connection's
/// reader thread), not the questions the app asks about the terminal.
@Test func writingToAProgramThatIsntReadingBlocksNothing() throws {
    let box = Box(), ready = DispatchSemaphore(value: 0)
    let p = try PTY(argv: ["/bin/sh", "-c", "stty raw -echo; echo ready; sleep 30"], cwd: "/tmp", env: [:])   // raw, like a TUI: input queues up
    p.onOutput = {
        box.add(String(bytes: $0, encoding: .utf8) ?? "")
        if box.text.contains("ready") { ready.signal() }
    }
    p.start()
    defer { p.kill() }
    #expect(ready.wait(timeout: .now() + 8 * testSlowness) == .success)
    let big = Data(repeating: 0x61, count: 2 << 20)   // far more than the terminal buffers
    let wrote = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
        p.write(big)
        wrote.signal()
    }
    #expect(wrote.wait(timeout: .now() + 8 * testSlowness) == .success)   // queued, not written there (it'd block for good)
    let done = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
        p.resize(cols: 100, rows: 30)
        _ = p.foregroundProgram
        done.signal()
    }   // its own thread: a busy pool mustn't look like a stuck lock
    #expect(
        done.wait(timeout: .now() + 8 * testSlowness) == .success,
        "resize / foregroundProgram waited on the stuck write")
}

/// A terminal closes its fds once: finishing and being dropped both hang up, and a second close would hit whatever
/// reuses the number by then. Counted, not looked up by number: a parallel test can be given the number the moment
/// it's closed.
@Test func aFinishedTerminalClosesItsFdsOnce() async throws {
    let closes = OSAllocatedUnfairLock(initialState: [Int32: Int]())
    var p: PTY? = try PTY(argv: ["/bin/sh", "-c", "exit 0"], cwd: "/tmp", env: [:]) { fd in
        closes.withLock { $0[fd, default: 0] += 1 }
        close(fd)
    }
    let ended = Box()
    p?.onExit = { ended.exit($0) }
    p?.start()
    #expect(try await waitFor(5) { ended.code != nil })
    let fds = [p?.primaryFD ?? -1, p?.writeFD ?? -1], writes = p?.writes   // no other reference: the drop below is the last
    // Finished: the write end's close runs on its queue, the terminal's own once its read source is cancelled.
    #expect(try await waitFor(5) { closes.withLock { $0 } == [fds[0]: 1, fds[1]: 1] })
    p = nil   // dropped: deinit hangs up again, and must close nothing
    writes?.sync {}   // a close it queued has run
    #expect(closes.withLock { $0 } == [fds[0]: 1, fds[1]: 1])
}

/// Tests start programs as kelpd does, through `kelp __ctty`: the terminal is the program's controlling terminal, so a
/// program that never touches it (`yes > /dev/null`) still gets the hangup when its daemon's process dies without
/// stopping it. Without it, every test process that crashed or was killed left such programs running for good.
@Test func aProgramThatNeverTouchesItsTerminalStillGetsTheHangup() async throws {
    #expect(PTY.trampoline != nil)
    var pty: PTY? = try PTY(argv: ["/bin/zsh", "-c", "echo up; exec yes > /dev/null"], cwd: "/tmp", env: [:])
    let pid = try #require(pty?.pid)
    let out = OSAllocatedUnfairLock(initialState: "")
    pty?.onOutput = { d in out.withLock { $0 += String(decoding: d, as: UTF8.self) } }
    pty?.start()
    #expect(try await waitFor(5) { out.withLock { $0 }.contains("up") })
    // Not just as the shell becomes `yes`: macOS loses a hangup that comes within some 0.1 ms of an exec.
    var seen = 0
    #expect(
        try await waitFor(5) {
            seen += PTY.name(of: pid) == "yes" ? 1 : 0
            return seen > 3
        })
    pty = nil   // dropped: its end of the terminal closes, as when the daemon's process ends
    let gone = try await waitFor(5) { kill(pid, 0) != 0 }
    if !gone { kill(pid, SIGKILL) }
    #expect(gone)
}

/// A terminal's fd is closed once, and never while a read source still has it: whether the source ended first (its
/// program's EOF) or the hang-up did, and right away when no source ever had it.
@Test func aTerminalsFdClosesOnceNoSourceHasIt() {
    // Counted, not looked up by number: a parallel test can be given the number the moment it's closed.
    func closer() -> (FDCloser, () -> Int) {
        let n = OSAllocatedUnfairLock(initialState: 0)
        return (FDCloser(7, closing: { _ in n.withLock { $0 += 1 } }), { n.withLock { $0 } })
    }
    let (eofFirst, eofClosed) = closer()
    eofFirst.watch()
    eofFirst.cancelled()
    #expect(eofClosed() == 0)   // not asked yet: a hand-over keeps it
    eofFirst.ask()
    eofFirst.ask()
    #expect(eofClosed() == 1)
    let (hangUpFirst, hangUpClosed) = closer()
    hangUpFirst.watch()
    hangUpFirst.ask()
    #expect(hangUpClosed() == 0)   // GCD still has it
    hangUpFirst.cancelled()
    hangUpFirst.cancelled()
    #expect(hangUpClosed() == 1)
    let (never, neverClosed) = closer()
    never.ask()
    #expect(neverClosed() == 1)
}

/// History longer than the ring loses what a full-screen program drew before the cut (Claude Code paints only changed
/// cells): a terminal attached then gets a row less and back, so the program paints its whole screen again.
@Test func attachingPastTheRingsCutMakesTheProgramRepaint() async throws {
    let kelp = try builtProduct("kelp")
    let painter = AgentManifest(
        id: "painter", name: "Painter", command: "/bin/sh",
        args: [
            "-c",
            "trap 'echo SIZE=$(stty size)' WINCH; head -c 1100000 /dev/zero | tr '\\0' x; echo; echo SIZE=$(stty size); "
                + "while :; do sleep 0.1; done", "x"
        ])
    let w = try daemon(agents: [painter])
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "painter"))
    let read = { (try await w.c.call("session.read", .obj(["id": .string(s.id)]))).string ?? "" }
    #expect(try await waitFor(10) { try await read().contains("SIZE=") })
    let size = try #require(try await read().components(separatedBy: "SIZE=").last?.prefix { !$0.isNewline })
    let parts = size.split(separator: " ").compactMap { UInt16($0) }
    try #require(parts.count == 2, "\(size.debugDescription)")
    let sizes = { try await read().components(separatedBy: "SIZE=").count }
    let before = try await sizes()
    let term = try PTY(
        argv: [kelp, "attach", s.id], cwd: "/tmp",
        env: ["KELP_SOCKET": w.root.appendingPathComponent("kelp.sock").path],
        cols: parts[1], rows: parts[0], trampoline: kelp)
    term.start()
    defer { term.kill() }
    // Its shell reads the size after each 0.1 s sleep, so it may see the two changes as one, at the size it had: either
    // way the last it says is that size (left a row short, it never would be).
    #expect(
        try await waitFor(10) {
            let said = try await read().components(separatedBy: "SIZE=")
            return said.count > before && said.last?.hasPrefix(String(size)) == true
        })
}
