import Agents
import Core
import Foundation

/// Keys typed into a new terminal before its shell is ready wait for the shell's first prompt. Sent sooner, they reach
/// a terminal that echoes them itself, above where the prompt goes, and the shell then types them again in its prompt.
extension LiveSession.State {
    /// How long a new terminal's keys wait at most, for startup files that never get to a prompt.
    static let promptWait: TimeInterval = 10

    /// Holds keys from now until the first prompt, in a terminal whose shell marks it (Kelp's integration, this Mac).
    mutating func holdKeysForPrompt() {
        if record.isTerminal, record.tmux == nil, marksTag != nil { heldKeys = Data() }
    }

    /// What of `keys` goes to the shell now; the rest waits in `heldKeys`. ^C throws away what waits, as it would at a
    /// prompt; with nothing waiting it goes on, so a startup file that hangs can be stopped, and nothing is held after
    /// it (in bash it stops Kelp's marks too).
    mutating func keysToSend(_ keys: Data, now: Date = Date()) -> Data {
        guard let held = heldKeys else { return keys }
        if let all = releaseHeld(now: now) { return all + keys }
        if keys == Data([0x03]) {
            if held.isEmpty {
                heldKeys = nil
                return keys
            }
            heldKeys = Data()
            return Data()
        }
        heldKeys = held + keys
        return Data()
    }

    /// The keys held for the first prompt, once there's no use waiting: the prompt takes input, the output stopped
    /// mid-line for a second (a startup file asking something, or a prompt without Kelp's marks), or `promptWait`
    /// went by.
    mutating func releaseHeld(now: Date = Date()) -> Data? {
        guard let held = heldKeys else { return nil }
        let asking =
            ring.last.map { $0 != 0x0A && $0 != 0x0D } == true && now.timeIntervalSince(lastOutputAt ?? started) > 1
        guard promptReady || asking || now.timeIntervalSince(started) > Self.promptWait else { return nil }
        heldKeys = nil
        return held
    }

    /// Whether the program has started and rests, so it can be typed to: it's silent for a moment (`quiet`), 2 s or
    /// more after its start, or it has printed on for 25 s. An agent Kelp knows has a screen, and has started once
    /// something is drawn there: Kilo is silent for seconds as it loads, sets the terminal up, is silent again, and
    /// loses what was typed before it drew. Hermes prints first, and takes nothing until its field is there. Any other
    /// program may print nothing until it's typed to (cat). One of `restsAtPrompt` that said it rests is typed to after
    /// a shorter silence: a question may be drawn just then. Hermes has to rest each time: what it is told at work
    /// breaks off its answer. `size` is its terminal's.
    mutating func settled(quiet: Bool, size: (cols: UInt16, rows: UInt16)? = nil, now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(started)
        if drewAt == nil {
            if !AgentManifest.presets.contains(where: { $0.id == agent.id }) {
                drewAt = started
            } else if age > Self.drawingWait
                || (showsState ? shown.state != nil : !screen(LiveSession.menuReach).allSatisfy(\.isWhitespace))
            {
                drewAt = now
            }
        }
        let rests = saidItRests && kept.pasteMode && now.timeIntervalSince(lastOutputAt ?? started) > 0.5
        guard let drewAt,
            rests || quiet && age > 2 && (startedUp || !lacksModels(size)) || now.timeIntervalSince(drewAt) > 25
        else { return false }
        startedUp = true
        return !beginsTurn && !(showsState && record.status == .working)
    }
    /// Whether its screen says it has no models. OpenCode and Kilo draw that until they have read which there are, for
    /// seconds on a busy Mac, and answer a message with their list of providers, which takes what is typed next. Qwen
    /// Code turns a spinner where its field comes, before words in the user's language, and loses what is typed there.
    private func lacksModels(_ size: (cols: UInt16, rows: UInt16)?) -> Bool {
        let says = { (screen: String) in
            agent.id == "qwen"
                ? screen.contains(/^\ *[\u{2801}-\u{28FF}]\ /.anchorsMatchLineEndings())
                : screen.contains("No provider selected")
        }
        guard let size, says(screen(LiveSession.menuReach)) else { return false }
        let shown = Log.session.attempt("reading whether an agent has its models") {
            try Screen.text(of: drawn, cols: size.cols, rows: size.rows)   // without what was drawn over
        }
        return shown.map(says) == true
    }
    /// The agents that say they rest (OSC 7501) once their prompt takes words, and lose no tool server that still
    /// starts then: Claude Code tells its model of it, and Codex prints until it is up. OpenCode, Pi, Qwen Code and
    /// Copilot say it too soon, and lose what is typed.
    /// Limit: Crush, Grok and oh-my-pi take words then too, but weren't tried with a server that is slow to start.
    static let restsAtPrompt: Set = [Session.claudeAgent, Session.codexAgent]
    /// How long an agent's first drawing is waited for: a busy Mac takes half a minute to start one.
    static let drawingWait: TimeInterval = 90
}
