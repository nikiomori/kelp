import Core
import Foundation
import os

/// Why a terminal couldn't be started: which step failed and with what errno, so "Input/output error" says where.
struct PTYError: Error, LocalizedError, CustomStringConvertible {
    var step: String, code: Int32
    var description: String {
        "Couldn't start the terminal (\(step): \(String(cString: strerror(code))), errno \(code))"
    }
    var errorDescription: String? { description }
}

/// A child process on a pseudo-terminal. The daemon owns this, so the process outlives any UI.
/// Once the program has exited its fd and pid are gone for good: they may already name another session's terminal or
/// another process, so nothing is written to the fd or signalled to the pid after that.
final class PTY: @unchecked Sendable {   // unchecked: phases are under `phase`, and so is `source` (set on `queue`)
    let pid: pid_t
    let primaryFD: Int32
    private var source: DispatchSourceRead?
    private let queue = DispatchQueue(label: "kelp.pty")

    /// The terminal's file descriptor. It is read here from `start` on, until it is handed to the next kelpd or hung
    /// up. Once it is neither waited on nor read, nothing touches it again, because the same number may by then belong
    /// to another terminal.
    enum Terminal { case waiting, reading, handedOver, hungUp }
    /// The program: its pid is ours to signal until it's reaped (here), or handed over (reaped by the next kelpd).
    enum Program { case running, handedOver, reaped }
    struct Phase {   // `stopped`: told to end (`terminate`), so its end isn't its own doing
        var terminal = Terminal.waiting, program = Program.running, stopped = false
        var open: Bool { terminal == .waiting || terminal == .reading }
    }
    /// Every change of phase, and what must happen with one (closing the fd, a signal to the pid), is under this lock.
    private let phase = OSAllocatedUnfairLock(initialState: Phase())
    var phases: Phase { phase.withLock { $0 } }
    /// Whether the output is still read here: not once the terminal is closed, or the program let go of it (EOF).
    var reading: Bool { phase.withLock { _ in source != nil } }

    /// Typing goes out on a queue of its own, from a copy of the terminal's fd that only this queue closes: a program that
    /// isn't reading can't hold up the caller (a connection's reader thread) or anything that needs `phase`, and a write
    /// never reaches a reused fd number. A write waiting for room stops once the terminal isn't open.
    let writes = DispatchQueue(label: "kelp.pty.write")
    let writeFD: Int32
    /// Bytes given to `write` and not yet written (or given up on), at most `queueLimit` (64 MiB).
    let queued = OSAllocatedUnfairLock(initialState: 0)
    static let queueLimit = 64 << 20
    /// Closes the terminal's fd from the read source's cancel handler, once GCD is done with it: closing right after
    /// `cancel()` could pull the fd from under a read still running (which would then read whatever reuses the number).
    private let closer: FDCloser
    /// How its fds are closed: `close`, or a test's count of each close.
    private let closeFD: @Sendable (Int32) -> Void

    var onOutput: (@Sendable (Data) -> Void)?
    var onExit: (@Sendable (Int32) -> Void)?

    /// `trampoline`: the `kelp` binary that makes the PTY the child's controlling terminal (nil spawns directly).
    init(
        argv: [String], cwd: String, env: [String: String], cols: UInt16 = 120, rows: UInt16 = 32,
        trampoline: String? = PTY.trampoline, closing: @escaping @Sendable (Int32) -> Void = { _ = close($0) }
    ) throws {
        let started = try Self.retrying {
            try Self.launch(argv: argv, cwd: cwd, env: env, cols: cols, rows: rows, trampoline: trampoline)
        }
        self.pid = started.pid
        self.primaryFD = started.fd
        self.writeFD = dup(started.fd)
        self.closer = FDCloser(started.fd, closing: closing)
        self.closeFD = closing
        guard writeFD >= 0 else { throw RPCError.internalError("No file descriptors left for a new terminal.") }
        _ = fcntl(writeFD, F_SETFL, fcntl(writeFD, F_GETFL) | O_NONBLOCK)   // shared with primaryFD: its reads already allow EAGAIN
    }

    /// Takes over a program that the kelpd this one replaced started (`Handover`). It is still this process's child,
    /// and its terminal's fd was kept open across exec.
    init(adopting pid: pid_t, fd: Int32) {
        self.pid = pid
        primaryFD = fd
        writeFD = dup(fd)
        closer = FDCloser(fd)
        closeFD = { _ = close($0) }
        _ = fcntl(writeFD, F_SETFL, fcntl(writeFD, F_GETFL) | O_NONBLOCK)
    }

    /// Hands the terminal to the kelpd that takes over (`Handover`). Output stops being read here once what was read is
    /// handled, and the fd stays open, never written or closed here again. The new kelpd reads the program's exit.
    /// Returns nil once the program has ended (it is reaped here, so the new kelpd would find no such child). A PTY not
    /// started yet is handed over too, and so is one whose output already ended while its program runs on.
    func handOver() -> Int32? {
        queue.sync {
            let given = phase.withLock { current -> Bool in
                guard current.open, current.program == .running else { return false }
                current.terminal = .handedOver
                current.program = .handedOver
                source?.cancel()
                source = nil   // `closer` isn't asked: the fd stays open
                return true
            }
            guard given else { return nil }
            let fd = writeFD
            writes.async { [closeFD] in closeFD(fd) }
            return primaryFD
        }
    }

    /// Starts reading the output and waiting for the exit. Set `onOutput` / `onExit` first: a program that prints (or
    /// fails) at once would otherwise lose that.
    func start() {
        let first = phase.withLock { current -> Bool in
            guard current.terminal == .waiting else { return false }
            current.terminal = .reading
            return true
        }
        guard first else { return }
        let src = DispatchSource.makeReadSource(fileDescriptor: primaryFD, queue: queue)
        src.setEventHandler { [weak self] in self?.drain() }
        let closer = closer
        src.setCancelHandler { closer.cancelled() }
        closer.watch()
        queue.sync { phase.withLock { _ in source = src } }
        src.resume()
        watchExit()
    }

    /// Watches for the program's exit without a thread of its own waiting for it (a process source). The program stays
    /// a zombie until it is marked `reaped`, so its pid can't be anyone else's meanwhile; a program handed over is the
    /// next kelpd's to reap. The source keeps itself alive until it fired, so a PTY dropped meanwhile still has its
    /// program reaped.
    private func watchExit() {
        // The closure holds the phase itself, not the PTY, because a PTY dropped after a hand-over (an update's exec
        // that failed, its sessions taken back by a new PTY on the same pid) must still see it was handed over and
        // leave the reaping to the new PTY.
        let pid = pid, once = OSAllocatedUnfairLock(initialState: false), phase = phase
        let exits = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global(qos: .utility))
        let reap: @Sendable () -> Void = { [weak self] in
            guard
                once.withLock({ first in
                    defer { first = true }
                    return !first
                })
            else { return }
            exits.cancel()
            let handedOver = phase.withLock { current -> Bool in
                if current.program == .handedOver { return true }
                current.program = .reaped
                return false
            }
            if handedOver { return }
            var st: Int32 = 0
            while waitpid(pid, &st, 0) < 0 && errno == EINTR {}
            guard let pty = self else { return }
            let status = st
            pty.queue.async { pty.finish(status) }
        }
        exits.setEventHandler(handler: reap)
        exits.resume()
        // Exited before the source was armed (a process source misses one that's already a zombie): seen here.
        var info = siginfo_t()
        if waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT | WNOHANG) == 0, info.si_pid == pid { reap() }
    }

    private func drain() {
        var buf = [UInt8](repeating: 0, count: 65536)
        let count = read(primaryFD, &buf, buf.count)
        if count > 0 {
            onOutput?(Data(buf[0..<count]))
        } else if count == 0 || (count < 0 && errno != EAGAIN && errno != EINTR) {
            phase.withLock { _ in
                source?.cancel()
                source = nil
            }
        }
    }

    /// Runs once: the exit watch (`watchExit`) is the only caller, and only for a program reaped here.
    private func finish(_ status: Int32) {
        // Flush anything still buffered in the kernel.
        var buf = [UInt8](repeating: 0, count: 65536)
        if phase.withLock({ $0.open }) {   // already hung up (dropped): the fd isn't ours any more
            let fl = fcntl(primaryFD, F_GETFL)
            _ = fcntl(primaryFD, F_SETFL, fl | O_NONBLOCK)
            while true {
                let count = read(primaryFD, &buf, buf.count)
                if count <= 0 { break }
                onOutput?(Data(buf[0..<count]))
            }
        }
        hangUp()
        onExit?(status)
    }

    private func hangUp() {
        let first = phase.withLock { current -> Bool in
            guard current.open else { return false }
            current.terminal = .hungUp
            if let reader = source {
                reader.cancel()
                source = nil
            }
            closer.ask()   // closed once no source has it: now, or in the cancel handler (also of one ended by EOF)
            return true
        }
        // Once only (finish and deinit both get here): a second close would hit whatever reused the number since.
        guard first else { return }
        let fd = writeFD
        writes.async { [closeFD] in closeFD(fd) }   // after any write still queued has given up
    }

    /// A PTY dropped while its program runs (the limits probe quits that way) hangs up the terminal, because a
    /// controlling process waits in exit until its output is read, and nobody reads it any more.
    deinit { hangUp() }

    /// Typing into the program; dropped once it has exited (the fd may be another terminal's by then).
    func write(
        _ data: Data, guardedBy check: (@Sendable (() -> Int) -> Int?)? = nil,
        completion: (@Sendable (Bool) -> Void)? = nil
    ) {
        guard phase.withLock({ $0.open }) else {
            completion?(false)
            return
        }
        // A program that stops reading doesn't make the daemon keep whatever is pasted at it: past the limit, it's dropped.
        let room = queued.withLock { count -> Bool in
            guard count + data.count <= Self.queueLimit else { return false }
            count += data.count
            return true
        }
        guard room else {
            Log.session.error("dropped \(data.count) bytes of input: \(self.pid) isn't reading what it was sent")
            completion?(false)
            return
        }
        writes.async { [self] in
            var rest = data[...]
            defer {
                queued.withLock { $0 -= data.count }
                completion?(rest.isEmpty)
            }
            let checked = check ?? { $0() }
            while !rest.isEmpty, phase.withLock({ $0.open }) {
                // A permission key can sit behind a paste. Check at the syscall, including after waiting for room.
                let send = { [rest] in rest.withUnsafeBytes { Darwin.write(self.writeFD, $0.baseAddress, $0.count) } }
                guard let sent = checked(send) else { return }
                if sent > 0 {
                    rest = rest.dropFirst(sent)
                    continue
                }
                guard sent < 0, errno == EAGAIN || errno == EINTR else { return }   // EIO: the program's side is gone
                var fds = pollfd(fd: writeFD, events: Int16(POLLOUT), revents: 0)
                _ = poll(&fds, 1, 100)   // wait for room, looking at the phase every 0.1 s
            }
        }
    }

    /// The program in the foreground when it isn't the one the PTY started (a shell running `npm run dev`, vim…).
    var foregroundProgram: String? {
        foregroundGroup.map { Self.name(of: $0) ?? "a program" }
    }

    /// A process's name, or nil for one that's gone.
    static func name(of pid: pid_t) -> String? {
        var name = [CChar](repeating: 0, count: 256)
        return proc_name(pid, &name, UInt32(name.count)) > 0 ? String(cBuffer: name) : nil
    }

    /// The folder a process works in, or nil for one that's gone or that it can't be read for.
    static func folder(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard pid > 0, proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        return path.isEmpty ? nil : path
    }

    /// The foreground's process group (its leader's pid) when it isn't the program the PTY started.
    var foregroundGroup: pid_t? {
        let pg = phase.withLock { $0.open ? tcgetpgrp(primaryFD) : -1 }
        return pg > 0 && pg != pid ? pg : nil
    }

    func resize(cols: UInt16, rows: UInt16) {
        let ws = winsize(ws_row: rows, ws_col: cols, ws_xpixel: 0, ws_ypixel: 0)
        phase.withLock {
            if $0.open {
                var ws = ws
                _ = ioctl(primaryFD, TIOCSWINSZ, &ws)
            }
        }
    }
    /// Whether the terminal reads a password now (`readsPassword`). Ghostty reads two of those flags for its lock.
    var hidesTyping: Bool {
        phase.withLock {
            var mode = termios()
            guard $0.open, tcgetattr(primaryFD, &mode) == 0 else { return false }
            return Self.readsPassword(mode)
        }
    }
    /// Whether terminal `mode` is a password read's, by its flags alone, in any language (Tern's rule): echo off, and
    /// either whole lines (`ICANON`: `read -s`, ssh, getpass) or sudo's half-cooked mode, a key at a time (`ICANON` and
    /// `IEXTEN` off, `ISIG` on, input and output as the shell left them: `ICRNL` and `OPOST` on, `INLCR` off). Line
    /// editors and full-screen programs read keys without echo too, but each changes one of those: zsh keeps `IEXTEN`;
    /// readline, fish and irb turn `ICRNL` off; libedit turns `INLCR` on; Python's REPL since 3.13 turns `OPOST` off;
    /// node, vim, tmux and ssh turn `ISIG` off.
    /// Limit: a password read in raw mode looks like any full-screen program and isn't seen.
    static func readsPassword(_ mode: termios) -> Bool {
        let (local, input, output) = (mode.c_lflag, mode.c_iflag, mode.c_oflag)
        guard local & tcflag_t(ECHO) == 0 else { return false }
        return local & tcflag_t(ICANON) != 0
            || local & tcflag_t(ISIG | IEXTEN) == tcflag_t(ISIG)
                && input & tcflag_t(ICRNL | INLCR) == tcflag_t(ICRNL) && output & tcflag_t(OPOST) != 0
    }
    /// Its size now; nil once closed.
    var size: (cols: UInt16, rows: UInt16)? {
        phase.withLock {
            var ws = winsize()
            guard $0.open, ioctl(primaryFD, TIOCGWINSZ, &ws) == 0 else { return nil }
            return (ws.ws_col, ws.ws_row)
        }
    }
    func kill() {
        signal {
            Darwin.kill(-$0, SIGHUP)
            Darwin.kill($0, SIGTERM)
        }
    }

    /// The program and everything it started, read now: a shell runs each job in a process group of its own, and once
    /// the shell is gone its jobs belong to launchd and can't be found from here any more.
    func tree() -> [pid_t] { phase.withLock { $0.program == .reaped ? [] : Subprocess.tree(pid) } }

    /// How long `terminate` waits before SIGKILL: 2 s. KELP_TEST_SLOW stretches it along with the tests' waits (in a
    /// sanitizer's run), as `ExtensionEvents.eventDelay`, so a test that acts while a stop is under way still can.
    static let grace = 2 * (ProcessInfo.processInfo.environment["KELP_TEST_SLOW"].flatMap(Double.init) ?? 1)

    /// Hangup and SIGTERM to the program and everything it started (a server in a shell's job too), then SIGKILL to
    /// whatever is still there after `grace` seconds (some TUIs ignore SIGTERM, servers treat SIGHUP as "reload").
    /// Returns them all, for `Sessions.waitGone`.
    @discardableResult
    func terminate(grace: TimeInterval = PTY.grace) -> [pid_t] {
        let all = tree()
        phase.withLock { $0.stopped = true }
        kill()
        for child in all.dropFirst() {
            Darwin.kill(child, SIGHUP)
            Darwin.kill(child, SIGTERM)
        }
        Subprocess.lateKills.asyncAfter(deadline: .now() + grace) { [self] in
            signal {
                if Darwin.kill($0, 0) == 0 {
                    Darwin.kill(-$0, SIGKILL)
                    Darwin.kill($0, SIGKILL)
                }
            }   // holds the PTY, and so `phase`, until then
        }
        Subprocess.killLater(Array(all.dropFirst()), after: grace)
        return all
    }

    /// `action(pid)` while the pid is still this program's.
    private func signal(_ action: @Sendable (pid_t) -> Void) {
        phase.withLock { if $0.program != .reaped { action(pid) } }
    }
}

/// Closes an fd when asked, but never while a dispatch source still has it. When it is never asked (a hand-over), the
/// fd stays open.
final class FDCloser: Sendable {
    let fd: Int32
    private let state = OSAllocatedUnfairLock<(asked: Bool, watched: Bool, done: Bool)>(
        initialState: (false, false, false))
    private let closeFD: @Sendable (Int32) -> Void
    init(_ fd: Int32, closing: @escaping @Sendable (Int32) -> Void = { _ = close($0) }) {
        self.fd = fd
        closeFD = closing
    }
    /// A read source has the fd from now until its cancel handler runs (`cancelled`).
    func watch() { state.withLock { $0.watched = true } }
    /// Asks to close the fd once no source has it: at once, or when the cancel handler runs. However the source ended
    /// (hung up, or its own EOF), the fd is closed once, never under GCD.
    func ask() {
        state.withLock {
            $0.asked = true
            closeIfDue(&$0)
        }
    }
    func cancelled() {
        state.withLock {
            $0.watched = false
            closeIfDue(&$0)
        }
    }
    private func closeIfDue(_ flags: inout (asked: Bool, watched: Bool, done: Bool)) {
        if flags.asked && !flags.watched && !flags.done {
            flags.done = true
            closeFD(fd)
        }
    }
}
