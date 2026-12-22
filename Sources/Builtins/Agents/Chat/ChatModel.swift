import AppKit
import Core
import KelpKit
import WorkbenchKit

/// One chat as Kelp draws it: its conversation, read from the file its agent keeps, and what the user does about it.
/// The agent goes on in its own terminal, so everything sent goes there as if it were typed.
@MainActor
@Observable
final class ChatModel {
    typealias Turn = SessionConversation.Turn
    let id: String
    @ObservationIgnored let app: AppModel
    private(set) var conversation: SessionConversation.Conversation?
    private(set) var loaded = false
    /// Why the conversation can't be read now, in the daemon's words.
    private(set) var failed: String?
    /// The most text read, which grows as the user scrolls up.
    private(set) var limit = 64 << 10
    /// What was sent and isn't in the conversation yet.
    private(set) var sent: Sent?
    /// The question whose answers take clicks: a new one's do only after a moment, so a click or ↩ meant for something
    /// else can't answer it.
    private(set) var armed: String?
    /// The answer ↩ picks while the field is empty.
    var chosen = 0
    /// Kelp's own card about a database change is over the chat, with the change's rows, so the chat shows none.
    var askedElsewhere = false
    /// Shows the agent's terminal in the chat's place.
    @ObservationIgnored var showTerminal: () -> Void = {}

    struct Sent: Equatable { var text: String, after: String? }

    init(id: String, app: AppModel) {
        self.id = id
        self.app = app
    }

    var session: Session? { app.session(id) }
    var turns: [Turn] { conversation?.turns ?? [] }
    var working: Bool { session?.status == .working }

    /// What the chat asks, as its card shows it. nil while it asks nothing.
    var asks: StripCardKind? {
        guard let session, session.status == .waiting, !askedElsewhere,
            MergeAsk(session.summary) == nil   // the pane asks it (`MergeAskCard`)
        else { return nil }
        return StripCardKind.of(session)
    }

    /// Whether the agent said something Kelp couldn't read: it had a prompt (its title is made of the first one, and a
    /// turn has ended), yet its file holds nothing known.
    var unreadable: Bool {
        guard loaded, turns.isEmpty, conversation?.known != true, let session else { return false }
        return [.done, .error].contains(session.status)
            || session.status != .working && !session.title.isEmpty && !session.titleManual
    }

    /// Whether the agent asks something in its terminal before it starts, so what is sent waits.
    var asksFirst: Bool { conversation?.asksFirst == true }

    // MARK: Reading

    func load() async {
        let (value, error) = await app.tryCall(SessionConversation(id: id, limit: limit))
        guard !Task.isCancelled else { return }
        failed = error
        // Nothing to read now (its host is away): what is shown stays.
        if let read = value ?? nil { conversation = read }
        loaded = true
        if let sent, turns.last(where: { $0.role == .user })?.id != sent.after { self.sent = nil }
    }

    /// Reads more of the conversation's start.
    func loadEarlier() async {
        guard conversation?.more == true, limit < 4 << 20 else { return }
        limit *= 4
        await load()
    }

    // MARK: Sending

    /// Sends `text` to the agent and returns whether it took it. While the agent asks something, the words are an
    /// answer of the user's own: they say no to a permission, or close the question, and the words come next.
    func send(_ text: String) async -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        let command = text.hasPrefix("/") && !text.contains("\n")
        if !command { sent = Sent(text: text, after: turns.last { $0.role == .user }?.id) }
        switch asks {
        case .permission?:
            if await app.call(SessionChoose(id: id, answer: "deny", question: session?.summary)) != true {
                await stop()
            }
        case .choices?, .look?: await stop()
        case .reply?, nil: break
        }
        guard await app.call(SessionSend(id: id, text: text, enter: true)) != nil else {
            sent = nil
            return false
        }
        if command { Task { await followCommand() } }
        return true
    }

    /// A slash command that starts no turn opens a screen of the agent's own (/model, /resume), which only its terminal
    /// shows.
    /// Limit: told by the agent not working two seconds on, so one that only prints a line shows the terminal too.
    private func followCommand() async {
        if await passed(Self.commandWait), !working { showTerminal() }
    }
    static let commandWait = Duration.seconds(2)

    /// Esc, as typed in the terminal: it stops the turn, or closes the question on screen.
    func stop() async { _ = await app.call(SessionWrite(id: id, base64: Data([0x1B]).base64EncodedString())) }

    // MARK: Answering

    func arm(_ question: String?) async {
        (armed, chosen) = (nil, 0)
        guard let question else { return }
        if await passed(StripCard.armAfter) { armed = question }
    }
    /// Waits, and says whether the wait was let run out.
    private func passed(_ wait: Duration) async -> Bool {
        do { try await Task.sleep(for: wait) } catch { return false }
        return true
    }
    var isArmed: Bool { armed != nil && armed == session?.summary }

    func answer(_ action: String) {
        guard let session, action == "deny" || isArmed else { return }
        Notifications.answer(app, id, action, question: session.summary)
    }

    func pick(_ index: Int) {
        guard case .choices(let labels)? = asks, labels.indices.contains(index), isArmed else { return }
        let question = session?.summary
        Task {
            // The question is gone, or its menu can't be read: the terminal has it.
            if await app.call(SessionChoose(id: id, answer: labels[index], question: question)) != true {
                showTerminal()
            }
        }
    }

    /// Moves the answer ↩ picks, and says whether there was one to move.
    func move(_ by: Int) -> Bool {
        guard case .choices(let labels)? = asks else { return false }
        chosen = (chosen + by + labels.count) % labels.count
        return true
    }

    // MARK: Opening

    /// Opens a changed file beside the chat: its diff in the turn it was changed in, or the file itself when Kelp has
    /// no snapshot of that turn (a project on a host, a turn long past).
    func open(_ file: SessionTurn.Turn.File, of turn: Turn) async {
        guard let session, let workspace = session.worktreeId else { return }
        let path = fullPath(file.path)
        let marks = await app.quiet(SessionTurns(id: id)) ?? []
        let mark = marks.first { mark in turn.at.map { mark.at <= $0 } ?? false }   // newest first
        let uri =
            mark.flatMap { mark in
                Paths.relative(path, to: mark.folder).map {
                    TabURI.diff(workspace, file: $0, source: .turn, session: id, turn: mark.id)
                }
            } ?? TabURI.file(path)
        _ = app.workbench.openBeside(uri, in: workspace)
    }

    /// Opens a link of the agent's as its terminal does.
    func open(_ url: URL) {
        guard let session else { return }
        PaneView.openLink(
            url, cwd: session.currentDir, elsewhere: app.repos.map(\.path), workspace: session.worktreeId,
            session: id, in: app)
    }

    func fullPath(_ path: String) -> String {
        path.hasPrefix("/") ? path : ((session?.currentDir ?? "/") as NSString).appendingPathComponent(path)
    }

    /// The folder a file is in, from the chat's own ("" for a file right in it).
    func folder(of path: String) -> String {
        let folder = (fullPath(path) as NSString).deletingLastPathComponent
        guard let session, folder != session.cwd else { return "" }
        return Paths.relative(folder, to: session.cwd) ?? (folder as NSString).abbreviatingWithTildeInPath
    }
}
