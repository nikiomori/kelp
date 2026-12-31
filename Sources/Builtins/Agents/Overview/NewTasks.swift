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
    /// In the page's list it is as wide as that, with the ways to the manager's chat and out of it.
    var inList = false
    var chat: (() -> Void)?, notNow: (() -> Void)?
    /// Follows a choice that went through.
    var then: () -> Void = {}
    /// When it came up, so that a click meant for what stood there before starts nothing.
    @State private var since = Date()
    @State private var sending = false
    private var tasks: [TreeTask] { tree.tasks.filter { $0.state != .dropped } }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: inList ? Metrics.radiusXL : Metrics.radiusLG, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                Text(verbatim: tree.state == .later ? tree.name : Self.title(tree))
                    .font(.ui(TextSize.heading, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text(verbatim: Self.places(tree, app)).font(.ui(TextSize.row)).foregroundStyle(.secondary)
                if let notNow {
                    Spacer(minLength: Metrics.gapWide)
                    NeedWays(chat: chat, notNow: notNow)
                }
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
            if !inList {
                shape.strokeBorder(
                    tree.state == .later ? Color(nsColor: .separatorColor) : .needsYou, lineWidth: Metrics.stroke
                )
                .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: inList ? .infinity : TextSize.of(Self.widest), alignment: .leading)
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
            .lineLimit(1).help(task.done).accessibilityElement(children: .combine)
            Spacer(minLength: Metrics.gapWide)
            LandingPill(app: app, tree: tree, task: task).disabled(sending)
        }
        .padding(.horizontal, Metrics.inset).padding(.vertical, Metrics.gapWide)
        .frame(maxWidth: .infinity, alignment: .leading)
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

/// How a task lands, which the user may change until it starts.
private struct LandingPill: View {
    let app: AppModel, tree: TaskTree, task: TreeTask
    @State private var hovered = false

    var body: some View {
        MenuButton { menu in
            for landing in TreeTask.Landing.allCases {
                let item = menu.add(landing.name) { land(landing) }
                let meaning = landing.meaning(managed: app.settings[SettingKeys.overviewMerges])
                item.state = landing == (task.lands ?? .pull) ? .on : .off
                if #available(macOS 14.4, *) { item.subtitle = meaning } else { item.toolTip = meaning }
            }
        } label: {
            HStack(spacing: Metrics.gapTight) {
                Text(verbatim: (task.lands ?? .pull).name)
                Image(systemName: "chevron.down").font(.symbol(Metrics.iconTiny)).accessibilityHidden(true)
            }
            .font(.ui(TextSize.row)).foregroundStyle(.secondary)
            .padding(.horizontal, Metrics.gapWide).frame(minHeight: TextSize.of(Metrics.control))
            .background(Color(nsColor: hovered ? .fillHover : .fillRest), in: Capsule())
        }
        .buttonStyle(PointerButtonStyle(flush: true)).fixedSize().onHover { hovered = $0 }
        .accessibilityLabel(String(localized: "How it lands"))
        .accessibilityValue((task.lands ?? .pull).name)
    }

    private func land(_ landing: TreeTask.Landing) {
        guard landing != task.lands ?? .pull else { return }
        Task { await app.call(TreeLand(id: tree.id, task: task.id, lands: landing)) }
    }
}

extension TreeTask.Landing {
    var name: String {
        switch self {
        case .draft: String(localized: "Draft first")
        case .pull: String(localized: "Pull request")
        case .main: String(localized: "Straight to main")
        }
    }
    /// `managed` says that the manager merges what it found right.
    func meaning(managed: Bool) -> String {
        switch self {
        case .draft: String(localized: "You see it before it is built")
        case .pull where managed: String(localized: "No draft. The manager merges it")
        case .pull: String(localized: "No draft. You merge it")
        case .main: String(localized: "For small things. Tests run first")
        }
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
