import AppKit
import Core
import DesignKit
@_spi(Window) import KelpKit
import SwiftUI

/// What the agents of a profile are up to while the sidebar lists another one's projects: the mark on the profile's
/// icon at the list's foot (`ProfileRow`) and the card under the pointer (`ProfileCard`). Chats outside every project
/// aren't among them, because Chats lists them whichever profile is shown.
@MainActor
struct ProfileNews {
    /// The chats that ask, failed or finished and weren't looked at, in the order ⇧⌘U goes through them.
    private(set) var waiting: [Session] = []
    /// The chats at work or at a limit, the longest in their state first.
    private(set) var working: [Session] = []

    /// The mark on the profile's icon. A chat's logo has the same one: it asks, or else it failed, or else it finished.
    /// While agents only work there is none (nil status): a mark says there is something to come for.
    struct Mark: Equatable { var status: AgentStatus?, limited = false }
    var mark: Mark {
        let status = AgentStatus.mostUrgent(waiting.map(\.shownStatus))
        return Mark(status: status, limited: waiting.first { $0.shownStatus == status }?.limitHit != nil)
    }

    /// The news of each profile by its id. A profile with none isn't there, nor is the one the sidebar lists, whose
    /// chats are in the list.
    static func all(_ app: AppModel) -> [String: ProfileNews] {
        let arrangement = app.arrangement
        guard arrangement.showsProfiles else { return [:] }
        let shown = arrangement.shownProfile
        var news: [String: ProfileNews] = [:]
        func add(_ session: Session, to list: WritableKeyPath<ProfileNews, [Session]>) {
            guard let worktree = app.worktree(session.worktreeId), !worktree.archived,
                !NoProject.holds(app.repo(worktree.repoId))
            else { return }
            let id = arrangement.profileId(ofProject: worktree.repoId)
            if id != shown { news[id, default: ProfileNews()][keyPath: list].append(session) }
        }
        let queue = AttentionQueue(app).sessions, queued = Set(queue.map(\.id))
        queue.forEach { add($0, to: \.waiting) }
        app.sessions.filter { SummaryKind.of($0) != nil && !queued.contains($0.id) }
            .sorted { ($0.statusAt ?? $0.createdAt) < ($1.statusAt ?? $1.createdAt) }
            .forEach { add($0, to: \.working) }
        return news
    }
}

/// The card over a profile's icon at the sidebar's foot, shown when the pointer rests on it: the profile's chats that
/// wait for you, then those at work, each with its project, what it says and for how long. A row opens its chat.
@MainActor
final class ProfileCard {
    private let app: AppModel
    private let card = HoverPopover()
    /// The id of the profile whose card is up.
    private(set) var shown: String?

    init(app: AppModel) {
        self.app = app
        card.onClose = { [weak self] in self?.shown = nil }
    }

    /// Called when the pointer came onto the icon of profile `id` or left it (`on` false). The card stays while the
    /// pointer is in it, because its rows are for clicking.
    func hover(_ on: Bool, _ icon: NSView, _ id: String) {
        guard on else { return card.closeSoon(unlessInside: true) }
        card.open { [weak self, weak icon] in if let icon { self?.show(over: icon, id) } }
    }

    /// The chats of the profile whose card is up, none while no card is.
    func listed(_ news: [String: ProfileNews]) -> [Session] {
        shown.flatMap { news[$0] }.map { $0.waiting + $0.working } ?? []
    }

    /// Updates the card when what it lists changed while it's up.
    func refresh() {
        guard let shown, card.isShown else { return }
        guard let view = view(shown) else { return close() }
        let host = card.popover.contentViewController as? NSHostingController<HeldToTop<SummaryCardView>>
        host?.rootView.content = view
    }

    func close() { card.close() }

    private func show(over icon: NSView, _ id: String) {
        guard icon.window != nil, let view = view(id) else { return close() }
        shown = id
        card.show(Popover.host(view), relativeTo: icon.bounds, of: icon, edge: .minY)   // a button is flipped: over it
    }

    /// What the card of profile `id` shows, or nil when none of its chats waits or works.
    func view(_ id: String) -> SummaryCardView? {
        guard let news = ProfileNews.all(app)[id], let profile = app.arrangement.profiles.first(where: { $0.id == id })
        else { return nil }
        let rows = (news.waiting + news.working).map { session in
            let line = session.askLine(mode: "always", plans: app.extensions.all.plans, asks: app.asks)
            return SummaryCardView.Row(
                session, app, now: [line?.prefix?.0, line?.text].compactMap { $0 }.joined(separator: " "),
                time: shortAgo(session.statusAt ?? session.createdAt))
        }
        return SummaryCardView(heading: profile.title, profile: profile, rows: rows) { [weak self] id in
            self?.close()
            self?.app.workbench.focus(session: id)
        }
    }
}
