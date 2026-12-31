import AgentData
import Agents
import Core
import Foundation

/// Handles a turn that a plan limit stopped. The record says so until the agent does anything else (`State.sync`), and
/// the session goes on by itself at the time it was told. This runs here in the daemon, on the ticker, because Kelp's
/// window can be closed by then.
extension LiveSession {
    /// Records that a hook said a plan limit was hit; the Stop that ended the turn comes right after.
    func hitLimit(_ reading: LimitScreens.Reading) {
        state.withLock { state in
            state.record.limitHit = LimitHit(kind: reading.kind, resets: reading.resets)
            emit(state.record)
        }
    }

    /// The user put the strip about the limit away, and the session no longer asks for them.
    func settleLimit() {
        state.withLock { state in
            state.record.limitHit?.settled = true
            emit(state.record)
        }
    }

    func continueAt(_ at: Date?) {
        state.withLock { state in
            guard at == nil || state.record.limitHit != nil else { return }
            state.record.continueAt = at
            state.record.limitHit?.stays = at == nil ? true : nil
            state.record.limitHit?.byRule = nil
            emit(state.record)
        }
    }

    /// Has a chat that a limit stopped go on after the reset, as every one does with `SettingKeys.continueAfterLimit`,
    /// unless the user cancelled that, or put the limit away before. A reset that has passed is left to the user: a
    /// time read wrong would have the chat run into its limit again and again. Once the setting is off (not `rules`),
    /// one that waits because of it stays where it is.
    func continueAfterLimit(_ rules: Bool, now: Date) {
        state.withLock { state in
            guard rules else {
                guard state.record.limitHit?.byRule == true else { return }
                state.record.continueAt = nil
                state.record.limitHit?.byRule = nil
                return emit(state.record)
            }
            guard let hit = state.record.limitHit, state.record.continueAt == nil, hit.settled != true,
                hit.stays != true, [.done, .error].contains(state.record.status), let at = hit.goesOnAt, at > now
            else { return }
            state.record.continueAt = at
            state.record.limitHit?.byRule = true
            emit(state.record)
        }
    }

    /// What takes the turn up again. Codex answers a "continue", and leaves a goal that the limit stopped where it is.
    private static func goOn(_ state: State) -> String {
        guard state.record.agent == Session.codexAgent, let chat = state.kept.transcript,
            CodexGoal.open(in: URL(fileURLWithPath: chat))?.isLimited == true
        else { return "continue" }
        return "/goal resume"
    }

    /// Types the continue once it is time and nothing is in the way (a half-typed line waits for its author), inside
    /// `state.withLock`. An agent that went on by itself (Claude Code can) has lost its `continueAt` by then, so it
    /// isn't told twice.
    func continueIfDue(_ state: inout State) {
        guard let at = state.record.continueAt, Date() >= at, !state.letGo, state.pendingPrompts.isEmpty,
            state.readyForText(submits: true)
        else { return }
        state.record.continueAt = nil
        state.trail.add("typed continue")
        type(Self.goOn(state), enter: true, paste: false, from: .goOn, &state)
        emit(state.record)
    }

    /// A "continue" that is due now waits another minute: without a network it would only fail, and after an error a
    /// session goes on by itself twice in a row at most.
    func waitForNetwork(now: Date) {
        state.withLock { state in
            guard let at = state.record.continueAt, at <= now + 1 else { return }   // due by this round's end
            state.record.continueAt = now + Self.retryPauses[0]
            emit(state.record)
        }
    }

    /// Pauses before each "continue" after an API error that passes, here in the daemon too (`continueIfDue`).
    static let retryPauses: [TimeInterval] = [60, 300]

    /// Schedules a continue after an API error that passes (`Hooks.passes`) ended the turn. The session goes on after a
    /// pause, twice in a row at most. Typing anything first, or the agent going on by itself, takes the `continueAt`
    /// away. Call it inside `state.withLock`.
    func retry(now: Date, _ state: inout State) {
        guard state.retries < Self.retryPauses.count else { return }
        let pause = Self.retryPauses[state.retries]
        state.retries += 1
        state.record.continueAt = now.addingTimeInterval(pause)
        state.trail.add("continues by itself in \(Int(pause)) s (\(state.retries) of \(Self.retryPauses.count))")
    }
}
