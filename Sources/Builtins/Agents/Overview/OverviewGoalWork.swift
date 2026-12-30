import Core
import DesignKit
import KelpKit
import SwiftUI

/// A goal that needs nothing now: still being planned, at work, or finished.
struct GoalWork: View {
    let stage: Stage, tree: TaskTree
    private var app: AppModel { stage.app }
    private var words: Binding<String> { stage.place.draft(tree.id).words }

    var body: some View {
        if tree.state == .done {
            finished
        } else if tree.state == .later {
            kept
        } else if tree.tasks.isEmpty || tree.state == .draft {
            planning
        } else {
            atWork
        }
    }

    private func head(_ words: String) -> StageHead {
        StageHead(app: app, agent: stage.managerAgent, words: words, chat: stage.openManager, back: stage.back)
    }

    // MARK: Being planned

    private var planning: some View {
        // Whole while the user writes something here, the plan is the next question and waits for them.
        let isWhole = own != nil, project = stage.project(tree)
        return StageFrame(below: stage.below) {
            head(
                isWhole
                    ? String(localized: "\(project), planned by \(stage.manager), the manager")
                    : String(localized: "\(project), \(stage.manager) is planning it"))
        } content: {
            StageTitle(words: tree.name)
            if !isWhole {
                StageWords(
                    words: String(
                        localized: """
                            \(stage.manager) reads the project and splits it into tasks. Nothing starts before your OK.
                            """))
                PlannedBoxes()
            }
        } foot: {
            StageField(
                hint: String(localized: "Anything to add?"), words: words, send: send,
                typing: { [place = stage.place] in place.isTyping = $0 })
            OtherButton(String(localized: "Stop")) { [app = stage.app, answers = stage.answers, tree] in
                guard answers.stands() else { return }   // it came up under a click on Plan Again
                Task { await app.call(TreeTurn(id: tree.id, state: .stopped)) }
            }
            if isWhole { next }
        }
    }

    // MARK: Kept for later

    private var kept: some View {
        StageFrame(below: stage.below) {
            head(String(localized: "Later"))
        } content: {
            NewTasks(app: app, tree: tree) { [place = stage.place] in place.back() }
        } foot: {
        }
    }

    // MARK: At work

    private var atWork: some View {
        StageFrame(below: stage.below) {
            head(String(localized: "\(stage.project(tree)), \(stage.manager) manages it"))
        } content: {
            StageTitle(words: tree.name)
            StageWords(words: Self.words(tree, dollars: stage.dollars(tree)))
            TreeDrawing(
                tasks: tree.tasks.filter { $0.state != .dropped }, app: app, wide: stage.wide,
                look: { .init($0, in: tree, chat: app.chat(of: $0), lines: stage.desk.lines) },
                click: { Self.open($0, app) },
                hint: { _ in String(localized: "Click a task to open its chat.") })
        } foot: {
            StageField(hint: String(localized: "Add something, or change it"), words: words, send: send)
            Button("Send", action: send).controlSize(.large).fixedSize().disabled(isBlank)
            next
        }
    }

    /// "1 of 5 merged, 2 at work, $1.90 so far."
    static func words(_ tree: TaskTree, dollars: Double) -> String {
        let tasks = tree.tasks.filter { $0.state != .dropped }
        let merged = tasks.count { $0.state == .merged }, works = tasks.count(where: \.isAtWork)
        let parts =
            [String(localized: "\(merged) of \(tasks.count) merged")]
            + (works > 0 ? [String(localized: "\(works) at work")] : [])
            + (dollars > 0 ? [String(localized: "\(OverviewSpent.money(dollars)) so far")] : [])
        let line = parts.joined(separator: ", ") + "."
        return tree.state == .paused ? String(localized: "Paused.") + " " + line : line
    }

    /// Opens a task's chat, where it has one.
    static func open(_ task: TreeTask, _ app: AppModel) -> (() -> Void)? {
        app.chat(of: task).map { chat in { Task { await OverviewDesk.open(chat, app) } } }
    }

    // MARK: Finished

    private var finished: some View {
        StageFrame(below: stage.below) {
            head(Self.finished(stage.project(tree), at: tree.changed ?? tree.made, since: stage.model.today))
        } content: {
            StageTitle(words: tree.name)
            if let told = tree.told { StageWords(words: told) }
            let merged = tree.tasks.filter { $0.state == .merged }, dollars = stage.dollars(tree)
            StageWords(
                words: String(localized: "\(merged.count) tasks merged")
                    + (dollars > 0 ? ", \(OverviewSpent.money(dollars))." : "."))
            VStack(alignment: .leading, spacing: 0) {
                ForEach(merged.reversed()) { task in
                    if task.id != merged.last?.id { Divider() }
                    FinishedTask(task: task, open: Self.open(task, app))
                }
            }
        } foot: {
            StageField(
                hint: String(localized: "Something’s missing? It becomes a task"), words: words, send: goOn)
            Button("Send", action: goOn).controlSize(.large).fixedSize().disabled(isBlank)
            next
        }
    }

    /// "tide, finished today", or on which day.
    static func finished(_ project: String, at: Date, since today: Date) -> String {
        guard at < today else { return String(localized: "\(project), finished today") }
        return String(localized: "\(project), finished \(at.formatted(.dateTime.day().month(.wide)))")
    }

    /// The question this goal asks itself, while it isn't answered.
    private var own: OverviewNeed? {
        stage.desk.needs.first { $0.id == tree.id && !stage.answers.sent($0) }
    }
    /// The way to the next question, this goal's own first.
    @ViewBuilder private var next: some View {
        if stage.hasQuestion {
            MainButton(String(localized: "Next Question")) { [stage, own] in
                guard stage.answers.stands() else { return }   // the ↩ that gave the OK, pressed twice
                if let own { stage.place.show(own) } else { stage.place.back() }
            }
        }
    }

    private var isBlank: Bool { words.wrappedValue.allSatisfy(\.isWhitespace) }
    private func send() {
        guard !isBlank else { return }
        Task { [stage, tree, words = stage.take(tree)] in _ = await stage.say(words, about: tree) }
    }
    /// Begins a new goal that goes on from this one, which is over.
    private func goOn() {
        guard !isBlank else { return }
        Task { [stage, tree, words = stage.take(tree)] in
            let new = TreeNew(repoId: tree.repoId, words: words, after: tree.id), app = stage.app
            let steps = stage.place.steps
            guard let goal = await app.call(new) else { return stage.giveBack(words, tree) }
            if stage.place.steps == steps { stage.place.show(.goal(goal.id)) }   // or they went elsewhere meanwhile
        }
    }
}

extension TreeDrawing.Look {
    /// Where a task stands: merged, the manager's or the user's to merge, at work, stuck, or after what it builds on.
    @MainActor init(_ task: TreeTask, in tree: TaskTree, chat: Session?, lines: [MergeLine] = []) {
        let number = task.number.map { ", #\($0)" } ?? ""
        switch task.state {
        case .merged, .dropped: self.init(words: String(localized: "Merged") + number, edge: .textGreen)
        case .merging: self.init(words: task.merging(in: lines) + number, edge: Color(nsColor: .textBlue))
        case .ready: self.init(words: String(localized: "You merge it") + number, edge: .needsYou)
        case .drafted: self.init(words: String(localized: "Its draft is ready for you"), edge: .needsYou)
        case .working where chat.map { [.waiting, .error].contains($0.shownStatus) } == true:
            self.init(words: String(localized: "Needs you") + number, edge: .needsYou)
        case .working: self.init(words: Self.does(chat), edge: Color(nsColor: .textBlue))
        case .stuck:
            self.init(words: String(localized: "Stuck") + (task.note.map { ": " + $0 } ?? ""), edge: .textRed)
        case .planned:
            let after = tree.lacks(task), asks = after.isEmpty && tree.question(holding: task) != nil
            self.init(words: Self.waits(after, asks), edge: asks ? .needsYou : Color(nsColor: .tertiaryLabelColor))
        }
    }

    /// What a task that hasn't started waits for.
    private static func waits(_ after: [TreeTask], _ asks: Bool) -> String {
        guard let first = after.first else {
            return asks ? String(localized: "Waits for your answer") : String(localized: "Starts next")
        }
        return after.count == 1
            ? String(localized: "After “\(first.title)”")
            : String(localized: "After “\(first.title)” and \(after.count - 1) others")
    }

    /// What a chat at work does now, in a few words.
    @MainActor static func does(_ chat: Session?) -> String {
        guard let chat else { return String(localized: "Starting…") }
        return chat.followLine ?? chat.planWords ?? chat.running ?? chat.stepWords ?? String(localized: "Working")
    }
}

/// The empty places of tasks still being thought up.
private struct PlannedBoxes: View {
    private static let height: CGFloat = 56, across: CGFloat = 72, down: CGFloat = 28
    private static let rest: CGFloat = 128   // the room left at the right, where the last step will stand
    var body: some View {
        HStack(alignment: .center, spacing: Self.across) {
            box
            VStack(spacing: TextSize.of(Self.down)) {
                box
                box
                box
            }
            Color.clear.frame(maxWidth: Self.rest, maxHeight: 0)
        }
        .padding(.vertical, Metrics.inset).accessibilityHidden(true)
    }
    private var box: some View {
        RoundedRectangle(cornerRadius: Metrics.radiusLG, style: .continuous)
            .strokeBorder(
                Color(nsColor: .tertiaryLabelColor),
                style: StrokeStyle(lineWidth: Metrics.hairline, dash: Metrics.chartDash)
            )
            .frame(maxWidth: .infinity).frame(height: TextSize.of(Self.height))
    }
}

/// A merged task of a goal that is over: what can be seen now, and its pull request's number.
private struct FinishedTask: View {
    let task: TreeTask, open: (() -> Void)?
    var body: some View {
        Button {
            open?()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.textGreen).font(.ui(TextSize.body))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Metrics.lineGap) {
                    Text(verbatim: task.title).font(.ui(TextSize.body))
                    Text(verbatim: task.done).font(.ui(TextSize.row)).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Metrics.gapWide)
                if let number = task.number {
                    Text(verbatim: "#\(number)").font(.ui(TextSize.row).monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, Metrics.gapWide).contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PointerButtonStyle(flush: true)).allowsHitTesting(open != nil)
    }
}

/// Stop… in the menu of a goal's row, wherever that stands.
struct StopGoal: View {
    let tree: TaskTree, app: AppModel
    var body: some View {
        Button(String(localized: "Stop…")) { [tree, app] in
            Task {
                guard
                    await confirm(
                        String(localized: "Stop “\(tree.name)”?"),
                        detail: String(localized: "No more of its tasks start. The chats at work go on."),
                        action: String(localized: "Stop"), destructive: true)
                else { return }
                await app.call(TreeTurn(id: tree.id, state: .stopped))
            }
        }
    }
}
