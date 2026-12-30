import Agents
import Core
import Foundation

// Who watches a session: its history for a terminal attached, letting go, and the hand-over between kelpds.

extension LiveSession {
    func tail(_ count: Int) -> Data { state.withLock { $0.ring.suffix(min(max(0, count), Self.ringLimit)) } }
    /// Attaches `conn` and returns the history; `conn` gets the output from here on. `send` runs under the lock with
    /// that history, so it goes out before any of the live output that follows. The history starts by setting the modes
    /// the cut-off part had set (Codex's alternate screen and mouse reporting), because without them the new terminal
    /// keeps the wheel and clicks to itself. Returns nil once the session was let go (`letGo`), because its program is
    /// stopping and nothing it shows would be live.
    @discardableResult
    func attach(_ conn: Int, send: @Sendable (Data) -> Void = { _ in }) -> Data? {
        let history = state.withLock { st -> Data? in
            guard !st.letGo else { return nil }
            st.attached.insert(conn)
            let history = st.historyModes.restore + TerminalReplies.withoutQueries(st.ring.suffix(Self.ringLimit))
            send(history)
            return history
        }
        if history != nil { repaint() }
        return history
    }
    func detach(_ conn: Int) { state.withLock { _ = $0.attached.remove(conn) } }
    /// Lets go of a session taken out of `live` with its program still to stop (paused, deleted), so nobody attaches
    /// from now on. Returns who was attached.
    func letGo() -> Set<Int> {
        state.withLock { st in
            st.letGo = true
            defer { st.attached = [] }
            return st.attached
        }
    }

    /// Takes input from a client, with `work` writing it. Returns nil (nothing done) once the session was let go and
    /// its program is stopping, so the caller wakes it again instead, or once its program ended: it stays in `live`
    /// until its exited record is saved, and the caller then says it has ended. An idle pause doesn't let go of a
    /// session with input on its way (`letGoIdle`).
    func input<T>(_ work: () throws -> T) rethrows -> T? {
        let open = state.withLock { st -> Bool in
            guard !st.letGo, !st.ended else { return false }
            st.inputs += 1
            st.inputsInFlight += 1
            return true
        }
        guard open else { return nil }
        defer { state.withLock { $0.inputsInFlight -= 1 } }
        return try work()
    }
    /// Whether the program has drawn and gone quiet after its start (or 25 s passed), so text sent now is typed at
    /// once, not kept for later.
    var startedUp: Bool { state.withLock { $0.startedUp } }
    /// How many inputs were taken so far. An idle pause lets go only if none came after it looked.
    var inputs: Int { state.withLock { $0.inputs } }
    /// `letGo` for an idle pause. It lets go only while nobody is attached, no input came since there were `seen`, and
    /// the session still rests. Candidates go one after another, up to 3 s each, so a later one may have moved on since
    /// it was picked.
    func letGoIdle(seen: Int) -> Bool {
        state.withLock { st in
            guard st.attached.isEmpty, st.inputs == seen, st.inputsInFlight == 0,
                [.done, .idle].contains(st.record.status)
            else { return false }
            guard st.kept.typing.isEmpty, !st.kept.draftWaiting else { return false }   // a half-typed line or a draft would go with the program
            st.letGo = true
            return true
        }
    }

    /// Tells a question not told yet (`defers`): its row is all the kelpd that takes the session over has.
    func tellNow() {
        state.withLock { st in
            st.dialog.since = .distantPast
            _ = st.sync()
        }
    }

    /// Gives the session up to the kelpd that takes over (`Sessions.handOver`), and its output is no longer read here.
    /// Returns what the new kelpd needs to show the same history. The log holds every byte the ring does by now (it's
    /// written as output is handled).
    func handedOver(fd: Int32) -> Handover.Session {
        state.withLock { st in
            st.kept.putAside = st.dialog.before
            st.kept.asksFor = st.asksBack ? st.dialog.command?.name : nil
            return Handover.Session(
                id: st.record.id, pid: pty.pid, fd: fd, modes: String(decoding: st.historyModes.restore, as: UTF8.self),
                bytes: min(st.ring.count, Self.ringLimit),
                pending: st.pendingPrompts.map { .init(text: $0.text, draft: $0.draft, paste: $0.paste) },
                status: .init(kept: st.kept, hooked: st.detector.hooked),
                reports: st.reports)
        }
    }

    /// Sets up a session taken over from the kelpd this one replaced. Its history is the log's last `bytes` (the old
    /// kelpd's ring), in `modes`. It's long past starting up, so no launch prompt, startup answer or title from its
    /// first prompt comes now.
    /// What was waiting to be typed (`pending`) is typed here once the agent is ready, as it would have been there.
    /// `status` is what its status rested on there; it is nil from a kelpd that didn't say.
    func adopted(
        modes: String, bytes: Int, pending: [Handover.Prompt] = [], reports: [String] = [],
        status: Handover.Status? = nil
    ) {
        let history = bytes > 0 ? Data(tail: bytes, of: logURL) ?? Data() : Data()
        readShellKeys()
        state.withLock { st in
            st.pendingPrompts = pending.map { ($0.text, $0.draft, $0.paste) }
            st.reports = reports
            st.ring = history
            st.ringModes.read(Data(modes.utf8))
            if let status { st.kept = status.kept }
            if status?.saysPasteMode != true {
                st.kept.pasteMode = modes.contains("\u{1B}[?2004h")   // from a kelpd that didn't say: as near as its modes tell
            }
            st.detector.adopted(
                st.record.status, screen: String(decoding: history.suffix(64_000), as: UTF8.self),
                hooked: status?.hooked
            )
            st.trail.add("\(st.record.status.rawValue) → \(st.detector.status.rawValue)  \(st.detector.source)")
            // A question read again may turn out to be none. The turn then ended long ago, so a session already read
            // stays read.
            if st.detector.status != st.record.status {
                st.record.status = st.detector.status
                emit(st.record)
            }
            if st.record.status == .waiting {
                st.dialog.before = st.kept.putAside
                st.dialog.command = st.kept.asksFor.map { .init(name: $0, at: Date(), isTyped: true, asks: true) }
            }
            st.dialog.saysSignIn = st.record.summary == StartupQuestion.notSignedIn   // looked for on its screen again
            st.startedUp = true
            st.typedYet = true
            st.dialogSettled = true
            st.sawFirstPrompt = true
        }
    }
}
