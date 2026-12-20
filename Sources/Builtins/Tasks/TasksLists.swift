import AppKit
import Core
import DesignKit
import KelpKit

/// The column of lists on the left of the Tasks tab, as Artifacts Overview's column is: Inbox, Now, Waiting for You,
/// All and the Logbook, then each project with tasks and each tag. A row says how many it holds; Waiting for You says
/// it in orange.
@MainActor
final class TaskSourceList: SourceList<TaskSource> {
    private let model: TasksModel

    init(model: TasksModel) {
        self.model = model
        super.init(label: String(localized: "Lists"), chosen: { model.source }, choose: { model.source = $0 })
    }

    static let fixed: [TaskSource] = [.inbox, .now, .waiting, .all, .journal]

    func show(_ tasks: [TaskRow]) {
        let projects = tasks.filter { TaskSource.all.holds($0) }.map(\.repo).byCount()
        let tags = TaskViews.tags(tasks)
        var next = Self.fixed.map(Row.source)
        if !projects.isEmpty {
            next += [.heading(String(localized: "Projects"))] + projects.map { .source(.project($0)) }
        }
        if !tags.isEmpty { next += [.heading(String(localized: "Tags"))] + tags.map { .source(.tag($0)) } }
        show(next, counts: TaskViews.counts(tasks, next.compactMap(\.source)))
    }

    override func view(for source: TaskSource) -> NSView {
        let icon = NSImageView()
        if case .project(let repo) = source, let path = model.app.repo(repo)?.path {
            ProjectIcon.show(path, in: icon, app: model.app)
        } else {
            icon.image = .symbol(symbol(source))
            icon.symbolConfiguration = .chrome()
            icon.contentTintColor = .secondaryLabelColor
        }
        icon.widthAnchor.constraint(equalToConstant: Metrics.iconSlot).isActive = true
        return cell(icon, title(source), source, waits: source == .waiting, number: source != .journal)
    }

    func title(_ source: TaskSource) -> String {
        switch source {
        case .inbox: String(localized: "Inbox")
        case .now: String(localized: "Now")
        case .waiting: String(localized: "Waiting for You")
        case .all: String(localized: "All")
        case .journal: String(localized: "Logbook")
        case .project(let repo): model.projectName(repo)
        case .tag(let tag): tag
        }
    }
    /// The same symbols Artifacts Overview gives the same lists (Now, Waiting for You).
    private func symbol(_ source: TaskSource) -> String {
        switch source {
        case .inbox: "tray"
        case .now: "bolt"
        case .waiting: "checklist"
        case .all: "list.bullet"
        case .journal: "book.closed"
        case .project: "folder"
        case .tag: "number"
        }
    }
}
