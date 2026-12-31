import Agents
import Core
import Foundation

extension LiveSession {
    /// What a session's status and typing rest on beside its record, all of it handed to the kelpd that takes over
    /// (`Handover.Status`), so a field added here goes over an update by itself. When this was lost, a Stop held for
    /// subagents read as done three minutes after an update, a dialog answered elsewhere stayed Needs You, an agent
    /// that reports itself was guessed at again, a multi-line send was submitted line by line, and the next send's
    /// Enter sent an unread draft or the user's half line. It is read leniently, so a field an older kelpd didn't hand
    /// over has its default.
    struct Kept: Codable, Sendable {
        /// The last Stop was held as working (subagents, a goal, a command): the agent is quiet by design until it wakes.
        var holding = false
        /// The last Stop left work in the background or a timer, so the agent is quiet but something will wake it. It
        /// is assumed until a Stop says otherwise.
        var parked = true
        /// The last Stop asked the user something while work it would have been held for went on (`stop(asks:)`): the
        /// row is done, but a pause would end that work.
        var askedAtWork = false
        /// Agents it started are in that work, which the record of a chat that is done no longer names.
        var leftAgents = false
        /// The user cut short the turn that the last Stop ended, so it isn't done either once what it was held for is.
        var cut = false
        /// The questions its hooks told that aren't over, which of them the row asks, and what its report calls the
        /// dialog on its screen (`OpenAsk`). Claude Code sends no hook for an answer, and none for the next dialog of a
        /// batch when the first is answered.
        var open: [OpenAsk] = [], front: UUID?, named: OpenAsk.Named?
        /// The questions that the hooks of an agent on a host reported, by their words. Of several at once nobody says
        /// which is on its screen. "" is one that may be open and that nobody named (`State.hostAsks`).
        var hostAsks: [String] = []
        /// Whether AskUserQuestion is open. A key answers one of its questions, and only its PostToolUse says that was
        /// the last.
        var questionOpen = false
        /// The question an agent with hooks reported and none of its hooks told of (`besideHooks`).
        var reportAsked: ReportAsked?
        /// How its turn stands by its own reports, of an agent whose reports tell a stop (`turnReported`).
        var ownTurn: OwnTurn?
        /// The status that a question only the screen shows put aside (`Dialog.before`), and the command that made the
        /// agent ask it (`asksBack`), for the kelpd that takes over.
        var putAside: AgentStatus?, asksFor: String?
        /// What the hooks told of the open questions whose menus come after them: which of these the menu on the screen
        /// is for, only the menu says.
        var toldAsks: [ToldAsk] = []
        var turnEnd = TurnEnd()
        var transcript: String?
        /// The conversation this one is a copy of, until its own file has the words (`Conversations.transcript`).
        var copiedFrom: URL?
        /// A line was sent and no key pressed since, so the input box is empty; `typing` alone can't say (↑ brings
        /// back an old prompt).
        var boxEmpty = false
        /// Whether the program turned on bracketed paste (ESC[?2004h), so it tells a paste from typing.
        var pasteMode = false
        /// Whether the agent has shown its field, with the cursor in it, since it started (`State.noteField`).
        var showedField = false
        /// A paste began (ESC[200~) and its end (ESC[201~) hasn't come yet: what comes until then is pasted text.
        var pasting = false
        /// A draft is typed but not sent (an issue's brief, a hand-off's): the user reads it and presses Return. Until
        /// the user types anything, text sent meanwhile waits behind the draft, because its Enter would submit the
        /// draft unread.
        var draftWaiting = false
        /// What the user typed and hasn't sent, as far as their keys tell (arrows and history recall aren't followed).
        var typing = ""
        /// When the message the agent took back was said (`LiveSession.stop`): from its sending to the stop.
        var takenBack: DateInterval?
        /// Whether a hook or a report came, which shows the agent has hooks and they run.
        var hooksSpoke = false
        /// Whose turn runs, which decides what Agents Overview's agent may do in it (`OverviewRules`).
        var turnRights = TurnRights()
        /// What the last Stop said of the routine's run this chat is (`RunVerdict`), for the run's record.
        var verdict: RunVerdict?
        /// What the user allowed the agent or denied it from Kelp, for its chat: no agent writes that down. With no
        /// `denied` it is what the agent's program said in its terminal alone.
        /// Limit: what was answered in the terminal isn't there, nor what was before the agent last started.
        var permissions: [Permission] = []
        struct Permission: Codable, Sendable { let at: Date, what: String, denied: Bool? }
        /// Messages the user wrote that weren't typed yet, and what in them isn't theirs (`SessionSend.pasted`).
        var ownWords: [OwnWords] = []
        struct OwnWords: Codable, Sendable { let text: String, pasted: [String] }
        /// The messages typed into the agent since a turn of it last ended. Until its conversation has them, only the
        /// running agent does (`State.owed`). Limit: what was typed in the terminal isn't there.
        var unheard: [OwedInput] = []
        /// What the user showed in Agents Overview's chat, for the goal made of it.
        var shownPictures = ShownPictures()

        init() {}

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let kept = Kept()
            holding = try container.decodeIfPresent(Bool.self, forKey: .holding) ?? kept.holding
            parked = try container.decodeIfPresent(Bool.self, forKey: .parked) ?? kept.parked
            askedAtWork = try container.decodeIfPresent(Bool.self, forKey: .askedAtWork) ?? kept.askedAtWork
            leftAgents = try container.decodeIfPresent(Bool.self, forKey: .leftAgents) ?? kept.leftAgents
            cut = try container.decodeIfPresent(Bool.self, forKey: .cut) ?? kept.cut
            open = try container.decodeIfPresent([OpenAsk].self, forKey: .open) ?? Self.counted(from: decoder)
            front = try container.decodeIfPresent(UUID.self, forKey: .front) ?? (open.count == 1 ? open[0].id : nil)
            named = try container.decodeIfPresent(OpenAsk.Named.self, forKey: .named)
            hostAsks = try container.decodeIfPresent([String].self, forKey: .hostAsks) ?? kept.hostAsks
            questionOpen = try container.decodeIfPresent(Bool.self, forKey: .questionOpen) ?? kept.questionOpen
            reportAsked = try container.decodeIfPresent(ReportAsked.self, forKey: .reportAsked)
            ownTurn = try container.decodeIfPresent(OwnTurn.self, forKey: .ownTurn)
            putAside = try container.decodeIfPresent(AgentStatus.self, forKey: .putAside)
            asksFor = try container.decodeIfPresent(String.self, forKey: .asksFor)
            toldAsks = try container.decodeIfPresent([ToldAsk].self, forKey: .toldAsks) ?? kept.toldAsks
            turnEnd = try container.decodeIfPresent(TurnEnd.self, forKey: .turnEnd) ?? kept.turnEnd
            transcript = try container.decodeIfPresent(String.self, forKey: .transcript)
            copiedFrom = try container.decodeIfPresent(URL.self, forKey: .copiedFrom)
            boxEmpty = try container.decodeIfPresent(Bool.self, forKey: .boxEmpty) ?? kept.boxEmpty
            pasteMode = try container.decodeIfPresent(Bool.self, forKey: .pasteMode) ?? kept.pasteMode
            showedField = try container.decodeIfPresent(Bool.self, forKey: .showedField) ?? kept.showedField
            pasting = try container.decodeIfPresent(Bool.self, forKey: .pasting) ?? kept.pasting
            draftWaiting = try container.decodeIfPresent(Bool.self, forKey: .draftWaiting) ?? kept.draftWaiting
            typing = try container.decodeIfPresent(String.self, forKey: .typing) ?? kept.typing
            takenBack = try container.decodeIfPresent(DateInterval.self, forKey: .takenBack)
            hooksSpoke = try container.decodeIfPresent(Bool.self, forKey: .hooksSpoke) ?? kept.hooksSpoke
            turnRights = try container.decodeIfPresent(TurnRights.self, forKey: .turnRights) ?? kept.turnRights
            verdict = try container.decodeIfPresent(RunVerdict.self, forKey: .verdict)
            permissions = try container.decodeIfPresent([Permission].self, forKey: .permissions) ?? kept.permissions
            ownWords = try container.decodeIfPresent([OwnWords].self, forKey: .ownWords) ?? kept.ownWords
            unheard = try container.decodeIfPresent([OwedInput].self, forKey: .unheard) ?? kept.unheard
            shownPictures =
                try container.decodeIfPresent(ShownPictures.self, forKey: .shownPictures) ?? kept.shownPictures
        }

        /// An older kelpd only counted the open questions, by who asked. The row has the words of the last.
        private static func counted(from decoder: Decoder) throws -> [OpenAsk] {
            struct Counted: Decodable { let asking: [String: Int]? }
            return try (Counted(from: decoder).asking ?? [:]).flatMap { who, count in
                (0..<count).map { _ in OpenAsk(by: who, at: nil, says: .init(), told: nil, isForm: false) }
            }
        }
    }

    /// A turn that ended was cut short, by a stop or a "No", or it is over by itself.
    enum OwnTurn: String, Codable, Sendable { case runs, cut, over }

    /// `by` is the record that asks ("" for the agent itself), and `before` is the status its answer goes back to.
    struct ReportAsked: Codable, Sendable {
        var by: String, before: AgentStatus
    }
}
