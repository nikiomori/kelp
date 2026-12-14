// Where a project's own page (its Git page) opens.
import Core
import WorkbenchKit

extension Workbench {
    /// Opens a project's own page (`uri`) where `place(of:project:)` says.
    package func open(_ uri: String, project id: String) { open(uri, workspace: place(of: uri, project: id)) }

    /// The workspace a project's own page opens in: the one whose tab shows it already, else the one on screen when it
    /// is the project's, else the project's own. Nil when the project has none open.
    func place(of uri: String, project id: String) -> String? {
        let all = app.openWorkspaces.filter { $0.repoId == id }
        let here = all.first { $0.id == workspaceId }
        let shown = ([here].compactMap { $0 } + all).first { layouts[$0.id].tab(uri: uri) != nil }
        let home = app.repo(id).flatMap { mainWorkspace(of: $0, among: all) } ?? all.first
        return (shown ?? here ?? home)?.id
    }
}
