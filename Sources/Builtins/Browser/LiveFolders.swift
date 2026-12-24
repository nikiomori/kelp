// The browser's folders that fill themselves: a tab for each open pull request, there for as long as it is open.
import AppKit
import Core
import DesignKit
import KelpKit

/// Reads the pull requests of the live folders on screen, as the daemon watches them (every two minutes, for every list
/// that shows them at once), and keeps the folders' tabs to them.
@MainActor @Observable
final class LiveFolders {
    /// One project's pull requests that belong in a folder; nil when they couldn't be read, or not yet.
    struct Read: Equatable { let project: String, pulls: [GitHub.PullRequest]? }
    /// How a pull request is doing, as its tab's icon shows it and its tooltip says it.
    struct Mark: Equatable { let color: NSColor, words: String }
    /// What a folder's row says at its end, and why.
    struct Note: Equatable { let words: String, why: String? }

    @ObservationIgnored private unowned let place: BrowserPlace
    @ObservationIgnored private let watched: WatchedSet
    private var app: AppModel { place.app }
    /// Whose pull requests "mine" are: who gh is signed in as.
    private(set) var me: String?
    private var signedOut = false
    /// Nothing is read while the browser is out of sight.
    var onScreen = false

    init(_ place: BrowserPlace) {
        self.place = place
        watched = WatchedSet(.prs, in: place.app)
        track(owner: self) { [weak self] () -> [PlaceTabs.Live] in
            guard let self, onScreen else { return [] }
            return folders.compactMap(\.live)
        } changed: { [weak self] in
            self?.ask(for: $0)
        }
        track(owner: self) { [weak self] in
            Values(self?.watchedProjects, self?.shown, self.map { Set($0.place.live.keys) }, self?.folders)
        } changed: { [weak self] _ in
            self?.fill()
        }
    }

    private var folders: [PlaceTabs.Group] {
        place.tabs.groups.filter { $0.live != nil && $0.live?.feed == nil }
    }
    /// What the folders on screen show, for the side to follow.
    var shown: [[Read]] { folders.compactMap { $0.live.map(read) } }
    private var watchedProjects: Set<String> {
        onScreen ? Set(folders.compactMap(\.live).flatMap(projects)) : []
    }

    /// Limit: a host's projects aren't among "all", as reading one may dial its host. A folder of its own reads it.
    private func projects(_ live: PlaceTabs.Live) -> [String] {
        if let project = live.project { return app.repos.contains { $0.id == project } ? [project] : [] }
        return app.repos.filter(\.isOnThisMac).map(\.id)
    }

    private func ask(for live: [PlaceTabs.Live]) {
        guard me == nil, live.contains(where: { $0.project == nil }) else { return }
        Task {
            guard let status = await app.quiet(GitHubStatus()) else { return }
            me = status.user
            signedOut = status.user == nil
        }
    }

    private func fill() {
        watched.keys = watchedProjects
        guard onScreen else { return }
        for folder in folders {
            guard let live = folder.live else { continue }
            place.tabs.fill(folder.id, with: read(live), open: place.loaded)
        }
    }

    private func read(_ live: PlaceTabs.Live) -> [Read] {
        projects(live).map { id in
            let event = app.latest(PRsEvent.self, id)
            if event?.error == GitHub.noRemote { return Read(project: id, pulls: []) }
            guard live.project == nil else { return Read(project: id, pulls: event?.prs) }
            return Read(project: id, pulls: me.flatMap { me in event?.prs?.filter { Self.isFor(me, $0) } })
        }
    }
    /// Limit: gh's login is matched, so of GitLab's and Bitbucket's a name that differs there isn't found.
    static func isFor(_ me: String, _ pull: GitHub.PullRequest) -> Bool {
        pull.author == me || pull.reviewRequests?.contains(me) == true
    }

    /// The pull request a tab stands for, while it is on it.
    func pull(_ page: PlaceTabs.Page) -> GitHub.PullRequest? {
        guard let project = page.project, page.isOnPull(at: page.address) else { return nil }
        return app.latest(PRsEvent.self, project)?.prs?.first { $0.url == page.pinnedAt }
    }
    func mark(_ page: PlaceTabs.Page) -> Mark? { pull(page).map { Self.mark($0, me: me) } }

    /// Colour is for what waits for the user, a conflict or a failure, as in the list of pull requests.
    static func mark(_ pull: GitHub.PullRequest, me: String?) -> Mark {
        if let me, pull.reviewRequests?.contains(me) == true {
            return Mark(color: .textOrange, words: String(localized: "Waiting for your review"))
        }
        if pull.checks.failed > 0 { return Mark(color: .textRed, words: String(localized: "Checks failed")) }
        if pull.mergeState == "DIRTY" { return Mark(color: .textOrange, words: String(localized: "Has conflicts")) }
        if pull.reviewDecision == "CHANGES_REQUESTED" {
            return Mark(color: .textOrange, words: String(localized: "Changes requested"))
        }
        if pull.isReady { return Mark(color: .labelColor, words: String(localized: "Ready to merge")) }
        return Mark(color: .secondaryLabelColor, words: pull.stateWord)
    }

    /// Says that a live folder is empty, or that nothing could be read for it.
    func note(_ folder: PlaceTabs.Group, count: Int) -> Note? {
        guard let live = folder.live else { return nil }
        if let feed = live.feed { return place.feeds.note(feed) }
        if live.project == nil, signedOut {
            return Note(
                words: String(localized: "Signed out"), why: String(localized: "Sign in to GitHub: run gh auth login."))
        }
        let events = projects(live).map { app.latest(PRsEvent.self, $0) }
        let errors = events.compactMap { $0?.error }.filter { live.project != nil || $0 != GitHub.noRemote }
        if let error = errors.first, !events.contains(where: { $0?.prs != nil }) {
            return Note(words: String(localized: "Can’t read"), why: error)
        }
        let known = read(live).allSatisfy { $0.pulls != nil }
        return count == 0 && known ? Note(words: String(localized: "None open"), why: nil) : nil
    }
}
