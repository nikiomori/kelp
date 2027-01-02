import AppKit
import Core
import WorkbenchKit

/// The machines that remote projects are on, as Quick Open and the sidebar's headings see them, and each server's page
/// ("host:<name>"). What a server shows (the meters in its header, its hover card, its tab) is up to the Servers
/// built-in.
extension AppModel {
    /// Each host a project is on, in the projects' order.
    var remoteHosts: [String] {
        var seen = Set<String>()
        return repos.compactMap { RemoteHost.of($0.path)?.host }.filter { seen.insert($0).inserted }
    }

    /// The projects on `host`, in their order.
    func projects(onServer host: String) -> [Repo] { repos.filter { RemoteHost.of($0.path)?.host == host } }
}

extension Workbench {
    /// Opens the server's page, a place of its own like a project's screen. The server's header in the sidebar stands
    /// for it.
    package func openServer(_ host: String) { show(page: TabURI.server(host)) }

    /// Shows the Open over SSH sheet, already connecting to `host`.
    package func addProject(onServer host: String) { RemoteSheet.show(app, start: host) }
}

extension TabURI {
    /// A remote host's tab.
    @_spi(Window) public static func server(_ host: String) -> String { "host:" + host }
}

extension Repo {
    /// Whether the project is on this Mac, not on a host that would have to be reached.
    package var isOnThisMac: Bool { RemoteHost.of(path) == nil }
}
