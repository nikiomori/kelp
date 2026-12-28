// The pages that agents drive with `kelp browser`, and how they show outside the page's own tab.
import AppKit
import Core
import DesignKit
import KelpKit

/// Tracks what each page driven by an agent (or one of its subagents) is doing. It feeds the browser mark on the
/// agent's row, the glow on the page's tab, and the page in the agent's card. The mark is lit in the agent's colour for
/// `litFor` seconds after each action, and grey while the page is only open. The pages report here through `drives`,
/// `acted`, `change` and `closed`. The marks the shell shows (`BrowserMarks`) observe this model, and through it ask a
/// page for its picture or to come forward. The app has one.
@MainActor
@Observable
final class AgentPages {
    static func of(_ app: AppModel) -> AgentPages { app.part { AgentPages(app: app) } }

    /// How long a page stays lit after an action.
    static let litFor: TimeInterval = 10
    /// How many steps a page keeps for the card.
    static let keptSteps = 3

    struct Step: Equatable, Sendable {
        let text: String, at: Date
    }
    /// Who has the page: the agent, the user (they took it), or the user because the agent asked (`kelp browser ask`).
    /// `away` is a page the user gave that went on to a site they didn't give.
    enum Holder: Equatable, Sendable {
        case agent, user, away(site: String)
        case asked(String)
    }
    struct Page: Equatable {
        var session: String, subagent: String?
        /// The workspace and the tab that hold the page.
        var workspace: String, tab: String
        var title = "", url = ""
        /// The colour of the agent's pointer on the page. It is the agent's colour, made to stand out on a page.
        var color: NSColor = .systemPurple
        /// The last few things the agent did on the page, oldest first.
        var steps: [Step] = []
        /// When the last of them was done, or the page drew or took another size: what it shows since can be pictured.
        var seen: Date?
        /// How many errors the page has reported since it was opened, and the last one.
        var errors = 0
        var lastError: String?
        var holder: Holder = .agent
        /// The site where the agent drives the page with the user's login (`BrowserTab.loginSite`).
        var login: String?
        /// Whether the chat gets the page once the user is signed in on it. Nothing shows it as the chat's before.
        var coming = false
    }

    /// The pages by id. There is one id for each web view an agent drives.
    private(set) var pages: [String: Page] = [:]
    /// How often the user put a picture down or brought it back: `UIState`, which keeps it, isn't followed.
    var folds = 0
    /// How each page looked last in its small picture.
    var pictures: [String: BrowserTab.Picture] = [:]
    /// The pages that acted in the last `litFor` seconds.
    private(set) var lit: Set<String> = []
    static let remotePrefix = "remote:"

    struct Scope: Hashable {
        let workspace: String, owner: String, subagent: String?
    }
    struct Visit {
        let tab: String, sharedSite: String?
        /// Whether it is a page of the user's that they gave to the chat (BrowserGive.swift).
        var given = false
    }
    /// The last tab for each caller. A shared grant names both the tab and the site and lasts only in this app.
    @ObservationIgnored var browsed: [Scope: Visit] = [:]
    @ObservationIgnored private var handles: [String: WeakPage] = [:]
    @ObservationIgnored private var dimming: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private unowned let app: AppModel

    init(app: AppModel) { self.app = app }

    // MARK: told by the browser

    /// Records that page `id` is now driven, as `page` describes. `handle` is the tab that takes the page's picture and
    /// acts on the user's buttons.
    func drives(_ id: String, _ page: Page, handle: BrowserTab) {
        handles[id] = WeakPage(page: handle)
        if pages[id] != page { pages[id] = page }
    }

    func change(_ id: String, _ edit: (inout Page) -> Void) {
        guard var page = pages[id] else { return }
        edit(&page)
        if pages[id] != page { pages[id] = page }
    }

    /// Records an action on page `id`. The action becomes the page's last step, and the page stays lit for `litFor`.
    func acted(_ id: String, _ step: String) {
        change(id) { page in
            page.steps.append(Step(text: step, at: Date()))
            if page.steps.count > Self.keptSteps { page.steps.removeFirst(page.steps.count - Self.keptSteps) }
        }
        lit.insert(id)
        dimming[id]?.cancel()
        dimming[id] = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(Self.litFor)) } catch { return }   // cancelled by a newer action
            self?.lit.remove(id)
        }
    }

    func closed(_ id: String) {
        (pages[id], pictures[id]) = (nil, nil)
        lit.remove(id)
        handles[id] = nil
        dimming.removeValue(forKey: id)?.cancel()
    }

    // MARK: read by the marks

    /// Returns the pages of a session: the session's own pages first, then those of its subagents. Within each group
    /// the page that acted most recently comes first.
    func of(session: String) -> [(id: String, page: Page)] {
        pages.filter { $0.value.session == session && !$0.value.coming }.map { (id: $0.key, page: $0.value) }.sorted {
            ($0.page.subagent == nil ? 0 : 1, -($0.page.steps.last?.at.timeIntervalSince1970 ?? 0), $0.id)
                < ($1.page.subagent == nil ? 0 : 1, -($1.page.steps.last?.at.timeIntervalSince1970 ?? 0), $1.id)
        }
    }

    /// What the browser mark on a session's row shows. `mark(for:)` returns nil when the session has no page. `color`
    /// is set while one of the session's pages acted lately, and `holder` says who has the page when that is the user.
    struct Mark: Equatable {
        let color: NSColor?, holder: Holder
    }
    func mark(for session: String) -> Mark? {
        let own = of(session: session)
        guard !own.isEmpty else { return nil }
        let held = own.lazy.map(\.page.holder).first { $0 != .agent } ?? .agent
        return Mark(color: own.first { lit.contains($0.id) }?.page.color, holder: held)
    }

    /// The subagents of `session` that acted on a page lately.
    func litSubagents(of session: String) -> Set<String> {
        Set(of(session: session).filter { lit.contains($0.id) }.compactMap(\.page.subagent))
    }

    /// The page in tab `tab`, or one that `fits`, which the user gave to `session` in `workspace`.
    func given(to session: String, in workspace: String, _ fits: (String, BrowserTab) -> Bool) -> (
        tab: String, page: BrowserTab
    )? {
        for (id, page) in pages where page.workspace == workspace {
            if let held = handle(id), held.giving.grant?.session == session, fits(page.tab, held) {
                return (page.tab, held)
            }
        }
        return nil
    }

    /// Takes the tab away from every chat that was let into it, also for after a restart.
    func forget(tab id: String) {
        browsed = browsed.filter { $0.value.tab != id }
        for (key, tab) in app.uiState.all(prefix: BrowserRequests.loginKeys) where tab.string == id {
            app.uiState[key] = nil
        }
    }

    /// A page went on in another tab, with the chat that has it.
    func move(tab old: String, to new: String) {
        for (id, page) in pages where page.tab == old { change(id) { $0.tab = new } }
        browsed = browsed.mapValues { $0.tab == old ? Visit(tab: new, sharedSite: $0.sharedSite, given: $0.given) : $0 }
        for (key, tab) in app.uiState.all(prefix: BrowserRequests.loginKeys) where tab.string == old {
            app.uiState[key] = .string(new)
        }
    }

    func handle(_ id: String) -> BrowserTab? { handles[id]?.page }

    /// Brings up the workspace that holds the page, or the browser for a tab of its own, with the page in front.
    func show(_ id: String) {
        guard let page = pages[id] else { return }
        if let place = handle(id)?.home {
            place.bring(page.tab)
            return app.workbench.showWeb()
        }
        app.workbench.show(workspace: page.workspace)
        app.workbench.selectTab(page.tab, in: page.workspace)
        handle(id)?.bringForward()
    }
}

private struct WeakPage {
    weak var page: BrowserTab?
}
