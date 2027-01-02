import AppKit
import Core
import DesignKit

extension Session {
    /// The status the session's mark shows. A terminal or a command (not an agent) shows as working while a program
    /// in it reports how far it got, a terminal shows its long command (`commandMark`), and an ended session the done
    /// or failed its program reported last (`lastReport`).
    package var markStatus: AgentStatus {
        progress != nil && !isAgent ? .working : commandMark ?? lastReport ?? status
    }
    /// What a terminal's long command shows on its tab while the shell runs: working, done or failed.
    var commandMark: AgentStatus? {
        isTerminal && status != .exited && status != .paused ? shellCommand?.mark : nil
    }
    /// Whether this record ends a terminal's long command that `old` showed running: news, unless it ended on screen.
    func endsLongCommand(after old: Session?) -> Bool {
        guard let was = old?.shellCommand, was.ended == nil, was.started == shellCommand?.started else { return false }
        return commandMark == .done || commandMark == .error
    }
    /// The status the mark on the session's row shows. A paused agent's row is dimmed, but a finished result you
    /// haven't read keeps its bright mark. An agent Kelp's going down cut short isn't a result: it stays paused.
    /// One that a plan limit stopped waits for you too (`stoppedAtLimit`), as
    /// does one whose followed pull request does (`followAsks`).
    package var shownStatus: AgentStatus {
        if stoppedAtLimit || followAsks { return .waiting }
        return status == .paused && unread && interruptedAt == nil ? .done : markStatus
    }
    /// Whether a plan limit stopped the agent and nobody has said how it goes on: it hasn't finished, whatever its
    /// status says, and someone has to decide.
    package var stoppedAtLimit: Bool {
        guard let limitHit, limitHit.settled != true, continueAt == nil else { return false }
        return [.done, .error, .paused].contains(status)
    }
    /// The state that earns a chat a mark on its logo: asking, failed, or done and not looked at. Its name says the
    /// rest, and the mark gives the state a shape for eyes that don't tell orange from red.
    package var cornerStatus: AgentStatus? {
        let st = shownStatus
        return st == .waiting || st == .error || (st == .done && unread && !followed) ? st : nil
    }
    /// Whether the agent is at work now, which its name's light says. One that has answered while its tests run isn't:
    /// its name is blue, with a glint for the tests.
    @_spi(Window) public var worksNow: Bool { shownStatus == .working && !answeredAtWork }
    /// Whether the agent's turn was cut short when Kelp went down (`interruptedAt`), and it waits to go on.
    package var interrupted: Bool { status == .paused && interruptedAt != nil }
    /// Whether the row says the agent was cut short: its mark and a bold name, until it is looked at or goes on.
    @_spi(Window) public var showsInterrupted: Bool { interrupted && unread }
    /// The status in words, such as "Working · 40 %" when the session says how far it got.
    /// A session whose connection to its host dropped says so, because "Ended" would read as finished.
    package var statusWords: String {
        if connectionLost { return String(localized: "Connection lost") }
        if let failing { return failing.next(at: .distantFuture) }   // no time: it would stand still here
        if answeredAtWork { return Self.answeredWords }
        let shown = markStatus
        if commandMark == .error, let code = shellCommand?.exit { return String(localized: "Failed · exit \(code)") }
        return shown == .working ? progress.map { "\(shown.words) · \($0) %" } ?? shown.words : shown.words
    }
    @_spi(Window) public static var answeredWords: String { String(localized: "Answered, work still runs") }
    /// What a working agent's tool does now, in words ("Editing callback.ts", "Reading 3 files"), from its hooks. nil
    /// when they don't say, while its turn is over and it waits for a command, and when the words would repeat the
    /// title.
    package var stepWords: String? {
        guard let step, status == .working, !waitsForCommand, !answeredAtWork else { return nil }
        let words = step.words
        let title = displayTitle.lowercased()
        return [words, step.what].contains { $0.lowercased() == title } ? nil : words
    }
    /// The plan a working agent keeps (`plan`), while it works and isn't waiting for its command. nil otherwise.
    package var shownPlan: SessionPlan? {
        guard let plan, status == .working, !waitsForCommand, !answeredAtWork, !plan.items.isEmpty else { return nil }
        return plan
    }
    /// "3/7 · Running tests": how far a working agent is through its plan, then the step it is on in the plan's words.
    /// nil without a plan.
    package var planWords: String? {
        guard let plan = shownPlan else { return nil }
        let count = "\(plan.done)/\(plan.items.count)"
        return plan.now.map { "\(count) · \($0.text)" } ?? count
    }
    /// "Reported by codex": the program that says itself how the session is doing (`reportedBy`), on its hover card.
    @_spi(Window) public var reporterLine: String? { reportedBy.map { String(localized: "Reported by \($0)") } }
    /// "Works in .claude/worktrees/fix-login" when the agent went out of the folder it started in.
    package var workingElsewhere: String? {
        guard let dir = workDir else { return nil }
        let inside = Paths.relative(dir, to: cwd) ?? (dir as NSString).abbreviatingWithTildeInPath
        return String(localized: "Works in \(inside)")
    }
}

extension ConversationEvent.Failing {
    /// What failed, as the conversation says it once the agent gives up.
    package var words: String {
        let times = times ?? 1
        return times == 1
            ? String(localized: "Request failed: \(why)")
            : String(localized: "Request failed \(times) times: \(why)")
    }
    /// What the agent does about it. `took` words the time it waits.
    package func next(
        at now: Date, _ took: (Double) -> String = { shortSpan($0, units: 2, smallest: .second) }
    ) -> String {
        guard let wait = again?.timeIntervalSince(now), wait > 0 else { return String(localized: "Trying again") }
        return String(localized: "Trying again in \(took(max(1, wait.rounded())))")
    }
}

/// Agents waiting for the user, in the order to visit them: questions and failures before finished work, oldest first.
@MainActor
@_spi(Window) public struct AttentionQueue {
    let app: AppModel
    package init(_ app: AppModel) { self.app = app }

    package var sessions: [Session] {
        app.sessions
            .filter(\.wantsYou)   // what the summary counts, including a paused agent's unread result
            // A chore's result is put away, not looked at; only its question or failure is for you.
            .filter { $0.shownStatus != .done || !app.isChore($0) }
            .filter { $0.parent == nil || $0.shownStatus != .done }   // a child's result goes to its parent, not you
            // In a workspace on the sidebar (an archived one isn't loaded), or Agents Overview's own, which has a row,
            // or a bot's, which has a face.
            .filter { $0.role == .overview || $0.isBotChat || app.worktree($0.worktreeId).map { !$0.archived } == true }
            .sorted { Self.order($0) < Self.order($1) }
    }

    /// Sorts finished results last, and the rest oldest first.
    private static func order(_ session: Session) -> (Int, Date) {
        (session.shownStatus == .done ? 1 : 0, session.since)
    }

    /// Returns the session after `current` (wrapping), so pressing again walks the whole queue.
    func next(after current: String?) -> Session? { Self.next(in: sessions, after: current) }

    /// Returns the session after `current` in `queue` (wrapping). It is the first one when `current` isn't in the
    /// queue, and nil when `current` is alone there.
    package static func next(in queue: [Session], after current: String?) -> Session? {
        guard let index = queue.firstIndex(where: { $0.id == current }) else { return queue.first }
        return queue.count > 1 ? queue[(index + 1) % queue.count] : nil
    }
}

extension Session {
    /// The chats the sidebar counts as needing you, and the results not looked at after them, each oldest first.
    @MainActor package static func needingYou(_ app: AppModel) -> [Session] { AttentionQueue(app).sessions }

    /// Returns a row's second line. It is what the row's own agent asks, or else what one of its children asks, under
    /// that child's name. `children` holds the agents it started and the ones they started (`AppModel.children(of:)`).
    /// `back` is why a parked agent came back (`Arrangement.parkedBack`), shown when nothing more urgent is. `plans`
    /// gives the words for a plan limit that stopped an agent (`Contributions.plans`), and `asks` a question in the
    /// reader's language (`AppModel.asks`).
    @MainActor package func rowLine(
        mode: String, children: [Session], back: String? = nil, plans: PlanWords? = nil,
        asks: (Session) -> String? = { _ in nil }
    ) -> (prefix: (String, NSColor)?, text: String)? {
        let own = askLine(mode: mode, plans: plans, asks: asks)
        guard own?.prefix == nil else { return own }
        if let back { return ((String(localized: "Back:"), .secondaryLabelColor), back) }
        for child in children {
            if let line = child.askLine(mode: mode, plans: plans, asks: asks), let color = line.prefix?.1 {
                return ((child.displayTitle + ":", color), line.text)
            }
        }
        return own
    }
}

/// What an agent's row says about the agent's state, for the sidebar and for everything that counts the same way.
extension Session {
    /// Returns the second line on an agent's row, or nil for none. It is "Limit: resets 3:40 PM" when a plan limit
    /// stopped the agent. For an agent that needs you, it is what the agent wants in its own words (its summary), such
    /// as "Asks: may I run npm test?" or "Failed: rate limit until 14:00". With `always`, every agent says what it is
    /// working on: why its request to the model fails, else how far through its plan (`planWords`), else the step its
    /// tool takes when its hooks say (`stepWords`), else its status.
    @MainActor package func askLine(
        mode: String, plans: PlanWords? = nil, asks: (Session) -> String? = { _ in nil }
    ) -> (prefix: (String, NSColor)?, text: String)? {
        let st = shownStatus
        let text = failing?.words ?? says(asks) ?? (st == .working ? planWords ?? stepWords : nil) ?? statusWords
        if mode != "never", let limit = plans?.rowLine(self) { return ((limit.word, .textOrange), limit.text) }
        switch (mode, st) {
        case ("never", _): return nil
        case (_, .waiting) where followAsks: return ((String(localized: "Asks:"), .textOrange), followWords ?? text)
        case (_, .waiting): return ((String(localized: "Asks:"), .textOrange), text)
        case (_, .error): return ((String(localized: "Failed:"), .textRed), text)
        case ("always", _): return (nil, text)
        default: return nil
        }
    }

    /// What it asks, in the reader's language where `asks` has that, or said last, for a line. nil when it says
    /// nothing.
    package func says(_ asks: (Session) -> String?) -> String? {
        let words = asks(self) ?? summary
        return words.isEmpty ? nil : plain(words)
    }
    /// `words` of its own for a place that draws no Markdown. What it asks to be allowed stays as it would run.
    package func plain(_ words: String) -> String { asksToRun ? words : words.withoutMarkdown }
    @_spi(Window) public var asksToRun: Bool { asksPermission || asksWhole != nil }

    /// Whether the chat is asking for you, has failed, or has finished and you haven't looked yet.
    package var wantsYou: Bool {
        let st = shownStatus
        return isChat && (st == .waiting || st == .error || (st == .done && unread && !followed))
    }

    /// Whether looking at the chat reads it: a result not looked at, including one whose agent was paused since
    /// (`shownStatus`), an answer given while its work goes on, a terminal's command that passed, or a program that
    /// ended by itself without an error. A question, a failure and a turn cut short stay until they are dealt with.
    @_spi(Window) public var readOnSight: Bool {
        unread
            && (shownStatus == .done || answeredAtWork || commandMark == .done
                || (status == .exited && !endedWithError))
    }

    /// Whether there is something to look at: finished, answered, asking or cut short, and not opened since (shown
    /// bold, like unread mail).
    package var isNews: Bool {
        unread && !followed && ([.done, .waiting, .error].contains(shownStatus) || answeredAtWork) || showsInterrupted
    }
}

extension SessionStep {
    package var words: String {
        let files = (files ?? 1) > 1 ? files : nil
        return switch doing {
        case .running: String(localized: "Running \(what)")
        case .editing: files.map { String(localized: "Editing \($0) files") } ?? String(localized: "Editing \(what)")
        case .writing: String(localized: "Writing \(what)")
        case .reading: files.map { String(localized: "Reading \($0) files") } ?? String(localized: "Reading \(what)")
        case .searching: String(localized: "Searching for \(what)")
        }
    }
}
