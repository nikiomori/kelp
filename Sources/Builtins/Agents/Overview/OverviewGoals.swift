import Core
import DesignKit
import KelpKit
import SwiftUI

/// What everything on the page reads and does.
@MainActor
struct Stage {
    let app: AppModel, model: OverviewModel, place: OverviewPlace
    let desk: OverviewDesk, costs: OverviewCosts?
    /// Whether the conversation has room for things side by side, and whether the list stands beside it.
    let wide: Bool, beside: Bool
    var answers: OverviewAnswers { place.answers }

    var managerAgent: String { app.workbench.overviewChat?.agent ?? app.settings[SettingKeys.overviewAgent] }
    /// The project of `tree`, or how many it is in.
    func project(_ tree: TaskTree) -> String {
        let all = tree.projects
        return all.count == 1 ? app.repo(all[0])?.name ?? "" : String(localized: "\(all.count) projects")
    }

    /// What `tree` has cost so far, where the API is paid for it.
    func dollars(_ tree: TaskTree) -> Double {
        tree.tasks.compactMap { app.chat(of: $0)?.id }.reduce(0) { $0 + (costs?.dollars(of: $1) ?? 0) }
    }

    /// Goes back to what comes up by itself, or to the list.
    var back: () -> Void { { [place] in place.back() } }

    /// Whether `page` stands beside the list. In a narrow window the list is alone.
    func isOpen(_ page: OverviewPlace.Page) -> Bool { beside && place.open == page }

    /// What waits for the user on `page`, the newest last.
    func asks(on page: OverviewPlace.Page) -> [OverviewNeed] {
        desk.needs.filter { !place.isPast($0) && OverviewPlace.Page($0, app) == page }
    }

    /// Leaves a question for later, unless it came up only now. A green pull request that no goal waits for is asked
    /// about once.
    func putOff(_ need: OverviewNeed) {
        guard answers.stands() else { return }
        if case .chat(let chat) = need, ChatToMerge.asksOnce(chat, app) {
            answers.act(need, app: app) { await app.call(SessionFollow(id: chat.id, on: false)) != nil }
        }
        place.putOff(need)
    }
    /// Does what the user chose about `need`, and keeps its conversation there.
    @discardableResult
    func answer(_ need: OverviewNeed, _ work: @escaping @MainActor () async -> Bool) -> Bool {
        guard answers.act(need, app: app, work) else { return false }
        place.stay()
        place.went()
        return true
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

/// What the manager asks about a goal: its first plan, what changed in it, something only the user knows, or a task
/// that is stuck. One OK covers all of it, but for the tasks clicked out. Words go to the manager from the field.
struct GoalAsks: View {
    let stage: Stage, need: OverviewNeed, tree: TaskTree, ask: TaskTree.Ask
    private var app: AppModel { stage.app }
    private var draft: Binding<OverviewPlace.Draft> { stage.place.draft(tree.id) }
    private var tasks: [TreeTask] { tree.tasks.filter { $0.state != .dropped } }

    var body: some View {
        if let only {
            answering(only)
        } else {
            if isOK {
                TaskOrder(tasks: tasks, app: app, look: look, click: click).padding(.vertical, Metrics.inset)
                    .padding(.horizontal, Metrics.gapTight).groupCard()
            }
            ForEach(tree.openQuestions) { question in
                GoalQuestion(
                    question: question, tree: tree, wide: stage.wide, picked: draft.picked[question.id],
                    send: isOK ? {} : answer)   // where there are tasks too, ↩ here would start them
            }
            AskButtons {
                if isOK {
                    MainButton(String(localized: "Start"), act: start).disabled(!isReady)
                    OtherButton(String(localized: "Not Needed"), act: drop)
                } else if ask == .answer || !tree.openQuestions.isEmpty {
                    MainButton(String(localized: "Answer"), act: answer).disabled(!isReady)
                } else {
                    MainButton(String(localized: "Plan Again"), act: planAgain)
                }
            }
        }
    }

    /// The one thing the manager asks, where there is nothing else to say OK to. With no answers to pick from, it is
    /// typed.
    private var only: TreeQuestion? { ask == .answer ? tree.onlyQuestion : nil }
    @ViewBuilder private func answering(_ question: TreeQuestion) -> some View {
        StageWords(words: question.shown)
        if !question.choices.isEmpty {
            StageChoices(
                choices: question.choices, picked: draft.wrappedValue.picked[question.id], wide: stage.wide,
                words: question.shown(_:)
            ) { draft.wrappedValue.picked[question.id] = $0 }
            AskButtons { MainButton(String(localized: "Send"), act: answer).disabled(!isReady) }
        }
    }

    /// Whether there are tasks to say OK to.
    private var isOK: Bool {
        switch ask {
        case .plan, .changed: !tasks.isEmpty
        case .answer, .stuck: false
        }
    }
    /// Whether something is left to start, or an answer is picked.
    private var isReady: Bool {
        isOK
            ? tasks.contains { !draft.wrappedValue.out.contains($0.id) }
            : !Self.answers(tree, draft.wrappedValue).isEmpty
    }

    private func isOpen(_ task: TreeTask) -> Bool { task.state == .planned && !task.allowed }
    private func look(_ task: TreeTask) -> TaskLook {
        let isOut = draft.wrappedValue.out.contains(task.id)
        guard isOpen(task) else { return TaskLook(task, in: tree, stage) }
        return ask == .plan
            ? .ahead(task, in: tasks, isOut: isOut) : TaskLook(.asks, String(localized: "New"), isOut: isOut)
    }
    private func click(_ task: TreeTask) {
        guard isOpen(task) else { return stage.place.show(.task(tree.id, task.id)) }
        draft.wrappedValue.out.formSymmetricDifference([task.id])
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

    // MARK: The answers

    private func start() {
        guard isReady else { return }
        let ok = Self.ok(tree, draft.wrappedValue)
        give { await app.call(ok) != nil }
    }
    /// Takes the tasks out that wait for the OK. With a first plan the goal goes.
    private func drop() {
        let ok = TreeAllow(id: tree.id, revision: tree.revision, without: tasks.filter(isOpen).map(\.id))
        give {
            ask == .plan
                ? await app.call(TreeTurn(id: tree.id, state: .stopped)) != nil : await app.call(ok) != nil
        }
    }
    private func answer() {
        let answers = Self.answers(tree, draft.wrappedValue)
        guard !answers.isEmpty else { return }
        give {
            for (question, words) in answers.sorted(by: { $0.key < $1.key }) {
                guard await app.call(TreeAnswer(id: tree.id, question: question, words: words)) != nil else {
                    return false
                }
            }
            return true
        }
    }
    private func planAgain() { give { await app.call(TreeSay(id: tree.id, words: "")) != nil } }

    private func give(_ work: @escaping @MainActor () async -> Bool) {
        let (place, id) = (stage.place, tree.id)
        stage.answer(need) {
            guard await work() else { return false }
            place.drafts[id]?.out = []
            place.drafts[id]?.picked = [:]
            return true
        }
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
