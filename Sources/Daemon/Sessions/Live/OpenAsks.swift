import Agents
import Core
import Foundation

/// A question that a hook of the agent told and that isn't over. Several may be open at once, the calls of one message
/// and what an agent it started asks beside them: their hooks all come at the start, and then the agent's screen shows
/// one dialog after another, in an order of its own. The row asks the one that is there, which the agent's own report
/// names, and never the one whose hook came last (`askNext`). An answer goes to that question's own hook
/// (`PermissionWaits`), and in keys only where no other can be on the screen (`takesKeys`). The one that the report
/// names alone has the agent's own answers, read off its menu (`isNamedAlone`).
///
/// Only what a hook told is here, and `State.asked` is about that. What an agent without hooks reports (Crush, Muse,
/// Hermes), what no hook told of (`Kept.reportAsked`) and what is read off the screen stand on the row alone.
struct OpenAsk: Codable, Sendable {
    var id = UUID()
    /// Whose it is: a subagent's id, or "" for the chat's own agent.
    let by: String
    /// When its hook ran, which that hook says again as it waits for the answer.
    let at: TimeInterval?
    let says: Words, told: ToldAsk?
    /// The agent's own question. A key answers one page of it, and only its tool's end says that it is through.
    let isForm: Bool
    /// It was on the screen and went without an answer that Kelp knows of. It isn't over, as only its tools' end says
    /// that, but it is asked again only when the agent's report names it again.
    var left = false

    /// What the row says of it.
    struct Words: Codable, Sendable {
        var summary: String?, choices: [String]?, notes: [String]?, questions: [SessionQuestion]?
        var allows: String?, whole: String?

        func put(on row: inout Session) {
            guard let summary, !summary.isEmpty else { return }
            row.summary = summary
            (row.choices, row.choiceNotes, row.choiceKeys, row.choiceAt) = (choices, notes, nil, nil)
            (row.questions, row.allowsForSession, row.asksWhole) = (questions, allows, whole)
        }
    }

    /// What the agent's report calls the dialog on its screen, and whose report that is.
    struct Named: Codable, Sendable {
        let by: String, words: String
        /// That dialog has its answer, or the report says that none is there.
        var isOver = false
    }
}

extension LiveSession.Kept {
    /// Whose questions are open, and how many: subagents by id, "" for the main thread.
    var asking: [String: Int] { open.reduce(into: [:]) { $0[$1.by, default: 0] += 1 } }
}

extension LiveSession.State {
    /// Whether the agent's menu says which question it is for (`AgentMenu.read(_:told:)`).
    var menusName: Bool { agent.hooks?.menuFollows == true }
    /// Whether its report does. What Kelp's own script in an agent tells is the one dialog on its screen, with no name.
    private var reportsName: Bool { agent.hooks?.tellsOneDialog == false && !menusName }

    /// The open question that the row asks. nil for one that only the agent's menu names.
    var front: OpenAsk? { kept.open.first { $0.id == kept.front } }
    /// Whether the row asks one of the open questions.
    var asksOne: Bool { menusName ? !kept.open.isEmpty : front != nil }
    /// Those not asked yet, or asked now.
    private var due: [OpenAsk] { kept.open.filter { !$0.left } }
    var asksSeveral: Bool { due.count > 1 || kept.hostAsks.count > 1 }

    /// Whether the row says what its chat waits for, and not only that it waits.
    var saysWhatItAsks: Bool {
        guard record.status == .waiting else { return false }
        return record.asksInWords || kept.hostAsks.count > 1
            || front?.says.summary != nil || unseen?.told?.question != nil
    }

    /// Whether the dialog on the screen is for `ask`, by the agent's report. nil: it doesn't say, or none is there.
    private func isNamed(_ ask: OpenAsk) -> Bool? {
        kept.named.flatMap { $0.isOver ? nil : ask.told?.isNamed(by: $0.words) }
    }

    /// Whether the agent's report says that the dialog on its screen is for the question on the row, and for no other
    /// that is open. Then its menu's own answers are there: one kept for the project, the mode a plan goes on in.
    var isNamedAlone: Bool {
        guard reportsName, let front, isNamed(front) == true else { return false }
        return kept.open.filter { isNamed($0) == true }.count == 1
    }
    /// Whether a key answers the question on the row and no other. Of an agent whose report named none so far, one that
    /// is alone.
    var takesKeys: Bool {
        guard reportsName else { return kept.hostAsks.count < 2 }
        guard front != nil else { return kept.open.isEmpty }
        return kept.named == nil ? kept.open.count == 1 : isNamedAlone
    }
    /// Takes the agent's own answers off the row once its report no longer names the question alone. Kelp's are back,
    /// which its hook takes.
    mutating func dropsOwnAnswers() {
        guard let front, dialog.menu != nil, !isNamedAlone else { return }
        dialogOver()
        front.says.put(on: &record)
        stopKeys()
    }

    /// Takes a hook that asks something, and returns whether the row's words are settled by it. Of an agent whose menu
    /// says what it asks they come with that.
    mutating func takes(_ ask: OpenAsk?) -> Bool {
        if let at = ask?.at, kept.open.contains(where: { $0.at == at }) { return true }   // sent again
        guard !menusName else {
            guard let ask else { return false }
            let isAsked = ask.by.isEmpty || agent.hooks?.noticesDialogs == false
            if isAsked { kept.open.append(ask) } else { noticesDue.append(ask) }
            return !isAsked
        }
        // The dialog that is open, told once more six seconds on (`permission_prompt`), maybe after its answer. Where
        // the report names the dialogs it said so itself.
        guard let ask else { return kept.named != nil || !due.isEmpty || dialog.goal != nil || steering != nil }
        if detector.status != .waiting, !isAtWork(ask.by) { kept.holding = false }
        opens(ask)
        return true
    }

    private mutating func opens(_ ask: OpenAsk) {
        if !reportsName { kept.open = [] }   // the one dialog on its screen, maybe told again
        // A form's tool tells it as it starts, and its permission's hook again.
        if ask.isForm, let index = kept.open.firstIndex(where: { $0.isForm && $0.by == ask.by }) {
            var again = ask
            again.id = kept.open[index].id
            kept.open[index] = again
            if again.id == kept.front { again.says.put(on: &record) }
        } else {
            kept.open.append(ask)
        }
        awaitName()
        askNext()
    }

    /// Asks on the row what is on the agent's screen: the question that its report names, or the only one it may be
    /// about; else the one the row asks already. A moment after another was over it is the next in line: the report
    /// names that one by then, and what only came first would flash by. An agent in the background is never named: what
    /// it asks has no dialog as long as its hook waits. Nothing takes the place of a dialog that no hook told of, as
    /// long as that stands there.
    mutating func askNext() {
        guard !menusName else { return }
        let stands = kept.named?.isOver == false
        let named = kept.open.filter { isNamed($0) == true }
        let unsaid = stands ? due.filter { isNamed($0) == nil } : []
        let isFree =
            !reportsName
            || Date() >= namesNextBy && !(stands && kept.reportAsked != nil) && !dialog.isClosing && steering == nil
        let next =
            named.first { !$0.left } ?? named.last ?? (unsaid.count == 1 ? unsaid[0] : nil) ?? front
            ?? (isFree ? due.first : nil)
        guard let next, next.id != kept.front, let index = kept.open.firstIndex(where: { $0.id == next.id }) else {
            return
        }
        dialogOver()   // what was read of the one before
        reportTold()
        kept.open[index].left = false
        (kept.front, approval) = (next.id, nil)
        stopKeys()
        next.says.put(on: &record)
        detector.hook(.waiting)
    }

    /// `ask` has its answer, or is over some other way. `lasts`: the answer may be the one to more of the same agent's,
    /// which then asks only what it isn't.
    mutating func over(_ ask: OpenAsk, lasts: Bool = false) {
        if ask.id == kept.front { dialogAnswered() }
        if isNamed(ask) != false { nameOver() }
        kept.open.removeAll { $0.id == ask.id }
        if lasts, kept.named != nil {
            for index in kept.open.indices where kept.open[index].by == ask.by { kept.open[index].left = true }
        }
        goOn()
    }

    /// The question on the row has the answer given in Kelp, through its hook or its menu. `stops`: that was a No which
    /// ends the turn, so all else that was asked in it is over.
    mutating func answeredInKelp(lasts: Bool, stops: Bool = false) {
        detector.input()
        record.unread = false
        detector.override(.working, because: "an answer from Kelp")
        if let front { over(front, lasts: lasts) }
        if stops {
            _ = over(allOf: [""])
            interruptArmed = (Date(), "")   // no hook says that the turn is over: its report does
        }
        _ = sync()
    }

    /// Everything these asked is over: their tools ran, their turn ended. Returns whether they had asked anything.
    mutating func over(allOf these: [String]) -> Bool {
        let theirs = kept.open.filter { these.contains($0.by) }
        if theirs.contains(where: { $0.id == kept.front }) { dialogAnswered() }
        if theirs.contains(where: { isNamed($0) == true }) { nameOver() }
        kept.open.removeAll { these.contains($0.by) }
        goOn()
        return !theirs.isEmpty
    }

    /// The agent's own question has all its answers.
    mutating func formOver() {
        kept.questionOpen = false
        kept.toldAsks.removeAll(where: \.isForm)
        if front?.isForm == true { nameOver() }
        kept.open.removeAll(where: \.isForm)
        goOn()
    }

    private mutating func goOn() {
        guard front == nil, !menusName else { return }
        kept.front = nil
        askNext()
    }

    /// The question on the row went from the screen, whoever answered it.
    private mutating func leaves(_ why: String) {
        guard let index = kept.open.firstIndex(where: { $0.id == kept.front }) else { return }
        kept.open[index].left = true
        kept.front = nil
        dialogAnswered()
        detector.override(.working, because: why)
    }

    /// A prompt went in: nothing the agent asked itself is on its screen any more.
    mutating func leavesItsOwn() {
        guard !menusName else { return }
        for index in kept.open.indices where !isAtWork(kept.open[index].by) { kept.open[index].left = true }
        if front?.left == true { kept.front = nil }
        nameOver()
    }

    /// Takes the words of `who`'s report for the dialog that came on the screen. What was there before is gone then,
    /// and keys on their way to it stop. Returns false for the dialog that is there already, also on the way to its
    /// answer, and nil without words for it.
    mutating func names(_ words: String?, by who: String) -> Bool? {
        guard reportsName, let words, !words.isEmpty else { return nil }
        if let named = kept.named, named.words == words, named.by == who, !named.isOver || dialog.goal != nil {
            return false
        }
        if kept.named?.isOver == false, let front, isNamed(front) != false, front.told?.isNamed(by: words) != true {
            leaves("its report names another")
        }
        kept.named = .init(by: who, words: words)
        if front.flatMap(isNamed) != true {
            stopKeys()
            tellsAnother()
        }
        awaitName()
        askNext()
        return true
    }

    /// `who`'s report says that no dialog is on its screen. Once it works, the one that was there has its answer.
    mutating func namesNone(by who: String, isWorking: Bool) {
        guard let named = kept.named, named.by == who, !named.isOver else { return }
        if isWorking, isShown { leaves("its report says that was answered") }
        nameOver()
        stopKeys()
    }

    /// What `who` reported in words of no question is over. Most likely it was the only one due, which the report
    /// names again if not.
    mutating func leavesUnnamed(by who: String) {
        let own = kept.open.indices.filter { !kept.open[$0].left && kept.open[$0].by == who }
        if front == nil, own.count == 1 { kept.open[own[0]].left = true }
    }

    /// Whether the question on the row is what is on the screen, as far as the report says: it may be in words that
    /// Kelp doesn't know, while no other is open.
    private var isShown: Bool { front.map { isNamed($0) != false || due.count == 1 } == true }

    private mutating func nameOver() {
        kept.named?.isOver = true
        awaitName()
    }
    /// The report of an agent that reports what it does names the next one within milliseconds, if it names any.
    mutating func awaitName() {
        if kept.named != nil || kept.ownTurn != nil { namesNextBy = Date().addingTimeInterval(1) }
    }
    /// An answer on its way was for the dialog before: its keys stop, and a click on the card comes too late.
    private mutating func stopKeys() { menuID = UUID() }

    /// Counts a question as answered by a key, and returns whether nothing is asked now. Several are shown one after
    /// another, and one still on the screen must not read as work.
    mutating func answeredOne() -> Bool {
        if kept.hostAsks.count > 1 { return false }   // nobody says which of them that was
        kept.hostAsks = []
        if menusName {
            var index: Int?
            if let menu = dialog.menu ?? dialog.goal?.of ?? dialog.answered?.menu {
                index = kept.open.firstIndex { $0.told?.question == menu.question && $0.told?.whole == menu.command }
            } else {
                index = kept.open.firstIndex { $0.by.isEmpty }   // no key is for an agent's that isn't there (`unseen`)
            }
            let ask = index.map { kept.open.remove(at: $0) }?.told
            if let ask, !ask.isForm, let told = kept.toldAsks.firstIndex(of: ask) { kept.toldAsks.remove(at: told) }
        } else if let front, !front.isForm {
            // A key goes to the dialog on the screen, whatever the row asks.
            if !reportsName || kept.named == nil || isNamed(front) == true {
                over(front)
            } else if isShown {
                leaves("an answer typed in the terminal")
                nameOver()
            }
        } else if front == nil, kept.named == nil, let index = kept.open.firstIndex(where: { !$0.isForm }) {
            kept.open.remove(at: index)   // it went without an answer, and nobody says whether it is still there
        }
        return !asksOne && !kept.questionOpen
    }
}
