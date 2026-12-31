import Agents
import Core
import Foundation

/// The pictures a message begins with. An agent takes one from a paste that is its path and nothing else, as a terminal
/// gives a file dropped on it. Among words the path stays words, and the "/" it starts with opens Crush's commands.
extension LiveSession {
    /// The words typed after the pictures of `sent`, of which the agent has the first `given`. The path of the user's
    /// own file stays in them for an agent that doesn't tell its model of it: the work may be on that file. One Kelp
    /// saved (a paste, the phone, a copy on a server or of a picture in a chat) isn't theirs. Any other that went as a
    /// copy (`copied`) is named, because no agent knows its file from the copy. When the agent doesn't have them all,
    /// each is named, so the chat knows which there are (`ChatPicture.split`).
    static func words(
        of sent: SentPictures, for agent: AgentManifest.Pictures, given: Int? = nil, copied: Set<String> = []
    ) -> String {
        let isNamed = agent == .unread || given ?? sent.files.count < sent.files.count
        let named = sent.files.filter { isNamed || (agent == .bare || copied.contains($0)) && !isKelps($0) }
        return (named.map(ShellQuote.escapedPath) + [sent.words]).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Whether Kelp saved the file at `path`, alone or in a folder of its own.
    private static func isKelps(_ path: String) -> Bool {
        path.hasPrefix("/tmp/kelp-") || path.contains(/\/kelp-(?:chat-|[0-9A-F]{8}[.\/])/)
    }

    /// Gives the program the pictures `text` begins with, and returns what is left to type, with the spaces that takes
    /// (`AgentManifest.spaced`), and how many pictures it got. `isHeld` when a dialog came up meanwhile, for which the
    /// words would be keys: before all of it when it `isSaid` to the agent, over whose field a dialog may be `left`
    /// (`fieldTakes`). Call it on `sends`.
    func give(_ text: String, isSaid: Bool, over left: LeftOpen?) -> (rest: String, given: Int, isHeld: Bool) {
        guard let agent = state.withLock({ $0.record.isAgent ? $0.agent : nil }) else { return (text, 0, false) }
        if isSaid, !fieldTakes(left) { return (text, 0, true) }
        let sent = agent.pictures.map { _ in SentPictures(text) }, limits = PictureLimits.of(agent.id)
        var given = 0, copied: Set<String> = [], isHeld = false
        for path in sent?.files.prefix(limits.count) ?? [] where !isHeld {
            given += 1
            let file = PictureCopy.fit(path, limits)
            let opens = limits.opensPaths && file != nil && !SentPictures.needsCopy(path)
            if file != path, !opens { copied.insert(path) }
            guard let file else { continue }
            let from = state.withLock { $0.logSize }, before = marks()
            pty.write(Data(Self.pasted(ShellQuote.escapedPath(file)).utf8))
            pty.waitForWrites()
            waitForPicture(after: before, printedSince: from)
            isHeld = state.withLock(\.isBehind)
        }
        let words =
            agent.pictures.flatMap { takes in
                sent.map { Self.words(of: $0, for: takes, given: given, copied: copied) }
            } ?? text
        return (agent.spaced(words, afterPicture: given > 0), given, isHeld)
    }

    /// Waits until the program has the picture just pasted: words typed before that go to the model without it. Its
    /// mark comes where `before` was then, but Claude Code ("Pasting…") and oh-my-pi ("Loading…") first say that they
    /// read it, for 0.6 s on a screenshot. One without a mark gets two seconds: what else is printed says nothing, as
    /// by an agent at work or by the face that blinks on Copilot's first page.
    private func waitForPicture(after before: [String], printedSince from: Int) {
        let start = ContinuousClock.now
        var rows = before
        repeat {
            Thread.sleep(forTimeInterval: 0.05)
            let now = marks(), isMarked = now != before && now == rows   // twice, so not amid a redraw
            rows = now
            guard start.duration(to: .now) > .seconds(isMarked ? 0.15 : 2) else { continue }
            if state.withLock({ $0.logSize > from }), !shown().contains(/Pasting…|Loading…/) { return }
        } while start.duration(to: .now) < .seconds(5)
    }

    /// Where the agent marks the pictures it has: in the field, before the cursor. Crush does in the row above that,
    /// and Qwen Code in rows over the field's frame, where only its work moves anything else. Copilot's cursor stays at
    /// the field's start once its terminal was looked at, so its marks count wherever they are, also broken by a row's
    /// end.
    private func marks() -> [String] {
        let (agent, isAtWork) = state.withLock { ($0.record.agent, $0.record.status == .working) }
        if agent == "copilot" { return shown().matches(of: /\[image:[^\]]*/).map { String($0.output) } }
        let rows = toCursor()
        return rows.suffix(agent == "crush" ? 2 : agent == "qwen" && !isAtWork ? rows.count : 1)
    }
}
