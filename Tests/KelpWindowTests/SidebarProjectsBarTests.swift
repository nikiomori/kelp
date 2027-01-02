import AppKit
import Core
import DesignKit
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// The bar over the sidebar's list: All, each project's icon, ⋯N for those that don't fit, and +.
private let repos = (1...10).map { Repo(id: "r\($0)", name: "P\($0)", path: "/tmp/kelp-bar-\($0)") }
private let screens = repos.map { Worktree(id: "w" + $0.id, repoId: $0.id, branch: "main", path: $0.path) }
private let barOn: [String: JSONValue] = ["workbench.sidebar.projectsBar": true]
private let chat = Session(
    id: "a", worktreeId: "wr1", cwd: "/", command: "claude", agent: "claude", status: .working, title: "Fix login")

@MainActor private func buttons(_ vc: SidebarController) -> [IconButton] {
    vc.projectsBar.layoutSubtreeIfNeeded()
    vc.projectsBar.reload()
    return vc.projectsBar.allSubviews(of: IconButton.self)
}

@MainActor private func projectRows(_ vc: SidebarController) -> [String] {
    (0..<vc.outline.numberOfRows).compactMap { row in
        guard let node = vc.outline.item(atRow: row) as? SidebarController.Node, case .project(let id) = node.kind
        else { return nil }
        return id
    }
}

/// How many icons fit beside All, ⋯N and +: all of them while they fit, all but one only by taking ⋯N's place, and
/// otherwise as many as fit before ⋯N.
@MainActor
@Test(arguments: [
    (260.0, 3, 3), (260.0, 7, 7), (260.0, 8, 6), (260.0, 20, 6), (120.0, 5, 1), (60.0, 5, 0)
])
func theBarFitsTheIconsThatHaveRoom(width: Double, count: Int, shown: Int) {
    #expect(ProjectsBar.fit(width: width, count: count, words: (all: 20, more: 24)) == shown)
}

extension OneAtATime {
    /// With ten projects in a 280 pt sidebar the bar shows All, five icons, ⋯5 and +. A project with nothing in it has
    /// its icon greyed at half; the one with a chat doesn't.
    @Test func theBarShowsWhatFitsAndGreysTheQuietProjects() throws {
        try withSidebar(repos: repos, worktrees: [], sessions: [], settings: barOn) { vc, _ in
            vc.app.worktrees = [screens[0]]
            vc.app.sessions = [chat]
            vc.refresh()
            let tips = buttons(vc).map { $0.toolTip ?? "" }
            #expect(tips.first == "All Projects" && tips.contains("More Projects"))
            #expect(tips.filter { $0.hasPrefix("P") } == (1...5).map { "P\($0)" })
            #expect(buttons(vc).first { $0.title.hasPrefix("⋯") }?.title == "⋯5")
            let icons = buttons(vc).filter { ($0.toolTip ?? "").hasPrefix("P") }
            #expect(icons.map(\.alphaValue) == [1, 0.5, 0.5, 0.5, 0.5])
        }
    }

    /// A click on an icon narrows the list to that project: its rows alone, the other icons faded. All lists every
    /// project again. A scope naming a project that is gone lists every project.
    @Test(arguments: [("r2", ["r2"]), (nil, ["r1", "r2", "r3"]), ("gone", ["r1", "r2", "r3"])] as [(String?, [String])])
    func anIconNarrowsTheListToItsProject(scope: String?, shown: [String]) throws {
        try withSidebar(
            repos: Array(repos.prefix(3)), worktrees: Array(screens.prefix(3)), sessions: [], settings: barOn
        ) {
            vc, _ in
            // The icon's own click (performClick ends a test run, #204).
            if scope == "r2" { buttons(vc).first { $0.toolTip == "P2" }?.onClick?() } else { vc.scope = scope }
            #expect(vc.scope == (scope == "gone" ? nil : scope))
            #expect(projectRows(vc) == shown)
            let faded = buttons(vc).filter { ($0.toolTip ?? "").hasPrefix("P") && $0.alphaValue < 0.5 }
            #expect(faded.count == (scope == "r2" ? 2 : 0))
            vc.scope = nil
            #expect(projectRows(vc) == ["r1", "r2", "r3"])
        }
    }

    /// The bar is a setting, off at first: the list then starts under Add Project and lists every project, even with
    /// a project picked while the bar was on.
    @Test(arguments: [false, true])
    func theBarShowsOnlyWhenTurnedOn(on: Bool) throws {
        let settings: [String: JSONValue] = on ? barOn : [:]
        try withSidebar(
            repos: Array(repos.prefix(3)), worktrees: Array(screens.prefix(3)), sessions: [], settings: settings
        ) {
            vc, _ in
            vc.app.uiState["sidebar.scope"] = .string("r2")
            vc.refresh()
            vc.view.layoutSubtreeIfNeeded()
            let add = vc.view.allSubviews(of: NSButton.self).first {
                $0.toolTip?.hasPrefix("Add a project") == true && !$0.isDescendant(of: vc.projectsBar)
            }
            #expect(vc.projectsBar.isHidden == !on)
            #expect(add?.isHidden == on)
            #expect(projectRows(vc) == (on ? ["r2"] : ["r1", "r2", "r3"]))
        }
    }

    /// The counts of who needs you sit in the window's title bar while the projects bar is on, on the line of the
    /// sidebar's toggle and above the bar, ending a gap short of the toggle. With the bar off they sit in Add
    /// Project's row over the list, from the list's edge to the button, as before the bar. With the sidebar put away,
    /// they go with it.
    @Test(arguments: [(true, false), (true, true), (false, false), (false, true)])
    func theCountsSitInTheTitleBarOnlyWithTheBar(bar on: Bool, away: Bool) throws {
        _ = testHome
        let app = AppModel(builtins: Builtins.tested)
        app.repos = [repos[0]]
        (app.worktrees, app.sessions) = ([screens[0]], [chat])   // something to count
        app.settings.set(SettingKeys.projectsBar, on)
        defer { app.settings.set(SettingKeys.projectsBar, false) }
        let main = MainWindowController(app: app)
        defer { withExtendedLifetime(main) {} }
        // The sidebar and the window's size as asked, not as another test's window left them.
        main.left.item.isCollapsed = away
        main.window?.setFrame(NSRect(x: 0, y: 0, width: 1060, height: 850), display: false)
        let content = try #require(main.window?.contentView)
        content.layoutSubtreeIfNeeded()
        let summary = main.sidebar.summary, toggle = main.sidebarToggle, bar = main.sidebar.projectsBar
        #expect(summary.isHiddenOrHasHiddenAncestor == away)
        guard !away else { return }
        let counts = summary.convert(summary.bounds, to: nil), button = toggle.convert(toggle.bounds, to: nil)
        if on {
            #expect(abs(counts.midY - button.midY) <= 0.5)
            #expect(counts.maxX <= button.minX - Metrics.gap + 0.5)
            #expect(counts.minY >= bar.convert(bar.bounds, to: nil).maxY)
            return
        }
        let add = try #require(
            main.sidebar.view.allSubviews(of: NSButton.self).first { $0.toolTip?.hasPrefix("Add a project") == true })
        let plus = add.convert(add.bounds, to: nil)
        let card = try #require(main.sidebar.listCard)
        let list = card.convert(card.bounds, to: nil)
        #expect(abs(counts.midY - plus.midY) <= 0.5)
        #expect(counts.maxY < button.minY)   // under the title bar
        #expect(counts.minX > list.minX && counts.minX < list.minX + SidebarOutline.lead)   // in from the corner
        #expect(counts.maxX <= plus.minX + 0.5)
        // The row is in the list's card, which starts level with the editor area's.
        let editors = main.editors.view.convert(main.editors.view.bounds, to: nil)
        let line = try #require(card.subviews.first { $0 is NSBox })
        let under = line.convert(line.bounds, to: nil), rows = main.sidebar.scroll
        #expect(!line.isHidden && abs(under.midY - (2 * plus.midY - list.maxY)) <= 1)   // the row midway to its line
        #expect(rows.convert(rows.bounds, to: nil).maxY <= under.midY + 0.5)   // the line it draws
        #expect(plus.maxY < list.maxY && abs(list.maxY - (editors.maxY - WindowBar.height)) <= 0.5)
    }

    /// With nothing to count, Add Project says its name from the row's start, where the counts begin, instead of
    /// standing alone at the end of an empty row. Once a chat is counted, it is the icon at the row's end again, after
    /// the counts.
    @Test func anEmptyRowNamesAddProjectUntilAChatComes() async throws {
        let (vc, _, window) = try makeSidebar(repos: [repos[0]], worktrees: [screens[0]], sessions: [])
        defer { withExtendedLifetime(window) {} }
        let add = try #require(
            vc.view.allSubviews(of: NSButton.self).first {
                $0.toolTip?.hasPrefix("Add a project") == true && !$0.isDescendant(of: vc.projectsBar)
            })
        let card = try #require(vc.listCard)
        @MainActor func frames() -> (plus: NSRect, list: NSRect, counts: NSRect) {
            vc.view.layoutSubtreeIfNeeded()
            return (
                add.convert(add.bounds, to: vc.view), card.convert(card.bounds, to: vc.view),
                vc.summary.convert(vc.summary.bounds, to: vc.view)
            )
        }
        var now = frames()
        #expect(add.title == "Add Project")
        #expect(abs(now.plus.minX - now.list.minX - SidebarOutline.lead - SidebarCell.lead) <= 0.5)   // the rows' icons
        vc.app.sessions = [chat]
        await mainActorTurns()   // the counts follow the chats by themselves
        now = frames()
        #expect(add.title.isEmpty)
        #expect(now.plus.minX > now.list.midX && now.counts.maxX <= now.plus.minX + 0.5)
    }

    /// A sidebar that is gone takes its counts with it: a chat that comes later doesn't reach them, which once placed
    /// Add Project against views no longer in a window and stopped the app.
    @Test func theCountsGoWithTheirSidebar() async throws {
        weak var gone: AgentSummary?
        let app = try autoreleasepool {
            let (vc, _, window) = try makeSidebar(repos: [repos[0]], worktrees: [screens[0]], sessions: [])
            gone = vc.summary
            return withExtendedLifetime(window) { vc.app }
        }
        await mainActorTurns()
        #expect(gone == nil)
        app.sessions = [chat]
        await mainActorTurns()
    }

    /// The agents pill holds its ring and words one inset from either round end. Its sides were typed in by hand, 10
    /// before and 12 after, which left the words off its middle.
    @Test func theAgentsPillStandsItsContentEvenlyInside() throws {
        let working = Session(worktreeId: screens[0].id, cwd: "/", command: "claude", agent: "claude", status: .working)
        let (vc, _, window) = try makeSidebar(repos: [repos[0]], worktrees: [screens[0]], sessions: [working])
        try withExtendedLifetime(window) {
            let summary = vc.summary
            window.contentView?.addSubview(summary)
            summary.frame = NSRect(x: 0, y: 0, width: 260, height: 30)
            summary.update()
            summary.layoutSubtreeIfNeeded()
            // The summary's row starts with the pill, whose one view is its content.
            let pill = try #require(summary.allSubviews(of: NSStackView.self).first?.arrangedSubviews.first)
            let content = try #require(pill.subviews.first as? NSStackView)
            let frame = content.frame
            #expect(frame.width > 0)
            #expect(frame.minX == Metrics.inset && pill.bounds.maxX - frame.maxX == Metrics.inset)
        }
    }
}
