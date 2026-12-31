import Core
import DesignKit
import KelpKit
import SwiftUI

/// A goal's tasks in the order they happen: what goes first, what runs at the same time, and what comes after that.
struct TaskOrder: View {
    let tasks: [TreeTask], app: AppModel
    let look: (TreeTask) -> TaskLook
    let click: (TreeTask) -> Void

    var body: some View {
        let steps = Self.steps(tasks)
        VStack(alignment: .leading, spacing: Metrics.pageTop) {
            ForEach(Array(steps.enumerated()), id: \.offset) { at, step in
                VStack(alignment: .leading, spacing: Metrics.gapTight) {
                    Text(verbatim: Self.heading(at, of: steps)).font(.ui(TextSize.body, weight: .semibold))
                        .foregroundStyle(.secondary).padding(.horizontal, Metrics.gapWide)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(step) { TaskOrderRow(task: $0, app: app, look: look($0), click: click) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The tasks by step: each stands after all that it builds on, and what stands in one step can be done at the same
    /// time.
    static func steps(_ tasks: [TreeTask]) -> [[TreeTask]] {
        let known = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var steps: [String: Int] = [:]
        // kelpd lets no task wait for itself, however far round (`TaskTree.check`).
        func step(_ task: TreeTask) -> Int {
            if let found = steps[task.id] { return found }
            let found = (task.needs.compactMap { known[$0] }.map(step).max() ?? -1) + 1
            steps[task.id] = found
            return found
        }
        return Dictionary(grouping: tasks, by: step).sorted { $0.key < $1.key }.map(\.value)
    }

    static func heading(_ at: Int, of steps: [[TreeTask]]) -> String {
        let several = steps[at].count > 1
        return switch at {
        case 0 where several && steps.count == 1: String(localized: "At the same time")
        case 0 where several: String(localized: "First, at the same time")
        case 0: String(localized: "First")
        case steps.count - 1 where !several: String(localized: "At the end")
        case 1 where several: String(localized: "Then, at the same time")
        case _ where several: String(localized: "After those")
        default: String(localized: "Then")
        }
    }
}

/// Where a task stands: a mark, a few words, and their colour.
struct TaskLook: Equatable {
    enum Mark { case done, works, asks, waits }
    var mark: Mark, words = ""
    /// It is taken out before the start.
    var isOut = false
    var color: Color {
        switch mark {
        case .done: .textGreen
        case .works: Color(nsColor: .textBlue)
        case .asks: .textOrange
        case .waits: .secondary
        }
    }

    init(_ mark: Mark, _ words: String = "", isOut: Bool = false) {
        (self.mark, self.words, self.isOut) = (mark, words, isOut)
    }

    /// A task of a goal that has begun.
    @MainActor init(_ task: TreeTask, in tree: TaskTree, _ stage: Stage) {
        let chat = stage.app.chat(of: task)
        if stage.desk.isPassedOn(task, in: tree) {
            self.init(.works, String(localized: "With the manager"))
            return
        }
        switch task.state {
        case .merged, .dropped: self.init(.done, String(localized: "Merged"))
        case .merging: self.init(.works, task.merging(in: stage.desk.lines))
        case .ready: self.init(.asks, String(localized: "You merge it"))
        case .drafted: self.init(.asks, String(localized: "Its draft is ready for you"))
        case .stuck: self.init(.asks, String(localized: "Stuck"))
        case .working where chat.map { [.waiting, .error].contains($0.shownStatus) } == true:
            self.init(.asks, String(localized: "Needs you"))
        case .working:
            self.init(.works, OverviewWork(session: chat, tree: tree, task: task).does(stage.desk.lines))
        case .planned:
            let lacks = tree.lacks(task)
            if lacks.isEmpty, tree.question(holding: task) != nil {
                self.init(.asks, String(localized: "Waits for your answer"))
            } else {
                self.init(.waits, lacks.isEmpty ? String(localized: "Starts next") : Self.waits(for: lacks))
            }
        }
    }

    /// A task of a goal that waits for its start. That it comes after the one over it, the headings say.
    static func ahead(_ task: TreeTask, in tasks: [TreeTask], isOut: Bool) -> TaskLook {
        let known = tasks.filter { task.needs.contains($0.id) }, after = tasks.count { $0.needs.contains(task.id) }
        let words =
            known.count > 1
            ? waits(for: known)
            : known.isEmpty && after > 1 ? String(localized: "Makes room for \(after)") : ""
        return TaskLook(.waits, words, isOut: isOut)
    }

    private static func waits(for tasks: [TreeTask]) -> String {
        tasks.count == 1
            ? String(localized: "Waits for “\(tasks[0].title)”") : String(localized: "Waits for \(tasks.count) others")
    }
}

/// A task's mark: a green tick, a half ring at work, an orange ring with a dot for what is the user's, an empty one.
struct TaskMark: View {
    let mark: TaskLook.Mark
    var body: some View {
        Image(systemName: symbol).font(.symbol(Metrics.iconPoint)).foregroundStyle(color)
            .frame(width: Metrics.iconSlot).accessibilityHidden(true)
    }
    private var symbol: String {
        switch mark {
        case .done: "checkmark.circle.fill"
        case .works: "circle.righthalf.filled"
        case .asks: "smallcircle.filled.circle"
        case .waits: "circle"
        }
    }
    private var color: Color {
        switch mark {
        case .asks: .needsYou
        case .waits: Color(nsColor: .tertiaryLabelColor)
        default: TaskLook(mark).color
        }
    }
}

private struct TaskOrderRow: View {
    let task: TreeTask, app: AppModel, look: TaskLook, click: (TreeTask) -> Void

    var body: some View {
        RowButton {
            click(task)
        } label: {
            HStack(spacing: Metrics.gapWide) {
                HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                    TaskMark(mark: look.mark)
                    VStack(alignment: .leading, spacing: Metrics.lineGap) {
                        Text(verbatim: task.title).font(.ui(TextSize.reading, weight: .semibold))
                            .strikethrough(look.isOut).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: Metrics.gapTight) {
                            AgentLogo(app: app, agent: task.agent(in: app))
                            Text(verbatim: app.catalog.name(task.agent(in: app)))
                        }
                        .font(.ui(TextSize.body)).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.leading)
                }
                Spacer(minLength: Metrics.gapWide)
                Text(verbatim: look.isOut ? String(localized: "Left out") : look.words).font(.ui(TextSize.body))
                    .foregroundStyle(look.color).multilineTextAlignment(.trailing)
            }
            .padding(.horizontal, Metrics.gapWide).padding(.vertical, Metrics.gap)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(look.isOut ? Metrics.unavailable : 1)
        }
        .help(task.done).accessibilityElement(children: .combine)
    }
}
