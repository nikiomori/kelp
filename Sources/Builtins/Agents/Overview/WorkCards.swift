import Core
import DesignKit
import KelpKit
import SwiftUI

/// A card of the work: whose it is, its name and for how long, what goes on there now, the page it is at, and under
/// that what there is of its steps or answers. A click anywhere on it opens its conversation.
private struct WorkCard<Foot: View>: View {
    let stage: Stage, agent: String?, name: String
    var time = ""
    let words: String, color: Color
    /// The agent's last words, where it says nothing of its steps.
    var said: String?
    var picture: String?, chat: String?
    var isOpen = false
    let act: () -> Void
    @ViewBuilder let foot: () -> Foot
    @State private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            Button(action: act) { top }.buttonStyle(PointerButtonStyle(flush: true))
                .accessibilityAddTraits(isOpen ? .isSelected : [])
            foot()
        }
        .padding(Metrics.chatGap).frame(maxWidth: .infinity, alignment: .leading)
        .background {
            Button(action: act) { Color.clear.contentShape(Rectangle()) }
                .buttonStyle(
                    ChoiceCardStyle(
                        ground: Color(nsColor: isOpen ? .fillSelected : .fillRest), hovered: hovered,
                        radius: Metrics.radiusXL)
                )
                .accessibilityHidden(true)
        }
        .onHover { hovered = $0 }
    }

    private var top: some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            HStack(spacing: Metrics.gapWide) {
                if let agent { AgentLogo(app: stage.app, agent: agent, side: Metrics.iconMenu) }
                Text(verbatim: name).font(.ui(TextSize.heading, weight: .semibold)).lineLimit(1)
                Spacer(minLength: Metrics.gapWide)
                Text(verbatim: time).font(.ui(TextSize.body).monospacedDigit()).foregroundStyle(.secondary).fixedSize()
            }
            .help(name)
            if !words.isEmpty {
                Text(verbatim: words).font(.ui(TextSize.heading)).foregroundStyle(color).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let said {
                Text(verbatim: said).font(.ui(TextSize.reading)).foregroundStyle(.secondary).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let picture {
                DraftPicture(path: picture, top: Metrics.chatPictureRow).padding(.top, Metrics.gapTight)
            } else if let chat, let page = stage.app.extensions.all.chatPicture?(chat) {
                page.padding(.top, Metrics.gapTight)
            }
        }
        .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

/// Something that waits for the user, with its question in orange and the way to answer it.
struct NeedCard: View {
    let stage: Stage, need: OverviewNeed
    /// The one that waits longest has the blue button.
    let isFirst: Bool
    private var app: AppModel { stage.app }

    var body: some View {
        let page = OverviewPlace.Page(need, app), isOpen = stage.isOpen(page)
        WorkCard(
            stage: stage, agent: agent, name: Self.name(need), time: LimitStop.clock(need.since),
            words: OverviewRow.line(Self.asks(need, app)), color: failed ? .textRed : .textOrange, picture: picture,
            chat: chat, isOpen: isOpen, act: open
        ) {
            if !isOpen {
                if isFirst { look.buttonStyle(.borderedProminent) } else { look.buttonStyle(.bordered) }
            }
        }
        .contextMenu {
            if case .goal(let tree, _) = need { StopGoal(tree: tree, app: app) }
            if case .chat(let chat) = need { OpenChat(chat: chat, app: app) }
        }
    }

    private var look: some View {
        Button("Look at It", action: open).controlSize(.large).padding(.top, Metrics.gapTight)
    }
    private func open() { stage.place.show(need, app) }

    private var agent: String? {
        switch need {
        case .goal: stage.managerAgent
        case .draft(_, let task): task.agent(in: app)
        case .chat(let chat): chat.agent
        }
    }
    private var chat: String? {
        switch need {
        case .goal: nil
        case .draft(_, let task): app.chat(of: task)?.id
        case .chat(let chat): chat.id
        }
    }
    /// How the draft looks.
    private var picture: String? {
        guard case .draft(_, let task) = need, let draft = task.draft else { return nil }
        return draft.views.lazy.compactMap(\.picture).first ?? draft.options.lazy.compactMap(\.picture).first
    }
    private var failed: Bool {
        if case .chat(let chat) = need { return chat.shownStatus == .error }
        return false
    }
    static func name(_ need: OverviewNeed) -> String {
        switch need {
        case .goal(let tree, _) where need.isNewTasks: NewTasks.title(tree)
        case .goal(let tree, .answer): tree.onlyQuestion.flatMap(tree.about)?.title ?? tree.name
        case .goal(let tree, _): tree.name
        case .draft(_, let task): task.title
        case .chat(let chat): chat.role == .overview ? String(localized: "Manager") : chat.displayTitle
        }
    }
    /// What the user is asked: the question itself, where there is one.
    @MainActor static func asks(_ need: OverviewNeed, _ app: AppModel) -> String {
        switch need {
        case .goal(let tree, .plan):
            let titles = tree.tasks.filter { $0.state != .dropped }.map(\.title)
            if titles.isEmpty { return String(localized: "Needs a word from you") }
            return need.isNewTasks
                ? titles.joined(separator: ", ") : String(localized: "\(titles.count) tasks. Start them?")
        case .goal(_, .changed(let count)): return String(localized: "Plan, \(count) changed")
        case .goal(let tree, .answer): return tree.openQuestions.first?.shown ?? ""
        case .goal(let tree, .stuck):
            let stuck = tree.tasks.first { $0.state == .stuck }
            return String(localized: "Stuck") + (stuck?.note.map { ": " + $0 } ?? "")
        case .draft(_, let task): return task.draft?.words ?? ""
        case .chat(let chat) where chat.stoppedAtLimit: return String(localized: "At its limit")
        case .chat(let chat) where chat.followAsks && chat.follow?.state == .ready:
            return String(localized: "Ready to merge") + (chat.summary.isEmpty ? "" : ". " + chat.summary)
        case .chat(let chat) where chat.followAsks: return String(localized: "Can’t be merged yet")
        case .chat(let chat) where chat.summary.isEmpty: return chat.statusWords
        case .chat(let chat):
            let (title, detail) = chat.asksPermission ? StripModel.permission(chat.summary) : (chat.summary, nil)
            return [title, detail].compactMap(\.self).joined(separator: " ")
        }
    }
}

/// A goal: how far it is, what goes on in it, and its tasks with where each is.
struct GoalCard: View {
    let stage: Stage, tree: TaskTree
    private var tasks: [TreeTask] { tree.tasks.filter { $0.state != .dropped } }

    var body: some View {
        WorkCard(
            stage: stage, agent: stage.managerAgent, name: tree.name, time: far, words: does ?? "",
            color: Color(nsColor: .textBlue), isOpen: stage.isOpen(.goal(tree.id))
        ) { [place = stage.place] in
            place.show(.goal(tree.id))
        } foot: {
            if tree.isStarted {
                WorkSteps(
                    steps: tasks.map { task in
                        let look = TaskLook(task, in: tree, stage), page = OverviewPlace.Page.task(tree.id, task.id)
                        return WorkStep(
                            id: task.id, mark: look.mark, words: task.title, says: look.words,
                            isOpen: stage.isOpen(page)
                        ) { [place = stage.place] in place.show(page) }
                    })
            }
        }
        .contextMenu { StopGoal(tree: tree, app: stage.app) }
    }

    private var far: String {
        tree.isStarted ? String(localized: "\(tasks.count { $0.state == .merged }) of \(tasks.count) done") : ""
    }
    /// What the first of its agents at work does, with who that is.
    private var does: String? {
        if stage.desk.planned.contains(tree.id) { return String(localized: "Planning…") }
        return tasks.lazy.map { ($0, TaskLook($0, in: tree, stage)) }.first { $0.1.mark == .works }.map { task, look in
            "\(stage.app.catalog.name(task.agent(in: stage.app))): \(look.words)"
        }
    }
}

/// An agent at work beside the goals: what it does now, what it has done, and the page it is at.
struct AgentWorkCard: View {
    let stage: Stage, work: OverviewWork
    private var app: AppModel { stage.app }

    var body: some View {
        let steps = WorkStep.all(work.session?.plan), page = page
        WorkCard(
            stage: stage, agent: work.agent(app), name: work.task?.title ?? work.session?.displayTitle ?? "",
            time: work.since.map { OverviewRow.span($0) } ?? "",
            words: asks ? String(localized: "Needs you") : work.does(stage.desk.lines),
            color: asks ? .textOrange : Color(nsColor: .textBlue),
            said: steps.isEmpty ? work.session.flatMap { stage.said($0) } : nil, chat: work.session?.id,
            isOpen: stage.isOpen(page)
        ) { [place = stage.place] in
            place.show(page)
        } foot: {
            if !steps.isEmpty { WorkSteps(steps: steps) }
        }
        .contextMenu { menu }
    }

    private var asks: Bool { work.session.map { [.waiting, .error].contains($0.shownStatus) } == true }
    private var page: OverviewPlace.Page {
        if let tree = work.tree, let task = work.task { return .task(tree.id, task.id) }
        return work.session.map { .lone($0.id) } ?? .manager
    }

    @ViewBuilder private var menu: some View {
        if let session = work.session {
            OpenChat(chat: session, app: app)
            if session.followed {
                Button(String(localized: "Stop Following")) {
                    Task { await app.call(SessionFollow(id: session.id, on: false)) }
                }
            }
            if session.continueAt != nil {
                Button(String(localized: "Cancel")) {
                    Task { await app.call(SessionContinueAt(id: session.id, at: nil)) }
                }
            }
        }
    }
}

extension Stage {
    /// The last an agent at work said, where neither its plan nor a report says what it does.
    func said(_ chat: Session) -> String? {
        guard OverviewWork.reads(chat) else { return nil }
        let words = place.reader.rounds(chat.id, app).last?.said.map { OverviewRow.line($0.text.withoutMarkdown) }
        return words?.isEmpty == false ? words : nil
    }
}

/// A step of some work: a task of a goal, or a line of an agent's own plan.
struct WorkStep: Identifiable {
    var id: String, mark: TaskLook.Mark, words: String
    /// Where a task stands.
    var says = ""
    var isOpen = false
    var go: (() -> Void)?

    static func all(_ plan: SessionPlan?) -> [WorkStep] {
        (plan?.items ?? []).enumerated().map { at, item in
            let mark: TaskLook.Mark =
                switch item.state {
                case .done: .done
                case .now: .works
                case .todo: .waits
                }
            return WorkStep(id: "\(at)", mark: mark, words: item.text)
        }
    }

    /// Which of `steps` a card has room for: two that are done before the first that isn't, and what comes after.
    static func shown(_ steps: [WorkStep], most: Int = 5) -> ArraySlice<WorkStep> {
        guard steps.count > most + 1 else { return steps[...] }   // one more takes the place of the line that counts
        let now = steps.firstIndex { $0.mark != .done } ?? steps.count, from = min(max(now - 2, 0), steps.count - most)
        return steps[from..<from + most]
    }
}

/// The steps of a card, and how many are done where they aren't all there.
private struct WorkSteps: View {
    let steps: [WorkStep]

    var body: some View {
        let shown = WorkStep.shown(steps)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(shown) { StepRow(step: $0) }
            if shown.count < steps.count {
                Text("\(steps.count { $0.mark == .done }) of \(steps.count) done").font(.ui(TextSize.body))
                    .foregroundStyle(.secondary).padding(.top, Metrics.gapTight)
                    .padding(.leading, Metrics.iconSlot + Metrics.gapWide)
            }
        }
    }

    private struct StepRow: View {
        let step: WorkStep
        var body: some View {
            if let go = step.go {
                Button(action: go) { line }.buttonStyle(PointerButtonStyle(flush: true))
                    .accessibilityAddTraits(step.isOpen ? .isSelected : [])
            } else {
                line
            }
        }
        private var line: some View {
            HStack(spacing: Metrics.gapWide) {
                TaskMark(mark: step.mark)
                Text(verbatim: step.words).font(.ui(TextSize.reading, weight: step.isOpen ? .semibold : .regular))
                    .lineLimit(1).foregroundStyle(step.mark == .works || step.mark == .asks ? .primary : .secondary)
                Spacer(minLength: 0)
            }
            .frame(height: TextSize.of(Metrics.row)).contentShape(Rectangle())
            .help(step.says.isEmpty ? step.words : step.words + "\n" + step.says)
            .accessibilityElement(children: .combine).accessibilityValue(step.says)
        }
    }
}
