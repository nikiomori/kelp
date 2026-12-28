import Agents
import Core
import Foundation

/// The pictures a message begins with. An agent takes one from a paste that is its path and nothing else, as a terminal
/// gives a file dropped on it. Among words the path stays words, and the "/" it starts with opens Crush's commands.
extension LiveSession {
    /// The words typed after the pictures of `sent`, of which the agent has the first `given`. The path of the user's
    /// own file stays in them for an agent that doesn't tell its model of it: the work may be on that file. One Kelp
    /// saved (a paste, the phone, a copy on a server or of a picture in a chat) isn't theirs. A picture given as a copy
    /// is always named, because no agent knows its file from the copy.
    static func words(of sent: SentPictures, for agent: AgentManifest.Pictures, given: Int? = nil) -> String {
        let named = sent.files.enumerated().filter { place, file in
            place >= given ?? sent.files.count || agent == .unread || SentPictures.needsCopy(file)
                || agent == .bare && !file.hasPrefix("/tmp/kelp-")
                    && !file.contains(/\/kelp-(?:chat-.*|[0-9A-F]{8}\.(?:png|jpg))$/)
        }
        return (named.map { ShellQuote.escapedPath($0.element) } + [sent.words]).filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Gives the program the pictures `text` begins with, and returns what is left to type: a space before it when a
    /// picture is there already, or when it starts with a path, which isn't a command. `isHeld` when a dialog came up
    /// meanwhile, for which the words would be keys. Call it on `sends`.
    func give(_ text: String) -> (left: String, isHeld: Bool) {
        guard let agent = state.withLock({ $0.record.isAgent ? $0.agent : nil }) else { return (text, false) }
        let sent = agent.pictures.map { _ in SentPictures(text) }
        var given = 0, isHeld = false
        for file in sent?.files ?? [] where !isHeld {
            given += 1
            guard let file = SentPictures.needsCopy(file) ? PictureCopy.make(of: file) : file else { continue }
            let from = state.withLock { $0.logSize }
            pty.write(Data(Self.pasted(ShellQuote.escapedPath(file)).utf8))
            pty.waitForWrites()
            waitForPicture(printedSince: from)
            isHeld = state.withLock { !$0.takesEnter(after: "") }
        }
        let words =
            agent.pictures.flatMap { takes in sent.map { Self.words(of: $0, for: takes, given: given) } } ?? text
        let isPath = words.hasPrefix("/") && ClaudeCommands.parse(words) == nil
        return (!words.isEmpty && (given > 0 || isPath) ? " " + words : words, isHeld)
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

extension LiveSession.State {
    /// Keeps `words`, whose pictures are in the box already, until the dialog that came up meanwhile is over.
    mutating func hold(_ words: String, notOwn: [String]?, paste: Bool) {
        (kept.boxEmpty, lineSentUp) = (false, nil)
        if let notOwn { kept.ownWords.append(.init(text: words, pasted: notOwn)) }
        pendingPrompts.insert((words, false, paste), at: 0)
    }
}
