import Core
import DesignKit
import KelpKit
import SwiftUI

/// The tasks the manager made of the user's words: what, in which project and by whom. They start now, or are kept
/// under Later. A goal whose tasks build on one another is drawn with its order instead (`GoalAsks`).
struct NewTasks: View {
    static let widest: CGFloat = 560
    let app: AppModel, tree: TaskTree
    /// Whether ↩ starts them: only the newest, where several wait.
    var isLast = true
    /// Follows a choice that went through.
    var then: () -> Void = {}
    /// When it came up, so that a click meant for what stood there before starts nothing.
    @State private var since = Date()
    @State private var sending = false
    private var tasks: [TreeTask] { tree.tasks.filter { $0.state != .dropped } }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.radiusLG, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                Text(verbatim: tree.state == .later ? tree.name : Self.title(tree))
                    .font(.ui(TextSize.heading, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text(verbatim: Self.places(tree, app)).font(.ui(TextSize.row)).foregroundStyle(.secondary)
            }
            .lineLimit(1).padding(.horizontal, Metrics.inset).padding(.top, Metrics.inset)
            .padding(.bottom, Metrics.gap)
            ForEach(tasks) { task in
                Divider()
                row(task)
            }
            Divider()
            HStack(spacing: Metrics.gapWide) {
                if tree.state != .later {
                    Button(String(localized: "Add to Tasks")) { give(TreeTurn(id: tree.id, state: .later)) }
                        .controlSize(.large)
                }
                let start = { give(TreeAllow(id: tree.id, revision: tree.revision)) }
                if isLast {
                    MainButton(String(localized: "Start Now"), act: start)
                } else {
                    Button(String(localized: "Start Now"), action: start).controlSize(.large)
                }
            }
            .disabled(sending)
            .frame(maxWidth: .infinity, alignment: .trailing).padding(Metrics.inset)
        }
        .background(Color(nsColor: .fillRest), in: shape)
        .overlay {   // kept for later they wait for nobody
            shape.strokeBorder(
                tree.state == .later ? Color(nsColor: .separatorColor) : .needsYou, lineWidth: Metrics.stroke
            )
            .allowsHitTesting(false)
        }
        .frame(maxWidth: TextSize.of(Self.widest), alignment: .leading)
        .onChange(of: tree.revision) { since = Date() }
    }

    private func row(_ task: TreeTask) -> some View {
        HStack(spacing: Metrics.gapWide) {
            let project = tree.project(of: task), agent = task.agent ?? app.settings[SettingKeys.defaultAgent]
            if let path = app.repo(project)?.path {
                Image(nsImage: ProjectIcon.image(for: path, app: app)).resizable().scaledToFit()
                    .frame(width: Metrics.iconSlot, height: Metrics.iconSlot).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                Text(verbatim: task.title).font(.ui(TextSize.body, weight: .semibold))
                HStack(spacing: Metrics.gapTight) {
                    Text(verbatim: (app.repo(project)?.name ?? "") + ",")
                    AgentLogo(app: app, agent: agent)
                    Text(verbatim: app.catalog.name(agent))
                }
                .font(.ui(TextSize.row)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
        }
        .padding(.horizontal, Metrics.inset).padding(.vertical, Metrics.gapWide)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(task.done).accessibilityElement(children: .combine)
    }

    /// Does what the user chose, once. Refused, as when the tasks changed meanwhile, it can be chosen again.
    private func give(_ choice: some RPCMethod) {
        guard !sending, Date().timeIntervalSince(since) >= StripCard.arming else { return }
        sending = true
        Task {
            if await app.call(choice) != nil { then() }
            sending = false
        }
    }

    /// "2 new tasks"
    static func title(_ tree: TaskTree) -> String {
        String(localized: "\(tree.tasks.count { $0.state != .dropped }) new tasks")
    }
    /// "in 2 projects", or the one's name.
    static func places(_ tree: TaskTree, _ app: AppModel) -> String {
        let projects = tree.projects
        guard projects.count == 1 else { return String(localized: "in \(projects.count) projects") }
        return String(localized: "in \(app.repo(projects[0])?.name ?? "")")
    }
}

extension ChatModel {
    /// The tasks that wait for the user at the end of the manager's chat.
    var newTasks: [TaskTree] {
        guard session?.role == .overview else { return [] }
        return OverviewNeed.all(app).compactMap { need in
            if case .goal(let tree, _) = need, need.isNewTasks { tree } else { nil }
        }
    }

    /// Starts the newest of them, as its button does: ↩ in the empty field, once they have stood there for a moment and
    /// are in sight. Tasks from before the user's last message may be what it corrects, so ↩ takes only those that came
    /// or changed since, and only once the manager is through.
    func startNewTasks() {
        guard asks == nil, session?.status.isAtWork == false, endInSight, let tree = newTasks.last,
            let came = tasksCame, Date().timeIntervalSince(came) >= StripCard.arming,
            tree.changed ?? tree.made >= turns.last(where: { $0.role == .user })?.at ?? .distantPast
        else { return }
        tasksCame = nil
        Task { if await app.call(TreeAllow(id: tree.id, revision: tree.revision)) == nil { tasksCame = Date() } }
    }
}
