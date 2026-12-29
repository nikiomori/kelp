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
    /// words would be keys: before all of it when it `isSaid` to the agent. Call it on `sends`.
    func give(_ text: String, isSaid: Bool) -> (left: String, given: Int, isHeld: Bool) {
        guard let agent = state.withLock({ $0.record.isAgent ? $0.agent : nil }) else { return (text, 0, false) }
        if isSaid, state.withLock(\.isBehind) || !crushTakes() { return (text, 0, true) }
        let sent = agent.pictures.map { _ in SentPictures(text) }, limits = PictureLimits.of(agent.id)
        var given = 0, copied: Set<String> = [], isHeld = false
        for path in sent?.files.prefix(limits.count) ?? [] where !isHeld {
            given += 1
            let file = PictureCopy.fit(path, limits)
            if file != path { copied.insert(path) }
            guard let file else { continue }
            let from = state.withLock { $0.logSize }
            pty.write(Data(Self.pasted(ShellQuote.escapedPath(file)).utf8))
            pty.waitForWrites()
            waitForPicture(printedSince: from)
            isHeld = state.withLock(\.isBehind)
        }
        let words =
            agent.pictures.flatMap { takes in
                sent.map { Self.words(of: $0, for: takes, given: given, copied: copied) }
            } ?? text
        return (agent.spaced(words, afterPicture: given > 0), given, isHeld)
    }

    /// Waits until the program has the picture just pasted: words typed before that go to the model without it. It
    /// prints something then, but Claude Code ("Pasting…") and oh-my-pi ("Loading…") first say that they read it, for
    /// 0.6 s on a screenshot. What an agent at work prints says nothing, so it gets a second.
    private func waitForPicture(printedSince from: Int) {
        let start = ContinuousClock.now
        let least = state.withLock { $0.record.status == .working } ? 1 : 0.15
        repeat {
            Thread.sleep(forTimeInterval: 0.05)
            guard start.duration(to: .now) > .seconds(least) else { continue }
            let drawn = state.withLock { $0.logSize > from ? $0.drawn : nil }
            if let drawn, !isPasting(drawn) { return }
        } while start.duration(to: .now) < .seconds(5)
    }

    private func isPasting(_ drawn: Data) -> Bool {
        guard let size = pty.size else { return false }
        let screen = Log.session.attempt("reading whether a picture is there") {
            try Screen.text(of: drawn, cols: size.cols, rows: size.rows)
        }
        return screen?.contains(/Pasting…|Loading…/) == true
    }
}
