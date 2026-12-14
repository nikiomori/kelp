import AppKit
import Core
import KelpKit
import WorkbenchKit

/// The "git:<project>" tab: a project's whole history in one wide table, with the chosen commit under it. The Source
/// Control panel is where changes are committed; this page is where the repository is looked through.
@MainActor
final class GitPageTab: TabContent {
    static let scheme = "git", symbol = "arrow.triangle.branch"
    static var name: String { String(localized: "Git") }
    static func uri(_ project: String) -> String { scheme + ":" + project }

    let uri: String
    private let controller: GitPageController
    var view: NSView { controller.view }
    var title: String { Self.name }
    var icon: NSImage? { .symbol(Self.symbol) }
    var toolTip: String? { controller.projectName }

    init(uri: String, app: AppModel) {
        self.uri = uri
        controller = GitPageController(app: app, project: TabURI.body(uri))
    }
    func focus() { controller.focus() }

    /// The button on a project's row in the sidebar, which opens its page. A folder that isn't a repository has none,
    /// and neither has one that holds several.
    static func mark(_ row: SidebarItem.Kind, _ app: AppModel) -> RowMark? {
        guard case .project(let id) = row, hasPage(id, app) else { return nil }
        return RowMark(.button, symbol: symbol, tip: String(localized: "Git: \(app.projectName(id) ?? "")")) {
            app.workbench.open(uri(id), project: id)
        }
    }
    static func hasPage(_ project: String, _ app: AppModel) -> Bool {
        guard let folder = app.gitFolder(project: project) else { return false }
        // With Settings › Appearance › Changes and pull requests off, git isn't read for every folder, so nothing says
        // whether this one is a repository; its page does.
        return app.latest(GitEvent.self, folder.id).map { $0.branches != nil } ?? !app.settings[SettingKeys.gitBadges]
    }
}
