import Core
import DesignKit
import KelpKit
import SwiftUI

/// What everything on the page reads and does.
@MainActor
struct Stage {
    let app: AppModel, model: OverviewModel, place: OverviewPlace, answers: OverviewAnswers
    let desk: OverviewDesk, costs: OverviewCosts?
    let wide: Bool

    /// The agent that manages the goals, by its name.
    var manager: String { app.catalog.name(managerAgent) }
    var managerAgent: String { app.workbench.overviewChat?.agent ?? app.settings[SettingKeys.overviewAgent] }
    /// Shows the chat with the manager.
    var openManager: (() -> Void)? {
        app.workbench.overviewChat.map { chat in { [app] in app.workbench.focus(session: chat.id) } }
    }
    /// The project of `tree`, or how many it is in.
    func project(_ tree: TaskTree) -> String {
        let all = tree.projects
        return all.count == 1 ? app.repo(all[0])?.name ?? "" : String(localized: "\(all.count) projects")
    }

    /// What `tree` has cost so far, where the API is paid for it.
    func dollars(_ tree: TaskTree) -> Double {
        tree.tasks.compactMap { app.chat(of: $0)?.id }.reduce(0) { $0 + (costs?.dollars(of: $1) ?? 0) }
    }

    /// Leaves what stands in the list's place.
    var back: () -> Void { { [place] in place.back() } }
    /// Leaves a question for later, unless it came up only now.
    func putOff(_ need: OverviewNeed) { if answers.stands() { place.putOff(need) } }
    /// Whether a question waits that is neither put off nor answered.
    var hasQuestion: Bool { place.stop(in: desk.needs, done: answers.sent) != nil }

    /// Takes what is typed for a goal out of its field as it goes on its way, so that it can't be sent twice.
    func take(_ tree: TaskTree) -> Said {
        defer { place.drafts[tree.id]?.said = Said() }
        return place.drafts[tree.id]?.said ?? Said()
    }
    /// Puts words that didn't arrive back into the field, before what was typed there since.
    func giveBack(_ said: Said, _ tree: TaskTree) {
        place.drafts[tree.id, default: .init()].said.putBack(said)
    }
    /// Gives a goal's agent the user's words. True once it has them.
    func say(_ said: Said, about tree: TaskTree) async -> Bool {
        if await app.call(TreeSay(id: tree.id, words: said.words, files: said.given)) != nil { return true }
        giveBack(said, tree)
        return false
    }
}

extension OverviewPlace {
    /// What was begun for the goal `id`, to read and to change.
    func draft(_ id: String) -> Binding<Draft> {
        Binding {
            self.drafts[id] ?? Draft()
        } set: {
            self.drafts[id] = $0
        }
    }
}

/// A goal that waits for the user: its first plan, what changed in it, a question of its agent's, or a task that is
/// stuck. One OK covers all of it, but for the tasks clicked out.
struct GoalAsks: View {
    let stage: Stage, need: OverviewNeed, tree: TaskTree, ask: TaskTree.Ask
    private var draft: Binding<OverviewPlace.Draft> { stage.place.draft(tree.id) }
    private var tasks: [TreeTask] { tree.tasks.filter { $0.state != .dropped } }

    var body: some View {
        if let only { answering(only) } else { whole }
    }

    /// The one thing the manager asks, where there is nothing else to say OK to.
    private var only: TreeQuestion? { ask == .answer ? tree.onlyQuestion : nil }
    private func answering(_ question: TreeQuestion) -> some View {
        let about = tree.about(question), send = { answer(question) }
        let project = about.map { stage.app.repo(tree.project(of: $0))?.name ?? "" } ?? stage.project(tree)
        return NeedCard(
            app: stage.app, agent: stage.managerAgent, title: about?.title ?? tree.name, words: project,
            notNow: { stage.putOff(need) }
        ) {
            StageWords(words: question.shown)
            if !question.choices.isEmpty {
                StageChoices(
                    choices: question.choices, picked: draft.wrappedValue.picked[question.id], wide: stage.wide,
                    words: question.shown(_:)
                ) { draft.wrappedValue.picked[question.id] = $0 }
            }
        } foot: {
            StageField(hint: String(localized: "Your answer"), said: draft.said, send: send)
            MainButton(String(localized: "Send"), act: send).disabled(
                stage.answers.sent(need) || reply(question) == nil)
        }
    }
    /// What is typed, or what is picked.
    private func reply(_ question: TreeQuestion) -> Said? {
        let begun = draft.wrappedValue
        return begun.said.isBlank ? begun.picked[question.id].map { Said(words: $0) } : begun.said
    }
    private func answer(_ question: TreeQuestion) {
        let (stage, tree, app) = (stage, tree, stage.app)
        guard let reply = reply(question) else { return }
        let began = stage.answers.act(need, app: app) {
            let said = stage.take(tree)
            let answer = TreeAnswer(id: tree.id, question: question.id, words: reply.words, files: reply.given)
            if await app.call(answer) != nil { return true }
            stage.giveBack(said, tree)
            return false
        }
        if began { stage.place.went() }
    }

    private var whole: some View {
        NeedCard(
            app: stage.app, agent: stage.managerAgent, title: tree.name, words: head, chat: stage.openManager,
            notNow: { stage.putOff(need) }
        ) {
            if let words { StageWords(words: words) }
            if !tasks.isEmpty {
                TreeDrawing(tasks: tasks, app: stage.app, wide: stage.wide, look: look, click: click, hint: hint)
            }
            ForEach(tree.openQuestions) { question in
                GoalQuestion(
                    question: question, tree: tree, wide: stage.wide, picked: draft.picked[question.id],
                    send: onlyAnswers ? goOn : {})   // where there are tasks too, ↩ here would start them
            }
        } foot: {
            StageField(
                hint: String(localized: "Anything to add?"), said: draft.said, send: canGoOn ? goOn : planAgain)
            if canGoOn {
                OtherButton(String(localized: "Plan Again"), act: planAgain)
                MainButton(onlyAnswers ? String(localized: "Answer") : String(localized: "Start"), act: goOn)
                    .disabled(stage.answers.sent(need) || !isReady)
            } else {
                MainButton(String(localized: "Plan Again"), act: planAgain).disabled(stage.answers.sent(need))
            }
        }
    }

    private var head: String {
        let project = stage.project(tree), manager = stage.manager
        return switch ask {
        case .plan: String(localized: "\(project), planned by \(manager), the manager")
        case .changed: String(localized: "\(project), changed by \(manager), the manager")
        case .answer: String(localized: "\(project), \(manager) asks")
        case .stuck: String(localized: "\(project), stuck")
        }
    }
    private var words: String? {
        switch ask {
        // With no task made, what its agent said instead is all there is to go by.
        case .plan where tasks.isEmpty: stage.app.workbench.overviewChat?.summary
        case .plan: tree.title == nil ? nil : String(localized: "You wrote: “\(tree.words)”")
        case .changed: tree.told
        case .answer, .stuck: GoalWork.words(tree, dollars: stage.dollars(tree))
        }
    }
    private func hint(_ inColumns: Bool) -> String {
        switch ask {
        case .plan: Self.hint(tasks, inColumns: inColumns)
        case .changed(let count):
            String(localized: "Your OK is only for the \(count) orange ones. Click one to leave it out.")
        case .answer, .stuck: String(localized: "Click a task to open its chat.")
        }
    }
    /// How the tasks will go, by the columns they stand in. Listed one under another they don't show that.
    static func hint(_ tasks: [TreeTask], inColumns: Bool = true) -> String {
        let places = TreePlaces(tasks), first = tasks.filter { places.of[$0.id]?.column == 0 }
        let out = String(localized: "Click a task to leave it out.")
        guard inColumns else { return out }
        guard places.rows > 1 else {
            return String(localized: "They start one after another.") + " " + out
        }
        guard first.count == 1, let one = first.first else {
            return String(localized: "Those side by side start at the same time.") + " " + out
        }
        return String(localized: "“\(one.title)” starts at once, then those side by side at the same time.") + " " + out
    }

    /// Whether this is an OK or an answer. A stuck task, and a goal with neither tasks nor questions, need words
    /// instead.
    private var canGoOn: Bool {
        if case .stuck = ask { return false }
        return !tasks.isEmpty || !tree.openQuestions.isEmpty
    }
    /// Whether there are only questions to answer, and no task to say OK to.
    private var onlyAnswers: Bool { ask == .answer || tasks.isEmpty }
    /// Whether something is left to start, or an answer is picked.
    private var isReady: Bool {
        if onlyAnswers { return !Self.answers(tree, draft.wrappedValue).isEmpty }
        return tasks.contains { !draft.wrappedValue.out.contains($0.id) }
    }

    private func isOpen(_ task: TreeTask) -> Bool { task.state == .planned && !task.allowed }
    private func look(_ task: TreeTask) -> TreeDrawing.Look {
        guard isOpen(task) else { return .init(task, in: tree, chat: stage.app.chat(of: task)) }
        let asks = ask != .plan || tree.question(holding: task) != nil
        return .init(
            words: task.done, edge: asks ? .needsYou : Color(nsColor: .tertiaryLabelColor),
            isOut: draft.wrappedValue.out.contains(task.id))
    }
    private func click(_ task: TreeTask) -> (() -> Void)? {
        guard isOpen(task) else { return GoalWork.open(task, stage.app) }
        return { draft.wrappedValue.out.formSymmetricDifference([task.id]) }
    }

    /// The OK for `tree` as it was read, without the tasks clicked out and with the answers picked.
    static func ok(_ tree: TaskTree, _ draft: OverviewPlace.Draft) -> TreeAllow {
        let out = tree.tasks.filter { $0.state == .planned && !$0.allowed && draft.out.contains($0.id) }.map(\.id)
        return TreeAllow(id: tree.id, revision: tree.revision, without: out, answers: answers(tree, draft))
    }
    /// The answers picked or typed, by the questions' numbers.
    static func answers(_ tree: TaskTree, _ draft: OverviewPlace.Draft) -> [Int: String] {
        tree.openQuestions.reduce(into: [:]) { all, question in
            let words = draft.picked[question.id]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !words.isEmpty { all[question.id] = words }
        }
    }

    /// Gives the OK or the answers, then the words typed. Words alone, where answers are asked for, are one too.
    private func goOn() {
        guard isReady else {
            if onlyAnswers, !draft.wrappedValue.said.isBlank { planAgain() }
            return
        }
        let (stage, app, tree) = (stage, stage.app, tree)
        let ok = Self.ok(tree, draft.wrappedValue), first = ask == .plan, answers = onlyAnswers
        let began = stage.answers.act(need, app: app) {
            let said = stage.take(tree)
            var given = true
            if answers {
                for (question, words) in (ok.answers ?? [:]).sorted(by: { $0.key < $1.key }) where given {
                    given = await app.call(TreeAnswer(id: tree.id, question: question, words: words)) != nil
                }
            } else {
                given = await app.call(ok) != nil
            }
            guard given else {
                stage.giveBack(said, tree)
                stage.place.leave([tree.id])   // it changed meanwhile: the new plan is open in the list
                return false
            }
            stage.place.drafts[tree.id]?.out = []
            stage.place.drafts[tree.id]?.picked = [:]
            // Words that can't be given now are back in the goal's field, and the OK stands.
            if !said.isBlank { _ = await stage.say(said, about: tree) }
            return true
        }
        guard began else { return }
        // A first plan can be seen to start on its goal's page. After anything else the next question comes up.
        if first { stage.place.show(.goal(tree.id)) } else { stage.place.went() }
    }

    private func planAgain() {
        let (stage, tree) = (stage, tree)
        let began = stage.answers.act(need, app: stage.app) {
            guard await stage.say(stage.take(tree), about: tree) else {
                stage.place.leave([tree.id])
                return false
            }
            return true
        }
        if began { stage.place.show(.goal(tree.id)) }
    }
}

/// Something only the user knows, with the answers to choose from, or a line to type one in.
private struct GoalQuestion: View {
    let question: TreeQuestion, tree: TaskTree, wide: Bool
    @Binding var picked: String?
    let send: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                Text(verbatim: question.shown).font(.ui(TextSize.body, weight: .semibold))
                Text(verbatim: Self.waits(question, tree)).font(.ui(TextSize.row)).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            if question.choices.isEmpty {
                StageField(
                    hint: String(localized: "Your answer"),
                    words: Binding {
                        picked ?? ""
                    } set: {
                        picked = $0
                    }, send: send)
            } else {
                StageChoices(choices: question.choices, picked: picked, wide: wide, words: question.shown(_:)) {
                    picked = picked == $0 ? nil : $0
                }
            }
        }
        .padding(Metrics.inset).frame(maxWidth: .infinity, alignment: .leading)
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.radiusLG, style: .continuous)
                .strokeBorder(Color.needsYou, lineWidth: Metrics.hairline).allowsHitTesting(false)
        }
    }

    /// What stands still without an answer.
    static func waits(_ question: TreeQuestion, _ tree: TaskTree) -> String {
        let held = question.holds.compactMap { tree[$0] }.filter { !$0.state.isOver }
        let only = question.connects == nil ? String(localized: "Only you know this.") : ""
        guard let first = held.first else { return only }
        return (only.isEmpty ? "" : only + " ")
            + (held.count == 1
                ? String(localized: "Without an answer, “\(first.title)” waits, the rest goes on.")
                : String(localized: "Without an answer, \(held.count) tasks wait, the rest goes on."))
    }
}

/// Kelp's own question, whether to connect to a server, reads in the user's language. The manager writes the others.
extension TreeQuestion {
    var shown: String { connects.map { String(localized: "Connect to \($0)?") } ?? text }
    func shown(_ choice: String) -> String {
        guard connects != nil else { return choice }
        return choice == TaskTree.connect ? String(localized: "Connect") : String(localized: "Not Now")
    }
}

extension TaskTree {
    /// What its manager asks, where that is one thing that words answer, or its tasks build on nothing.
    var onlyQuestion: TreeQuestion? {
        guard openQuestions.count == 1, let one = openQuestions.first, one.choices.isEmpty || isList else { return nil }
        return one
    }
    /// The task a question is about. Nil when that is several, or the whole.
    func about(_ question: TreeQuestion) -> TreeTask? {
        question.holds.count == 1 ? question.holds.first.flatMap { self[$0] } : nil
    }
}
