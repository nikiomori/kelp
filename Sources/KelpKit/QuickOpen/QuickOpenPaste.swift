// What ⌘P makes of an address pasted or typed into it: a pull request's link, any other link, a folder, or a host.
import AppKit
import Core
import DesignKit
import WorkbenchKit

extension QuickOpen {
    /// An address in ⌘P's field. Its first row does the obvious thing with it, and the second (⌘↩) the other one.
    enum Pasted: Equatable {
        /// A pull request's page, with its repository's page ("https://github.com/acme/web") and its number.
        case pullRequest(URL, repository: String, number: Int)
        case link(URL)
        /// A folder on this Mac, by its whole path.
        case folder(String)
        /// A host as typed after ssh: an address with a user ("nik@devbox"), or a Host in ~/.ssh/config.
        case ssh(String)

        init?(_ text: String, sshHosts: [String], isFolder: (String) -> Bool = { FileHome.isFolder($0) == true }) {
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines), lower = text.lowercased()
            if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
                guard let url = URL(string: text), let host = url.host(), !text.contains(where: \.isWhitespace)
                else { return nil }
                let parts = url.pathComponents   // ["/", "acme", "web", "pull", "212"]
                if parts.count >= 5, parts[3] == "pull", let number = Int(parts[4]) {
                    self = .pullRequest(url, repository: "https://\(host)/\(parts[1])/\(parts[2])", number: number)
                } else {
                    self = .link(url)
                }
            } else if text.hasPrefix("/") || text.hasPrefix("~") {
                let path = ((text as NSString).expandingTildeInPath as NSString).standardizingPath
                guard isFolder(path) else { return nil }
                self = .folder(path)
            } else if RemoteHost.isHost(text), sshHosts.contains(text) || Self.hasUser(text) {
                self = .ssh(text)
            } else {
                return nil
            }
        }

        /// "user@host", with both parts: "@init" asks for a symbol.
        private static func hasUser(_ text: String) -> Bool {
            let parts = text.split(separator: "@", omittingEmptySubsequences: false)
            return parts.count == 2 && parts.allSatisfy { !$0.isEmpty }
        }
    }

    /// Lists the rows of a pasted link, folder or host with a user, and returns false for anything else. A bare word
    /// that is a Host in ~/.ssh/config is searched too (`hostRow`): "devbox" may mean the file devbox.ts.
    func listPasted(_ typed: String) -> Bool {
        guard !commandsOnly, choosing == nil, let pasted = Pasted(typed, sshHosts: sshHosts) else { return false }
        if case .ssh(let host) = pasted, !host.contains("@") { return false }
        showingRecents = false
        scoring = Task { [weak self] in
            guard let items = await self?.pastedRows(pasted), !Task.isCancelled else { return }
            self?.setRows(items, grouped: false)
        }
        return true
    }

    /// The SSH row of a bare word that is a Host in ~/.ssh/config, which goes first, above what the word finds.
    func hostRow(_ typed: String) -> [Item] {
        guard !commandsOnly, choosing == nil, case .ssh(let host)? = Pasted(typed, sshHosts: sshHosts) else {
            return []
        }
        return [sshItem(host)]
    }

    /// Reads the Hosts in ~/.ssh/config off the main thread, each time the palette opens.
    func readSSHHosts() {
        Task { [weak self] in
            let hosts = await Task.detached { RemoteHost.configHosts() }.value
            self?.sshHosts = hosts
        }
    }

    /// The rows for a pasted address. Each starts what the app already does: the pull request's tab, the Browser, Add
    /// Project, the Open over SSH sheet; the second row, and ⌘↩ on the first, the default browser or the Finder.
    /// A local link in a project on a host opens the host's page.
    func pastedRows(_ pasted: Pasted) async -> [Item] {
        let app = self.app
        switch pasted {
        case .pullRequest(let url, let repository, let number):
            guard let project = await project(at: repository) else { return await pastedRows(.link(url)) }
            let name = repository.split(separator: "/").suffix(2).joined(separator: "/"),
                title = app.latest(PRsEvent.self, project)?.prs?.first { $0.number == number }?.title
            return paired(
                Item(
                    kind: "Pull Request", icon: "arrow.triangle.pull",
                    title: String(localized: "Open Pull Request #\(String(number))"),
                    detail: [name, title].compactMap { $0 }.joined(separator: " · "),
                    action: { app.workbench.open(TabURI.pullRequest(repo: project, number: number)) }),
                outside(url))
        case .link(let url):
            return paired(
                Item(
                    kind: "Link", icon: "safari", title: String(localized: "Open Link"), detail: url.host() ?? "",
                    action: reaching(url) { PreviewLinks.open($0, in: app) }),
                outside(url))
        case .folder(let path):
            let name = (path as NSString).lastPathComponent, real = Paths.real(path) ?? path
            let known = app.repos.contains { (Paths.real($0.path) ?? $0.path) == real }
            return paired(
                Item(
                    kind: "Folder", icon: known ? "folder" : "plus",
                    title: known
                        ? String(localized: "Open Project “\(name)”") : String(localized: "Add Project “\(name)”"),
                    detail: (path as NSString).abbreviatingWithTildeInPath,
                    action: { app.workbench.addProject(path: path) }),
                Item(
                    kind: "Folder", icon: "folder", title: String(localized: "Reveal in Finder"), detail: "",
                    action: { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }))
        case .ssh(let typed):
            return [sshItem(typed)]
        }
    }

    /// "Open “devbox” over SSH…", with the user it's as: the Open over SSH sheet with the host filled in.
    private func sshItem(_ typed: String) -> Item {
        let app = self.app, at = typed.split(separator: "@", maxSplits: 1).map(String.init)
        let host = at.last ?? typed, user = at.count > 1 ? at[0] : nil
        return Item(
            kind: "Server", icon: "server.rack", title: String(localized: "Open “\(host)” over SSH…"),
            detail: user.map { String(localized: "as \($0)") } ?? "", action: { RemoteSheet.show(app, host: typed) },
            key: "↩")
    }

    /// The first row with ↩ on it and the second with ⌘↩, which the first's ⌘↩ runs too.
    private func paired(_ first: Item, _ second: Item) -> [Item] {
        var first = first, second = second
        (first.key, second.key, first.alternate) = ("↩", "⌘↩", second.action)
        return [first, second]
    }

    private func outside(_ url: URL) -> Item {
        Item(
            kind: "Link", icon: "safari", title: String(localized: "Open in Browser"), detail: url.host() ?? "",
            action: reaching(url, then: PreviewLinks.openOutside))
    }

    /// Opens `url` with `open` as this Mac reaches it: a local page of a project on a host through its forwarded port,
    /// as a ⌘-click in its terminal does (`PreviewLinks.hostLink`).
    private func reaching(_ url: URL, then open: @escaping @MainActor (URL) -> Void) -> () -> Void {
        let app = app, wid = app.workbench.workspaceId
        return {
            Task {
                guard let here = await PreviewLinks.hostLink(url.absoluteString, in: wid, app) else { return }
                URL(string: here).map(open)
            }
        }
    }

    /// The project whose repository's page is `page`: one whose pull requests were read from there, or else the first
    /// whose origin is there. Only projects on this Mac are asked, because asking a host's would connect to it.
    private func project(at page: String) async -> String? {
        let page = page.lowercased()
        if let read = app.repos.first(where: { repo in
            app.latest(PRsEvent.self, repo.id)?.prs?.contains { $0.url.lowercased().hasPrefix(page + "/pull/") } == true
        }) {
            return read.id
        }
        for repo in app.repos where WorkspaceActions.onHost(repo.path) == nil {
            if (await app.quiet(GitWebPages(repoId: repo.id)) ?? nil)?.repo.lowercased() == page { return repo.id }
        }
        return nil
    }
}
