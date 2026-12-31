import Agents
import AppKit
import Core
import DesignKit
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
    /// The project's files by their names (`files`), read again once the chat went on.
    @ObservationIgnored let byName = Kept<String?, Task<[String: String], Never>>()
    private(set) var conversation: SessionConversation.Conversation?
    private(set) var loaded = false
    /// Since when the agent was in the status it had as the conversation was read last.
    @ObservationIgnored private(set) var readAt: Date?
    /// Why the conversation can't be read now, in the daemon's words.
    private(set) var failed: String?
    /// The most text read, which grows as the user scrolls up.
    private(set) var limit = 64 << 10
    /// What was sent and isn't in the conversation yet, oldest first, and the user's last message there (`sent`).
    var sending: [String] = []
    @ObservationIgnored private var heard: String?
    /// The last turn of the conversation /new was sent in: the page is empty until there is another.
    /// Limit: also when the user goes back to that conversation in the terminal, till something is said in it.
    @ObservationIgnored var left: String?
    /// The draft the last message was written from.
    @ObservationIgnored var lastSent: (text: String, draft: ChatDraft)?
    /// What was sent is held again: OpenBot didn't take it (`stopped` says why), or the agent has no account yet.
    func cameBack(_ text: String) -> Bool { session?.next?.contains(text) == true }
    /// The card whose answers take clicks: a new one's do only after a moment, so a click or ↩ meant for something else
    /// can't answer it. `answered`: when one was answered here.
    private(set) var armed: Card?
    private var armedIn: [String: String] = [:]
    @ObservationIgnored private var answered = Date.distantPast
    /// When the newest tasks came up (`startNewTasks`), nil once the user wrote something since.
    @ObservationIgnored var tasksCame: Date?
    @ObservationIgnored var endInSight = true   // the chat's end, where they stand
    /// The answer the arrows went to, or the one whose number was typed.
    var moved: Int?
    /// The answer ↩ picks while the field is empty.
    var chosen: Int? { moved ?? session?.choices.flatMap { AgentMenu.start($0, marked: session?.choiceAt) } }
    /// The answers to a dialog of several questions, as far as given.
    var sheet: ChatSheet?
    /// The change the agent asked to make last (`asking`), and how high the chat is, which bounds it.
    var change: AskedChange?
    var height: CGFloat = 0
    /// Kelp's own card about a database change is over the chat, with the change's rows, so the chat shows none.
    var askedElsewhere = false
    /// You are in another pane, so what works this chat is fainter (`View.control(of:)`).
    var isOther = false
    /// Shows the agent's terminal in the chat's place: `byHand` when its button was clicked, else because it has what
    /// the chat can't show.
    @ObservationIgnored var showTerminal: (_ byHand: Bool) -> Void = { _ in }
    /// The field under the chat, which is told what comes into the draft from elsewhere. It isn't set from the draft
    /// as that changes: that may be heard of only as the next letter is typed, and would take it away.
    @ObservationIgnored weak var field: ChatField.Handle?

    /// What is typed and not sent, kept half a second after it last changed.
    var draft: ChatDraft {
        didSet {
            guard draft != oldValue else { return }
            keeping?.cancel()
            keeping = Task { if await passed(.milliseconds(500)) { keepDraft() } }
        }
    }
    @ObservationIgnored private var keeping: Task<Void, Never>?
    /// The model, effort or mode being changed, on the agent's screen or by opening the chat again.
    var changing: Changing?
    /// The change last asked for. Claude Code takes the next one after it.
    @ObservationIgnored var lastChange: Task<Void, Never>?
    /// The message sent before that is being changed.
    var editing: ChatEdit?
    /// The menu under the field that is to open: /model or /effort was typed, or its keys pressed.
    var menu: Choice?
    /// ⇧⇥ chose a mode: it shows until the next letter, also where the keys that send a message stand.
    var showsMode = false
    /// What is asked beside the agent's work, on its card.
    var aside: ChatAside?
    /// Which of the user's messages the page is to go to: the one before (-1) or after (1). Set by its keys.
    var goes: Int?
    /// A command that doesn't exist, just typed: the next ↩ sends it as words.
    var misspelt: Misspelt?
    /// Files of a message that are no longer there: ↩ said so, and the next one sends it without them.
    var gone: [String] = []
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
    /// What the agent had said when the user's last message came, which belongs above it. Copilot's file has the
    /// message before its turn begins.
    @ObservationIgnored private(set) var past: [String] = []
    /// The step it was at as it began to write, in words (`doing`).
    @ObservationIgnored var stepOver: String?
    var working: Bool { session?.status == .working }

    /// Where the pages were drawn (`drawnPages`) when the user scrolled up from the chat's end. They stay there too
    /// until the user is back: one that goes takes away its room, and the words under it would move as they are read.
    var leftPages: [String: String] = [:]
    /// Where each page's picture stood last: it stays there while the agent works on the page.
    @ObservationIgnored var stoodPages: [String: String] = [:]
    /// Small copies of the pictures shown (`thumbnail`).
    @ObservationIgnored var thumbnails: [ChatPicture: (image: NSImage, alone: Bool)] = [:]
    /// The pictures in its answers, and when each file was last changed.
    @ObservationIgnored var shown: [URL: (image: NSImage, changed: Date?)] = [:]
    /// Shows files in Quick Look, the one at the number first.
    @ObservationIgnored var quickLook: ([URL], Int) -> Void = { PathQuickLook.show($0, at: $1) }

    /// Something on the page was opened by hand, so it grows downwards from there: what was clicked stays under the
    /// pointer. Back at its end, the page follows new words again.
    var holds = false
    /// It opens or shuts right now (`unfolds`).
    var isUnfolding = false
    /// The user works in a page the agent made (`ListedPages.Sight.live`).
    var isInPage = false

    /// The turn to scroll to, asked for from outside the page.
    var seeks: String?

    /// The work that is open (`ChatFold`).
    var unfolded: Set<String> = []
    /// What of the work under a message is open, by the part's id (`ChatPart`).
    @ObservationIgnored var openedParts: [String: ChatOpened] = [:]

    /// The turn isn't over: the agent works, or asks something it goes on from.
    var isOn: Bool { working || session?.questions != nil || kind.map { $0 != .reply && $0 != .look } == true }

    /// The last turn that was over (`isOver`).
    var lastOver: String?
    /// The turns Kelp has the files from before, newest first, as the last one left them (`readTurns`).
    var turnsKept: [SessionTurns.Mark] = []

    /// The messages shown in another language, by their turn (`ChatTranslation`).
    var translations: [String: ChatTranslation] = [:]
    /// The chat's switch: everything the agent writes shows translated (`ChatTranslateAll`).
    var translates = false
    /// The sentences translated so far, by the language they are now in.
    var known: [Locale.Language: ChatTranslation.Known] = [:]
    /// macOS couldn't translate, so all shows as it was written.
    var stuck = false
    /// The texts the switch is done with, those on the page and to come, words outside them, languages it can't read.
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

    /// The agent asks something the arrows and digits answer.
    var waitsForAnswer: Bool { if case .choices? = asks { true } else { sheet != nil } }
    /// The agent asks something that words answer too, or only they do (an empty list of answers).
    private var takesWords: Bool { if case .choices? = asks { true } else { asks == .look && session?.choices != nil } }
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

    /// The command the agent runs now, and what it prints.
    var running: ConversationEvent.Running? { working ? app.latest(ConversationEvent.self, id)?.running : nil }
    /// The step nothing came of yet, as the conversation has it: what an agent does that has no hooks to say so.
    /// Agents it started have rows.
    var stepNow: SessionConversation.Step? {
        working ? last?.steps?.first { $0.waits == true && $0.helpers == nil } : nil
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
        let before = turns.last, opens = conversation == nil && !loaded, began = begins
        conversation = read.after(conversation, left: left)
        readAt = session?.statusAt
        if !opens { translateNew(after: before) }
        let asked = prompts
        let new = asked.suffix(from: asked.lastIndex { $0.id == heard }.map { $0 + 1 } ?? 0)
        if !opens, !new.isEmpty { (past, stepOver) = (sayingAll, nil) }
        // Each message the file has more of is the one sent with its words, whose pictures are drawn already, or the
        // first of those sent, which the agent has in other words. One it never heard stays.
        for turn in new where !sending.isEmpty {
            let same = sending.firstIndex { PromptBand.split($0).words == turn.words }
            let sent = sending.remove(at: same ?? 0)
            guard same != nil else { continue }
            for (recorded, file) in zip(ChatPicture.all(turn.steps), ChatPicture.split(sent).pictures) {
                thumbnails[recorded] = thumbnails[file]
            }
        }
        if sending.isEmpty { sending = read.waiting ?? [] }   // sent before, and its agent stopped before it began
        heard = asked.last?.id
        ends(opens: opens, began: began)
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
        // An answer of the user's own to a question that takes one, for the hook or the menu that waits for it.
        if takesWords, !command, !waitsToStart, let asked = session?.oneQuestion,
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

    /// Sends a held message at once, amid the agent's turn. It is no answer to what the agent asks by then.
    func sendNow(_ text: String) async {
        guard !sendsEdit, await takeBack(text) else { return }
        if asks == nil, await deliver(text, command: false) { return }
        _ = await app.call(SessionNext(id: id, add: text))   // not taken: the banner says why, and it is held again
    }

    private func deliver(_ text: String, command: Bool, pasted: [String]? = nil) async -> Bool {
        let said = command ? message(of: text) : text
        if let said { sending.append(said) }
        switch isBot ? nil : asks {   // kelpd takes what is said to a bot as its answer
        case .permission?:
            var no = session.map { SessionChoose("deny", to: $0, whole: $0.asksWhole) }
            no?.wordsFollow = true
            if let no, await app.call(no) != true { await stop() }
        case .choices?, .look?:   // before the start ⎋ quits the agent
            // What it had for its next step goes in ahead of the words that stopped it.
            if !waitsToStart, let back = await stop() { _ = await deliver(back.message(to: nil), command: false) }
        case .reply?, nil: break
        }
        let last = turns.last?.id   // before it is sent: what it prints can be here before the daemon's answer
        guard await app.call(SessionSend(id: id, text: text, enter: true, pasted: pasted)) != nil else {
            if let said, let index = sending.lastIndex(of: said) { sending.remove(at: index) }
            return false
        }
        if command { Task { await followCommand(text, after: last) } }
        return true
    }

    /// Stops the turn, or closes what the agent asks, and returns what the agent took back for it, as it was written.
    /// Only OpenBot stops a bot.
    @discardableResult
    func stop() async -> ChatDraft? {
        guard !isBot, let text = await app.call(SessionStop(id: id, takes: true)) ?? nil else { return nil }
        sending.removeAll { "\n\(text)\n".contains("\n\($0)\n") }   // each message in it is on lines of its own
        await refresh()   // the conversation is without it now
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return lastSent.flatMap { $0.text == words ? $0.draft : nil } ?? ChatDraft(sent: words)
    }

    // MARK: Answering

    func arm(_ question: String?) async {
        moved = nil
        sheet = question != nil && asks == .look ? session?.questions.map(ChatSheet.init) : nil
        await armAnew()
    }
    /// Answers are taken once the card has stood a moment in the words it is in now: a translation moves them.
    func armAnew() async {
        armed = nil
        guard let card else { return }
        let said = said
        if await passed(StripCard.armAfter) { (armed, armedIn) = (card, said) }
    }
    /// Waits, and says whether the wait was let run out.
    func passed(_ wait: Duration) async -> Bool {
        do { try await Task.sleep(for: wait) } catch { return false }
        return true
    }
    var isArmed: Bool { armed != nil && armed == card && armedIn == said }

    func answer(_ action: String) {
        let denies = action == "deny" && armedIn == said && Date().timeIntervalSince(answered) > StripCard.arming
        guard isArmed || denies else { return }
        give(action)
    }

    func pick(_ index: Int?) {
        guard case .choices(let labels)? = asks, let index, labels.indices.contains(index), isArmed else { return }
        give(labels[index])
    }

    /// Answers the card, once: the second click of two isn't for what is asked next.
    private func give(_ answer: String) {
        guard let session else { return }
        let asked = card
        (armed, answered) = (nil, Date())
        Task {
            guard await app.call(SessionChoose(answer, to: session, whole: session.asksWhole)) != true else { return }
            armed = asked
            if isArmed { showTerminal(false) }   // its menu can't be read, or no hook waits now: the terminal has it
        }
    }
}
