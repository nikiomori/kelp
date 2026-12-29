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
    /// What was sent and isn't in the conversation yet, oldest first, and the user's last message there.
    var sent: [String] { sending.filter { !cameBack($0) } }
    var sending: [String] = []
    @ObservationIgnored private var heard: String?
    /// The draft the last message was written from.
    @ObservationIgnored var lastSent: (text: String, draft: ChatDraft)?
    /// What was sent is held again: OpenBot didn't take it (`stopped` says why), or the agent has no account yet.
    private func cameBack(_ text: String) -> Bool { session?.next?.contains(text) == true }
    /// The question whose answers take clicks: a new one's do only after a moment, so a click or ↩ meant for something
    /// else can't answer it.
    private(set) var armed: String?
    /// The answer ↩ picks while the field is empty.
    var chosen = 0
    /// The answers to a dialog of several questions, as far as given.
    var sheet: ChatSheet?
    /// The change the agent asked to make last (`asking`), and how high the chat is, which bounds it.
    var change: AskedChange?
    var height: CGFloat = 0
    /// Kelp's own card about a database change is over the chat, with the change's rows, so the chat shows none.
    var askedElsewhere = false
    /// You are in another pane, so what works this chat is fainter (`View.control(of:)`).
    var isOther = false
    /// Shows the agent's terminal in the chat's place.
    @ObservationIgnored var showTerminal: () -> Void = {}

    /// What is typed and not sent, kept half a second after it last changed.
    var draft: ChatDraft {
        didSet {
            guard draft != oldValue else { return }
            keeping?.cancel()
            keeping = Task { if await passed(.milliseconds(500)) { keepDraft() } }
        }
    }
    @ObservationIgnored private var keeping: Task<Void, Never>?
    /// The agent's model, effort or mode is being changed, on its screen or by opening the chat again.
    var tuning: Bool { changing != nil }
    var changing: Changing?
    /// The change last asked for: the next one goes in after it.
    @ObservationIgnored var lastChange: Task<Void, Never>?
    /// The chat was opened again: what the pane attached to is gone.
    @ObservationIgnored var reopened: () -> Void = {}
    /// The message sent before that is being changed.
    var editing: ChatEdit?
    /// The menu under the field that is to open: /model or /effort was typed, or its keys pressed.
    var menu: Choice?
    enum Choice: Int { case model, effort }
    /// What is asked beside the agent's work, on its card.
    var aside: ChatAside?
    /// Which of the user's messages the page is to go to: the one before (-1) or after (1). Set by its keys.
    var goes: Int?
    /// A command that doesn't exist, just typed: the next ↩ sends it as words.
    var misspelt: Misspelt?
    struct Misspelt: Equatable { var text: String, name: String, meant: String }
    @ObservationIgnored var asked: Task<SessionOffers.Offers?, Never>?

    init(id: String, app: AppModel) {
        self.id = id
        self.app = app
        draft = ChatDraft.kept(id, in: app)
        translates = Self.translates(id, in: app)
    }

    func keepDraft() {
        keeping?.cancel()
        draft.keep(id, in: app)
    }

    var session: Session? { app.session(id) }
    var turns: [Turn] { conversation?.turns ?? [] }
    var working: Bool { session?.status == .working }

    /// What opens the artifact page the agent works on now. nil while it works on none.
    var pageNow: String? { working ? session?.page?.target : nil }
    /// What the rows of the pages it used do.
    var pages: ListedPages? { app.extensions.all.pages }
    /// Where the pages were drawn (`drawnPages`) when the user scrolled up from the chat's end. They stay there too
    /// until the user is back: one that goes takes away its room, and the words under it would move as they are read.
    var leftPages: [String: String] = [:]
    /// Small copies of the pictures shown (`thumbnail`).
    @ObservationIgnored var thumbnails: [ChatPicture: (image: NSImage, alone: Bool)] = [:]
    /// The pictures in its answers, and when each file was last changed.
    @ObservationIgnored var shown: [URL: (image: NSImage, changed: Date?)] = [:]

    /// Something on the page was opened by hand, so it grows downwards from there: what was clicked stays under the
    /// pointer. Back at its end, the page follows new words again.
    var holds = false

    /// The turn to scroll to, asked for from outside the page.
    var seeks: String?

    /// The work that is open (`ChatFold`).
    var unfolded: Set<String> = []
    /// What of the work under a message is open, by the part's id (`ChatPart`).
    @ObservationIgnored var openedParts: [String: ChatOpened] = [:]

    /// The turn isn't over: the agent works, or asks something it goes on from.
    var isOn: Bool { working || session?.questions != nil || kind.map { $0 != .reply && $0 != .look } == true }

    /// The answers that are over. Words an error cut short are none, so the work before them stays open, nor are those
    /// before a question the agent goes on from.
    var answers: [String: ChatAnswer] { ChatAnswer.all(turns, working: isOn || stopped != nil) }

    /// The messages shown in another language, by their turn (`ChatTranslation`).
    var translations: [String: ChatTranslation] = [:]
    /// The chat's switch: everything the agent writes shows translated (`ChatTranslateAll`).
    var translates = false
    /// The sentences translated so far, by the language they are now in.
    var known: [Locale.Language: ChatTranslation.Known] = [:]
    /// macOS couldn't translate, so all shows as it was written.
    var stuck = false
    /// The texts the switch is done with, those on the page and those to come there, the words outside them, and
    /// languages it can't read.
    @ObservationIgnored var settled: [String: String] = [:]
    @ObservationIgnored var onPage: Set<String> = []
    @ObservationIgnored var ahead: Set<String> = []
    @ObservationIgnored var inSight: [[ChatMarkdown.Block]] = []
    @ObservationIgnored var unread: Set<Locale.Language> = []
    /// Older texts that are translated and wait to be shown together, and when some last were.
    @ObservationIgnored var made: [String: ChatTranslation] = [:]
    @ObservationIgnored var madeAt = ContinuousClock.now
    @ObservationIgnored var translating: Task<Void, Never>?
    /// The languages macOS is to ask about, for a translation that waits for them.
    var wantsLanguages: WantedLanguages?
    /// nil where macOS can't.
    @ObservationIgnored var translator = ChatTranslation.mac
    @ObservationIgnored var reads = ChatTranslation.reading()

    /// What ⌘F found (`ChatFind`).
    var found = ChatFound()

    /// What the chat asks, as its card shows it. nil while it asks nothing.
    var asks: StripCardKind? { askedElsewhere || asksFirst ? nil : kind }
    private var kind: StripCardKind? {
        guard let session, session.status == .waiting else { return nil }
        return session.asksWhole != nil && session.choices == nil ? .permission : StripCardKind.of(session)
    }

    /// What its card is set up for. An agent may ask first and say what it offers a moment later (oh-my-pi).
    struct Card: Equatable { let question: String, questions: [SessionQuestion]? }
    var card: Card? {
        asks == nil ? nil : session.map { Card(question: $0.summary, questions: $0.questions) }
    }

    /// The agent asks something the arrows and digits answer.
    var waitsForAnswer: Bool { if case .choices? = asks { true } else { sheet != nil } }
    /// The user's messages, oldest first.
    var prompts: [Turn] { turns.filter { $0.role == .user } }
    /// The messages with a mark at the edge: none in a short chat.
    var marked: [Turn] { prompts.count > ChatMarks.few ? prompts : [] }

    /// Whether the agent said something Kelp couldn't read: it had a prompt (its title is made of the first one, and a
    /// turn has ended), yet its file holds nothing known.
    var unreadable: Bool {
        guard loaded, turns.isEmpty, conversation?.known != true, let session else { return false }
        return [.done, .error].contains(session.status)
            || session.status != .working && !session.title.isEmpty && !session.titleManual
    }

    /// The agent's words as it shows them, message by message, until its file has them. A message cut to fit keeps its
    /// end, and one that was stopped has more in the file, so its last words are looked for.
    var saying: [String] {
        guard let event = app.latest(ConversationEvent.self, id) else { return [] }
        let turn = turns.reversed().prefix { $0.role != .user || $0.amid == true }.filter { $0.role == .agent }
        let said = ((event.earlier ?? []) + [event.saying ?? ""])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        // One before the last the file has is there as well, or was dropped, as a lost connection does to a message.
        // Each is looked for after the one before it: a new message may begin as an old one did.
        var written = turn.reversed().map(\.text).joined(separator: "\n\n")[...], left = 0
        for (index, text) in said.enumerated() {
            guard let found = written.range(of: text.suffix(200), options: .literal) else { continue }
            (written, left) = (written[found.upperBound...], index + 1)
        }
        return Array(said.dropFirst(left))
    }

    /// The command the agent runs now, and what it prints.
    var running: ConversationEvent.Running? { working ? app.latest(ConversationEvent.self, id)?.running : nil }
    /// The step nothing came of yet, as the conversation has it: what an agent does that has no hooks to say so.
    /// Agents it started have rows.
    var stepNow: SessionConversation.Step? {
        guard working, let last = turns.last(where: { $0.note == nil }) else { return nil }
        return last.steps?.first { $0.waits == true && $0.helpers == nil }
    }

    // MARK: Reading

    @ObservationIgnored private var changed = false
    @ObservationIgnored private var reading: Task<Void, Never>?

    /// Reads the conversation again. One read goes at a time and is let finish, and a change during it brings one more:
    /// a file that grows faster than it is read would else never show.
    func refresh() async {
        changed = true
        let task =
            reading
            ?? Task {
                while changed {
                    changed = false
                    await load()
                }
                reading = nil
            }
        reading = task
        await task.value
    }

    func load() async {
        let limit = limit
        let (value, error) = await app.tryCall(SessionConversation(id: id, limit: limit))
        guard !Task.isCancelled, limit == self.limit else { return }   // more was asked for since
        failed = error
        // Nothing to read now (its host is away): what is shown stays. A question before the start is over then: the
        // agent has written nothing yet.
        if let read = value ?? nil { show(read) } else if error == nil { conversation?.asksFirst = nil }
        loaded = true
    }

    func show(_ read: SessionConversation.Conversation) {
        let before = turns.last, opens = conversation == nil && !loaded
        conversation = read.after(conversation)
        if !opens { translateNew(after: before) }
        let asked = prompts
        // Each message the file has more of is the first of those sent. Its pictures are drawn already.
        let new = asked.suffix(from: asked.lastIndex { $0.id == heard }.map { $0 + 1 } ?? 0)
        for (turn, sent) in zip(new, sending) where turn.words == PromptBand.split(sent).words {
            for (recorded, file) in zip(ChatPicture.all(turn.steps), ChatPicture.split(sent).pictures) {
                thumbnails[recorded] = thumbnails[file]
            }
        }
        sending.removeFirst(min(sending.count, new.count))
        heard = asked.last?.id
    }

    /// The most the daemon reads at once.
    static let longest = 4 << 20
    var canLoadEarlier: Bool { conversation?.more == true && limit < Self.longest }

    /// Reads more of the conversation's start: more than the text that is here.
    func loadEarlier() async {
        guard canLoadEarlier else { return }
        limit = min(Self.longest, 4 * max(limit, turns.reduce(0) { $0 + $1.text.utf8.count }))
        await load()
    }

    // MARK: Sending

    /// Sends `text` to the agent and returns whether it took it. While the agent asks something, the words are an
    /// answer of the user's own: they say no to a permission, or close the question, and the words come next.
    /// `words` sends a command that doesn't exist as words, which a space before it makes Claude Code take it for.
    /// `now` doesn't wait for the turn's end. `pasted` is what of it the user didn't write (`SessionSend.pasted`).
    func send(_ text: String, words: Bool = false, now: Bool = false, pasted: [String]? = nil) async -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !comments.isEmpty else { return false }
        let command =
            !words && ClaudeCommands.parse(text) != nil && !text.contains("\n") && (!isBot || text == "/clear")
        if sheet != nil, !command {
            sheet?.say(text)
            nextQuestion()
            return true
        }
        if !comments.isEmpty, !command { return await sendWithComments(text) }
        // An answer of the user's own to a question with answers to pick, for the hook that waits for it.
        if case .choices? = asks, !command, !waitsToStart, let asked = session?.oneQuestion,
            await app.call(SessionAnswer(id: id, answers: [asked: [text]])) == true
        {
            return true
        }
        let typed = words ? " " + text : text
        if holdsMessages, !command, !now {
            return await app.call(SessionNext(id: id, add: typed, pasted: pasted)) != nil
        }
        return await deliver(typed, command: command, pasted: pasted)
    }

    /// Whether what is sent now waits for the turn's end: the agent works, and hasn't answered yet.
    var holdsMessages: Bool { working && session?.answeredAtWork != true }

    /// Takes a held message back, and says whether it was still held.
    @discardableResult
    func takeBack(_ text: String) async -> Bool {
        if cameBack(text), let index = sending.firstIndex(of: text) { sending.remove(at: index) }
        return await app.call(SessionNext(id: id, take: text)) == true
    }

    /// Sends a held message at once, so the agent hears it in the middle of its turn.
    func sendNow(_ text: String) async {
        guard await takeBack(text), await !deliver(text, command: false) else { return }
        _ = await app.call(SessionNext(id: id, add: text))   // not taken: the banner says why, and it is held again
    }

    private func deliver(_ text: String, command: Bool, pasted: [String]? = nil) async -> Bool {
        if !command { sending.append(text) }
        switch isBot ? nil : asks {   // kelpd takes what is said to a bot as its answer
        case .permission?:
            let no = SessionChoose(
                id: id, answer: "deny", question: session?.summary, whole: session?.asksWhole)
            if await app.call(no) != true {
                await stop()
            }
        case .choices?, .look?: if !waitsToStart { await stop() }   // ⎋ there quits the agent
        case .reply?, nil: break
        }
        let last = turns.last?.id   // before it is sent: what it prints can be here before the daemon's answer
        guard await app.call(SessionSend(id: id, text: text, enter: true, pasted: pasted)) != nil else {
            if !command, let index = sending.lastIndex(of: text) { sending.remove(at: index) }
            return false
        }
        if command { Task { await followCommand(text, after: last) } }
        return true
    }

    /// Stops the turn, or closes what the agent asks, and returns the message the agent took back for it, as it was
    /// written. Only OpenBot stops a bot.
    @discardableResult
    func stop() async -> ChatDraft? {
        guard !isBot, let text = await app.call(SessionStop(id: id, takes: true)) ?? nil else { return nil }
        if let index = sending.lastIndex(of: text) { sending.remove(at: index) }
        await refresh()   // the conversation is without it now
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return lastSent.flatMap { $0.text == words ? $0.draft : nil } ?? ChatDraft(sent: words)
    }

    // MARK: Answering

    func arm(_ question: String?) async {
        (armed, chosen) = (nil, 0)
        sheet = question != nil && asks == .look ? session?.questions.map(ChatSheet.init) : nil
        guard let question else { return }
        if await passed(StripCard.armAfter) { armed = question }
    }
    /// Waits, and says whether the wait was let run out.
    func passed(_ wait: Duration) async -> Bool {
        do { try await Task.sleep(for: wait) } catch { return false }
        return true
    }
    var isArmed: Bool { armed != nil && armed == session?.summary }

    func answer(_ action: String) {
        guard let session, action == "deny" || isArmed else { return }
        if let whole = session.asksWhole {
            Task {
                let choice = SessionChoose(id: id, answer: action, question: session.summary, whole: whole)
                if await app.call(choice) != true { showTerminal() }
            }
            return
        }
        Notifications.answer(app, id, action, question: session.summary)
    }

    func pick(_ index: Int) {
        guard case .choices(let labels)? = asks, labels.indices.contains(index), isArmed else { return }
        let question = session?.summary, whole = session?.asksWhole
        Task {
            // The question is gone, or its menu can't be read: the terminal has it.
            if await app.call(SessionChoose(id: id, answer: labels[index], question: question, whole: whole)) != true {
                showTerminal()
            }
        }
    }

    /// Goes on to the next question, or sends all the answers after the last.
    func nextQuestion() {
        guard let sheet, isArmed, sheet.isAnswered else { return }
        guard sheet.isLast, let answers = sheet.answers else { return self.sheet?.forward() ?? () }
        Task {
            // No hook waits for them any more: the terminal has the dialog.
            if await app.call(SessionAnswer(id: id, answers: answers)) != true { showTerminal() }
        }
    }

    /// Moves the answer ↩ picks, and says whether there was one to move.
    func move(_ by: Int) -> Bool {
        if sheet != nil {
            sheet?.move(by)
            return true
        }
        guard case .choices(let labels)? = asks else { return false }
        chosen = (chosen + by + labels.count) % labels.count
        return true
    }
}
