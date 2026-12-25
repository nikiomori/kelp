// A folder of the browser's list whose pages every agent of a project can read. What the pages are goes in the UI
// state, and what they say in files, from where kelpd tells the agents (`SessionGiven`).
import AppKit
import Core
import DesignKit
import KelpKit
import os

@MainActor
final class ProjectPages {
    private unowned let place: BrowserPlace
    private let later = Debounce()

    init(_ place: BrowserPlace) {
        self.place = place
        track(owner: self) { [weak self] in
            self?.given
        } changed: { [weak self] in
            if let given = $0 { self?.tell(given) }
        }
        // A page is written down again as it loads and as the user turns to another.
        track(owner: self) { [weak self] in
            Values(self?.given, self?.place.live.mapValues { "\($0.uri) \($0.loading)" }, self?.place.tabs.front)
        } changed: { [weak self] _ in
            self?.later.after(1) { Task { await self?.write() } }
        }
    }

    private var folders: [(project: String, pages: [PlaceTabs.Page])] {
        place.all.kept.spaces.flatMap { space in
            space.tabs.groups.compactMap { folder in
                folder.given.map { project in (project, space.tabs.pages.filter { $0.group == folder.id }) }
            }
        }
    }
    /// The addresses each project was given, or nil while the tabs aren't read yet.
    var given: [String: [String]]? {
        guard place.restored else { return nil }
        return Dictionary(folders.map { ($0.project, $0.pages.compactMap(Self.address)) }, uniquingKeysWith: +)
            .filter { !$0.value.isEmpty }
    }
    /// The page that was given is the one the tab stands for, wherever the user goes from there in it.
    static func address(_ page: PlaceTabs.Page) -> String? {
        let address = page.pinnedAt ?? page.address
        return address.hasPrefix(PlaceTabs.blank) ? nil : BrowserTab.shared(URL(string: address.withoutWords))
    }

    /// A page that was taken back takes its file along.
    private func tell(_ given: [String: [String]]) {
        let known = place.app.uiState.all(prefix: GivenPages.prefix).keys.map { $0.dropFirst(GivenPages.prefix.count) }
        for project in Set(known.map(String.init)).union(given.keys) {
            let pages = given[project] ?? []
            place.app.uiState[GivenPages.key(project)] = pages.isEmpty ? nil : .array(pages.map(JSONValue.string))
            let files = Set(pages.map { GivenPages.file($0, project, in: Paths.root).lastPathComponent })
            let folder = GivenPages.folder(project, in: Paths.root)
            for name in FileManager.default.subpaths(atPath: folder.path) ?? []
            where name.hasSuffix(".txt") && !files.contains(name) {
                Logger.kelp("browser").attempt("taking a page's text back") {
                    try FileManager.default.removeItem(at: folder.appendingPathComponent(name))
                }
            }
        }
    }

    /// Limit: a page that was never open since it was given has no text, and its agents get the address alone.
    func write() async {
        for (project, pages) in folders where place.app.repos.contains(where: { $0.id == project }) {
            for page in pages {
                guard let address = Self.address(page), let tab = place.live[page.id], !tab.web.isLoading,
                    BrowserTab.shared(tab.web.url).withoutWords == address,
                    let text = await tab.wordsToKeep(from: address),
                    given?[project]?.contains(address) == true   // taken back meanwhile
                else { continue }
                BrowserTab.keep(text, at: GivenPages.file(address, project, in: Paths.root))
            }
        }
    }
}

extension BrowserPlace {
    /// Whether an agent of the project could read a file of this Mac's.
    var projectsToGive: [Repo] { all.isPrivate ? [] : app.repos.filter(\.isOnThisMac) }

    /// Puts a tab in the project's folder, made if there is none, or takes it out again.
    func give(_ id: String, toProject project: Repo) {
        if isGiven(id, to: project.id) { return tabs.move(id, to: .loose(0)) }
        let folder =
            tabs.groups.first { $0.given == project.id }?.id
            ?? {
                let made = tabs.makeGroup(project.name)
                tabs.change(group: made) { $0.given = project.id }
                return made
            }()
        tabs.move(id, to: .folder(folder, PlaceTabs.Spot.last))
    }
    func isGiven(_ id: String, to project: String) -> Bool { tabs.group(tabs[id]?.group)?.given == project }

    func addProjects(to menu: NSMenu, _ id: String) {
        for project in projectsToGive {
            menu.add(String(localized: "Every Agent in \(project.name)")) { [weak self] in
                self?.give(id, toProject: project)
            }.state = isGiven(id, to: project.id) ? .on : .off
        }
    }

    /// For Agents in: whose agents read a folder's pages. Choosing the project again takes them back.
    func addProjects(to menu: NSMenu, of folder: PlaceTabs.Group) {
        guard folder.live == nil, !projectsToGive.isEmpty else { return }
        let list = NSMenu()
        for project in projectsToGive {
            list.add(project.name) { [weak self] in
                self?.tabs.change(group: folder.id) { $0.given = $0.given == project.id ? nil : project.id }
            }.state = folder.given == project.id ? .on : .off
        }
        menu.add(String(localized: "For Agents in"), submenu: list)
    }

    func note(given folder: PlaceTabs.Group) -> LiveFolders.Note? {
        guard let project = app.repos.first(where: { $0.id == folder.given }) else { return nil }
        return .init(
            words: String(localized: "For agents"),
            why: String(localized: "Every agent in \(project.name) can read its pages"))
    }
}
