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
}
