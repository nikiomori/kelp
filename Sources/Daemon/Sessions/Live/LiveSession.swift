import Agents
import Core
import Foundation
import GitKit
import os

/// A running PTY plus its history ring buffer, disk log and status detector.
/// Everything that changes is in `state`, read and written only inside `state.withLock`; what it calls out to (the
/// daemon's callbacks, sends to clients) runs after the lock, or is queued under it where order matters (`emit`).
final class LiveSession: Sendable {
    static let ringLimit = 1 << 20
    /// How far back, in bytes, a menu is looked for (`menuScreen`): over an hour of a dot blinking.
    static let menuReach = 256 << 10
    /// Past this size the log keeps only what the ring holds, so a chatty dev server can't fill the disk.
    static let logLimit = 8 << 20

    /// What the daemon hears from the session, fixed before the program starts.
    struct Callbacks: Sendable {
        /// Raw output, for the connections attached at that moment.
        var output: @Sendable (_ session: String, _ data: Data, _ attached: Set<Int>) -> Void = { _, _, _ in }
        /// A changed record, in the order the changes were made (`emit`).
        var status: @Sendable (LiveSession, Session) -> Void = { _, _ in }
        var firstPrompt: @Sendable (String) -> Void = { _ in }
        /// The topic the agent keeps in the terminal's title (Claude Code does): a short name for the session.
        var topic: (@Sendable (String) -> Void)?
        /// The first local URL a process prints (dev servers), which the app opens in the worktree's browser.
        var localURL: (@Sendable (String) -> Void)?
        /// The port a server says it couldn't get, before it printed any URL.
        var busyPort: (@Sendable (Int) -> Void)?
        /// Plan usage the agent printed (Claude Code's "used 80% of your weekly limit").
        var limits: (@Sendable ([LimitScreens.Reading]) -> Void)?
        /// A turn began, with how its folder was and what was staged then (nil: nothing to write), for `SessionTurns`.
        var turnStarted: (@Sendable (SessionTurns.Mark, String?) -> Void)?
        /// A turn kept by `turnStarted` stopped, leaving its folder as this snapshot.
        var turnStopped: (@Sendable (_ turn: String, _ tree: String) -> Void)?
        var chatFile: @Sendable (LiveSession) -> URL? = { _ in nil }   // for `OpenCall`
        /// A turn ended: the prompt that started it, and what was sent while it ran. Its pages keep a version.
        var turnEnded: (@Sendable (String, [String]) -> Void)?
        /// Takes the text sent to a bot's chat, where it goes to OpenBot and isn't typed (`Bots`).
        var say: (@Sendable (String) -> Void)?
    }

    let pty: PTY
    let callbacks: Callbacks
    /// Whether a pause can bring the session back (its agent resumes, or it runs in tmux), fixed by what it was started
    /// with.
    let resumable: Bool
    let state: OSAllocatedUnfairLock<State>
    private let log: FileHandle?
    /// Whether a failed write of the history was logged already. It is logged once, because a full disk fails every
    /// chunk after it.
    private let logFailed = OSAllocatedUnfairLock(initialState: false)
    /// What ⌘P last made of the output, and the output's stamp then (`searchable`).
    let searched = OSAllocatedUnfairLock<(stamp: [Int], text: OutputSearch.Lines)?>(initialState: nil)
    let logURL: URL
    let trail: StatusTrail
    let said = SaidOnScreen(), failing = FailingOnScreen(), stateScreen = StateOnScreen()
    /// Everything written into the program, in order: text Kelp types (Enter included, see `type`) and the user's keys,
    /// so keys pressed while a send waits for its Enter land after that Enter instead of being sent with it.
    let sends = DispatchQueue(label: "kelp.session.send")
    private let statusQueue = DispatchQueue(label: "kelp.session.status")
    let turnWork = DispatchQueue(label: "kelp.session.turn", qos: .utility)
    // "EADDRINUSE: address already in use :::3000", "Port 3000 is already in use", "… bind(2) for "127.0.0.1" port 3000".
    // swiftlint:disable:next force_try
    static let busyRegex = try! NSRegularExpression(
        pattern: #"port (\d{2,5}) is (?:already )?in use|(?:EADDRINUSE|address already in use)[^\n]*?[: ](\d{4,5})\b"#,
        options: .caseInsensitive)
    /// What an agent prints once its turn was cut short: Claude Code's "Interrupted · What should Claude do instead?"
    /// (for Esc on its question, which ends the turn with no hook, "Declined to answer Claude's questions"), Codex's
    /// "■ Conversation interrupted - tell the model what to do differently." Words placed one by one come with odd spacing.
    static let stoppedMarkers = [
        "Interrupted", "What should Claude do instead", "tell Claude what to do",
        "declined to answer questions", "Declined to answer Claude", "Conversation interrupted",
        "tell the model what to do"
    ]
    static func printedStopped(_ seen: String) -> Bool {
        let flat = seen.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return stoppedMarkers.contains(where: flat.contains)
    }

    convenience init(
        record: Session, manifest: AgentManifest, argv: [String], env: [String: String], historyDir: URL, cols: UInt16,
        rows: UInt16, callbacks: Callbacks
    ) throws {
        try Paths.ensure(historyDir)
        self.init(
            record: record, manifest: manifest,
            pty: try PTY(argv: argv, cwd: record.cwd, env: env, cols: cols, rows: rows),
            historyDir: historyDir, callbacks: callbacks)
        useShellKeys(env)
        state.withLock { $0.holdKeysForPrompt() }
    }

    /// `pty` was started for this session, or taken over from the kelpd before this one (`Sessions.adopt`).
    init(record: Session, manifest: AgentManifest, pty: PTY, historyDir: URL, callbacks: Callbacks) {
        var rec = record
        // A woken session goes on in the same log: what it showed before the pause stays readable.
        logURL = historyDir.appendingPathComponent("\(record.id).log")
        trail = StatusTrail(history: historyDir, session: record.id)
        if !FileManager.default.fileExists(atPath: logURL.path) {
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
        }
        do { log = try FileHandle(forWritingTo: logURL) } catch {
            log = nil   // it runs, unrecorded
            Log.session.error("no history for session \(record.id, privacy: .public): \(error)")
        }
        var logSize = Int((try? log?.seekToEnd()) ?? 0)
        if logSize > Self.logLimit, let tail = Self.trimmed(log, logURL) { logSize = tail }
        self.pty = pty
        resumable = Sessions.resumable(record, [manifest])
        rec.pid = pty.pid
        self.callbacks = callbacks
        state = OSAllocatedUnfairLock(
            initialState: State(record: rec, manifest: manifest, logSize: logSize, callbacks: callbacks, trail: trail))
        pty.onOutput = { [weak self] d in self?.handleOutput(d) }
        pty.onExit = { [weak self] code in self?.handleExit(code) }
    }

    /// Stops a session being deleted, so neither its exit nor anything else saves its record again.
    @discardableResult
    func discard() -> [pid_t] {
        state.withLock { $0.final = true }
        return pty.terminate()
    }
    /// Marks the record as the last one (a pause, an end), so nothing the session does saves it again.
    func finish() { state.withLock { $0.final = true } }
    var isFinal: Bool { state.withLock { $0.final } }
    var topic: String? { state.withLock { $0.lastTopic } }
    /// Claude Code's transcript path (from hook payloads), which also tells where its subagents' transcripts live.
    var transcriptPath: String? {
        get { state.withLock { $0.kept.transcript } }
        set { state.withLock { $0.kept.transcript = newValue } }
    }
    /// How long the session has done nothing. For an agent with hooks this goes by its status (and someone typing),
    /// because at rest it still redraws by itself, such as Claude Code's "Checking for updates". For the others, output
    /// is all there is.
    func idleSeconds(at now: Date) -> TimeInterval {
        state.withLock { st in
            let last =
                st.hooked
                ? max(st.record.statusAt ?? st.started, st.lastInputAt ?? st.started) : st.lastOutputAt ?? st.started
            return now.timeIntervalSince(last)
        }
    }
    var isAttached: Bool { state.withLock { !$0.attached.isEmpty } }
    var snapshot: Session { state.withLock { $0.record } }

    /// Trims the log to its own last `ringLimit` bytes, read from the file, and returns its new size. After a wake the
    /// ring holds only what was printed since, and trimming to that would drop most of what the session showed before
    /// its pause.
    private static func trimmed(_ log: FileHandle?, _ url: URL) -> Int? {
        guard let log, let tail = Data(tail: ringLimit, of: url) else { return nil }
        let trimmed: Void? = Log.session.attempt("trimming \(url.lastPathComponent)") {
            try log.truncate(atOffset: 0)
            try log.write(contentsOf: tail)
        }
        guard trimmed != nil else { return nil }
        return tail.count
    }

    /// What a chunk of output asked for, done after the lock.
    private struct Heard: Sendable {
        var probe = false, topic: String?, url: String?, busy: Int?, limits: [LimitScreens.Reading] = []
        var answer: (input: String, asked: NSRegularExpression, after: Double)?
        var attached = Set<Int>(), id = ""
        var trimLog = false
        var answers = Data()   // to its questions to the terminal, while none is attached to answer them
    }

    /// Runs on the PTY's queue, one chunk after another, so the log is written here, after the lock, in that order.
    private func handleOutput(_ chunk: Data) {
        let text = state.withLock { st in
            let (whole, rest) = UTF8Chunks.split(st.utf8Carry + chunk)
            st.utf8Carry = rest
            return String(decoding: whole, as: UTF8.self)
        }
        let heard = state.withLock { hear(chunk, text, &$0) }
        notePassword(chunk)
        // Disk, off the lock: a slow disk or the trim (a megabyte read back) doesn't hold up typing, attaching or status.
        do { try log?.write(contentsOf: chunk) } catch {   // fails per chunk; logged the first time only
            if !logFailed.withLock({
                defer { $0 = true }
                return $0
            }) {
                Log.session.error("history of \(self.snapshot.id, privacy: .public) stops here: \(error)")
            }
        }
        if heard.trimLog, let size = Self.trimmed(log, logURL) { state.withLock { $0.logSize = size } }
        if heard.probe { write(Data(ProgramStatus.queryReply.utf8)) }   // "I read OSC 7501": the agent starts reporting
        if !heard.answers.isEmpty { write(heard.answers) }   // after the probe's, which counts only before them
        if !heard.limits.isEmpty { callbacks.limits?(heard.limits) }
        if let url = heard.url { callbacks.localURL?(url) }
        if let port = heard.busy { callbacks.busyPort?(port) }
        if let topic = heard.topic { callbacks.topic?(topic) }
        if let answer = heard.answer {
            DispatchQueue.global().asyncAfter(deadline: .now() + answer.after) { [weak self] in
                self?.pressIfStillAsked(answer)
            }
        }
        callbacks.output(heard.id, chunk, heard.attached)
    }

    /// Inside the lock, feeds the chunk to the ring and the readers, and returns what to do about it once the lock is
    /// let go.
    private func hear(_ chunk: Data, _ text: String, _ st: inout State) -> Heard {
        st.lastLifeUp = ProcessInfo.processInfo.systemUptime
        st.ring.append(chunk)
        // A copy, at twice the limit: removeFirst on Data only re-slices, and the storage kept every byte the session
        // ever printed (300 MB of output held 300 MB). The slack makes the copy rare.
        if st.ring.count > 2 * Self.ringLimit {
            st.ringModes.read(st.ring.dropLast(Self.ringLimit))
            st.ring = Data(st.ring.suffix(Self.ringLimit))
        }
        (st.logSize, st.turnDrawn) = (st.logSize + chunk.count, st.turnDrawn + chunk.count)
        st.noteDrawn(chunk.count)
        let said = (st.record.summary, st.record.progress, st.record.limitHit, st.record.codexThread, st.menuID)
        var heard = Heard(probe: st.readReports(text, chunk), topic: st.readTopic(text, chunk))
        let marked = readShell(text, chunk, &st), told = st.readNotifications(text, chunk)
        if let keys = st.releaseHeld() { write(keys) }   // under the lock: keys typed next go after them
        // The chunk without escapes, once, for the two readers that want it.
        let plain = st.interruptArmed != nil || (!st.sawURL && st.wantsURL) ? StatusDetector.stripANSI(text) : ""
        if let arm = st.interruptArmed { st.interruptArmed = (arm.at, String((arm.seen + plain).suffix(4000))) }
        if Date() > st.redrawUntil {
            st.detector.output(text)
            st.lastOutputAt = Date()
        }
        st.notePasteMode(chunk)
        heard.answer = st.autoAnswer()
        heard.url = st.localURL(plain)
        heard.busy = st.busyPort(plain)
        heard.limits = st.newLimits(chunk)
        heard.attached = st.attached
        heard.answers = st.answers(to: chunk)
        heard.id = st.record.id
        heard.trimLog = st.logSize > Self.logLimit
        let changed = st.sync()
        let now = (st.record.summary, st.record.progress, st.record.limitHit, st.record.codexThread, st.menuID)
        emit(changed ?? (said != now || marked || told ? st.record : nil))
        return heard
    }

    /// Presses the auto-answer's key, unless its question is gone or someone typed (it would land in what came next).
    private func pressIfStillAsked(_ answer: (input: String, asked: NSRegularExpression, after: Double)) {
        state.withLock { st in
            st.answersDue -= 1
            let tail = st.screen(4000), whole = NSRange(tail.startIndex..., in: tail)
            guard !st.typedYet, answer.asked.firstMatch(in: tail, range: whole) != nil else { return }
            st.lastOutputAt = Date()   // the launch prompt waits for what the key brings up
            write(Data(answer.input.utf8))   // queued under the lock: no text gets ahead of it
        }
    }

    /// Also runs on the PTY's queue, after its last output, so the log closes after the last write.
    private func handleExit(_ code: Int32) {
        let why = whyEnded(code)
        state.withLock { st in
            st.ended = true
            st.commandDue = nil
            if st.record.status == .paused { return }
            // Only a program's own report outlives it. A hooked agent's reports are its hooks, and from tmux on a host
            // only an agent's hooks get through (`Hooks.hostSettingsJSON`).
            let own = st.detector.reported && !st.hooked && st.record.tmux == nil
            st.record.lastReport = own && [.done, .error].contains(st.record.status) ? st.record.status : nil
            st.detector.exited()
            let exitCode = (code & 0x7f) == 0 ? (code >> 8) & 0xff : 0   // killed by a signal (closed, stopped) isn't a failure
            if exitCode != 0, !st.record.isTerminal, st.record.lastReport != .error {   // the program's own words stay
                st.record.summary = why ?? ExitReason.unsaid(Int(exitCode))
            }
            st.endCommands(at: Date(), withBackground: true)
            st.record.progress = nil
            st.record.exitCode = Int((code & 0x7f) == 0 ? (code >> 8) & 0xff : 128 + (code & 0x7f))
            let changed = st.sync()
            if !st.onTrial || pty.phases.stopped { emit(changed) }
        }
        if let log { Log.session.attempt("closing a history log") { try log.close() } }
    }

    /// Applies a `kelp report`. Returns the record to publish when only what it says changed (a new state goes out
    /// through `callbacks.status`).
    func report(_ report: ProgramStatus.Report) -> Session? {
        state.withLock { st in
            st.apply(report)
            let changed = st.sync()
            emit(changed)
            return changed == nil ? st.record : nil
        }
    }

    /// Hands a change to `callbacks.status` (saved, sent to the app, turn bookkeeping) in the order the changes were made:
    /// called inside `state.withLock`, so it's queued in that order and run one after another. If it were called after
    /// the lock, from whichever thread made the change, an older "working" could be saved after a newer "done" and
    /// stay.
    func emit(_ session: Session?) {
        guard let session else { return }
        statusQueue.async { self.callbacks.status(self, session) }   // holds the session until it ran: one just taken out of `live` still says so
    }
    /// Runs `body` on the status queue, after every change queued before it.
    func inOrder(_ body: @escaping @Sendable () -> Void) { state.withLock { _ in statusQueue.async(execute: body) } }

    /// Moves on what time moves on: a quiet screen settling its status, text waiting to be typed, the timers. Returns
    /// whether there was anything to do; a session at rest (`State.atRest`) costs a look under its lock and no more.
    @discardableResult
    func tick() -> Bool {
        guard !state.withLock({ $0.atRest }) else { return false }
        steer()
        readScreen()
        state.withLock { st in
            st.detector.tick()
            st.releaseStale()
            if let keys = st.releaseHeld() { write(keys) }
            st.hooksSilent()
            if let arm = st.interruptArmed {
                if st.lastHookAt > arm.at {
                    st.interruptArmed = nil
                } else if st.claudeRests ?? Self.printedStopped(arm.seen) {   // its screen shows older stops again
                    st.stoppedByUser()
                } else if Date().timeIntervalSince(arm.at) > 10 {
                    st.interruptArmed = nil
                }
            }
            let named = st.nameAfterShell()
            if st.noteQuiet() || st.commandRanLong() || named { emit(st.record) }
            emit(st.sync())
            continueIfDue(&st)
            if st.dialog.entered != nil { sends.async { [weak self] in self?.enterAgain() } }
            // Deliver the launch prompt once the TUI has drawn and gone quiet (or after a timeout).
            // A program that prints nothing (cat) is quiet too.
            let isSilent = Date().timeIntervalSince(st.lastOutputAt ?? st.started) > 1.5
            let quiet = isSilent && (st.startedUp || !hasPick(st.record))
            let settled = st.settled(quiet: quiet, size: pty.size)
            // Not once the session is let go, because a session being handed over takes what waits along with it
            // (`handedOver`).
            if let prompt = st.pendingPrompts.first, settled, !st.letGo, st.readyForText(submits: !prompt.draft) {
                st.pendingPrompts.removeFirst()
                type(prompt.text, enter: !prompt.draft, paste: prompt.paste, &st)   // queued here, under the lock: nothing sent meanwhile gets ahead
            }
            if quiet, settled { typeNext(&st) }
            if quiet, settled, !st.letGo, st.takesReport() {
                // For a program that takes no pastes, the report goes on one line, because each of its newlines would
                // submit a part.
                let report = st.reports.removeFirst()
                type(
                    st.kept.pasteMode ? report : report.replacingOccurrences(of: "\n", with: " "), enter: true,
                    paste: false, from: .report,
                    &st)
            }
        }
        return true
    }

    /// Writes bytes into the program after anything Kelp is still typing (`sends`), so a key never lands between a
    /// send's text and its Enter.
    func write(_ data: Data, menuID: UUID? = nil) {
        let answers = TerminalReplies.isReply(data)
        sends.async { [state, pty] in
            guard let menuID else { return pty.write(data, answers: answers) }
            let check = { @Sendable (send: () -> Int) -> Int? in
                state.withLockUnchecked { $0.menuID == menuID && $0.kelpQuestion == nil ? send() : nil }
            }
            pty.write(data, guardedBy: check)
        }
    }

    /// For a hand-over, stops taking input (a caller is refused, not told it went in), then waits until what was taken
    /// is written to the program (a program that doesn't read is given up on after `within` seconds).
    func drainInput(within seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        _ = letGo()
        while state.withLock({ $0.inputsInFlight }) > 0, Date() < end { usleep(10_000) }
        sends.sync {}
        while pty.queued.withLock({ $0 }) > 0, Date() < end { usleep(10_000) }
    }

    func update(_ change: @Sendable (inout Session) -> Void) -> Session {
        state.withLock {
            change(&$0.record)
            return $0.record
        }
    }

    /// Attached again to a program that kept running (a remote agent in its tmux session): StatusDetector.attachedToRunning.
    func attachedToRunning() { state.withLock { $0.detector.attachedToRunning() } }

    /// Hibernation: the PTY dies but the record says so, so the UI shows "Paused" instead of "Exited".
    func markHibernated() {
        state.withLock { st in
            st.trail.add("\(st.record.status.rawValue) → hibernated")
            st.detector.override(.paused)
            st.record.status = .paused
        }
    }

    func overrideStatus(_ status: AgentStatus) {
        state.withLock { st in
            st.detector.override(status)
            emit(st.sync())
        }
    }
}
