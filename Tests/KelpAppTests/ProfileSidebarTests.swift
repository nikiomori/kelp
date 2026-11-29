import AppKit
import Core
import DesignKit
import GitKit
import TestSupport
import Testing

@testable import KelpApp
@testable import KelpKit

// Kelp profiles in the window: the sidebar lists one profile's projects, with the profiles' avatars at its foot, the
// title bar shows the profile's avatar, and a project's menu moves it to another. With one profile none of it shows.

private let work = Profile(id: "work", name: "Work")

/// Two projects in folders that are there (their menus aren't Locate…), each with its own screen.
@MainActor private func twoProjects() -> (repos: [Repo], worktrees: [Worktree]) {
    let a = Repo(id: "r1", name: "Atlas", path: tmp().path), b = Repo(id: "r2", name: "Beta", path: tmp().path)
    return (
        [a, b],
        [
            Worktree(id: "w1", repoId: a.id, branch: "main", path: a.path),
            Worktree(id: "w2", repoId: b.id, branch: "main", path: b.path)
        ]
    )
}

private func saved(_ profiles: [Profile]) throws -> [String: JSONValue] {
    [SettingKeys.kelpProfiles.key: .array(try profiles.map { try JSONValue.from($0) })]
}

/// The sidebar of an app of its own that knows these, in a window that's never shown (kept while `window` is).
@MainActor private func sidebar(
    _ repos: [Repo], _ worktrees: [Worktree], sessions: [Session] = [], profiles: [Profile] = []
) throws -> (vc: SidebarController, o: NSOutlineView, window: NSWindow) {
    _ = testHome
    let app = AppModel(builtins: Builtins.all)
    app.settings.apply(try saved(profiles))
    (app.repos, app.worktrees, app.sessions) = (repos, worktrees, sessions)
    let vc = SidebarController(app: app)
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 280, height: 600), styleMask: [.titled], backing: .buffered, defer: true)
    window.contentViewController = vc
    vc.view.frame = NSRect(x: 0, y: 0, width: 280, height: 600)
    vc.view.layoutSubtreeIfNeeded()
    func outline(in view: NSView) -> NSOutlineView? {
        view as? NSOutlineView ?? view.subviews.lazy.compactMap(outline).first
    }
    return (vc, try #require(outline(in: vc.view)), window)
}

/// Until the views have followed what changed (`track` looks again on the main queue's next turn).
@MainActor private func turn() async { await mainActorTurns() }

@MainActor private func listed(_ vc: SidebarController) -> [String] { vc.roots.map(\.key) }

/// The titles of the menu of the list's `row`, as a right-click opens it.
@MainActor private func menu(_ vc: SidebarController, _ o: NSOutlineView, row: Int) throws -> NSMenu {
    let rect = o.rect(ofRow: row), at = o.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
    let click = try #require(
        NSEvent.mouseEvent(
            with: .rightMouseDown, location: at, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1))
    let menu = try #require(o.menu(for: click))
    vc.menuNeedsUpdate(menu)
    return menu
}

/// The ring takes the accent colour System Settings sets as it changes: a change of accent changes no appearance, so
/// nothing else draws the ring again.
@MainActor @Test func theProfileRingFollowsTheAccentColour() throws {
    _ = testHome
    let app = AppModel(builtins: [])
    app.settings.apply(try saved([work]))
    let row = ProfileRow(app: app)
    var accent: CGColor?
    row.effectiveAppearance.performAsCurrentDrawingAppearance { accent = NSColor.controlAccentColor.cgColor }
    row.ring.borderColor = CGColor.black   // the accent it was drawn in before the change
    NotificationCenter.default.post(name: NSColor.systemColorsDidChangeNotification, object: nil)
    #expect(row.ring.borderColor == accent)
}

extension OneAtATime {
    /// With one profile the app looks as it did before profiles: every project listed (one bound to a profile that's
    /// gone too), no avatars at the list's foot, none in the title bar, no Profile ▸ in a project's menu.
    @Test func withOneProfileNothingShowsProfiles() throws {
        let (repos, worktrees) = twoProjects()
        try withSidebar(repos: repos, worktrees: worktrees, sessions: []) { vc, o in
            vc.app.arrangement.projectProfiles = ["r2": work.id]
            vc.refresh()
            #expect(listed(vc) == ["p:r1", "p:r2"])
            #expect(vc.profileRow.isHidden)
            let items = try menu(vc, o, row: 0)
            #expect(items.item(withTitle: "Profile") == nil)
            vc.app.workbench.mainWorkspaceId = "w2"
            #expect(WindowBar(app: vc.app).profileIcon.isHidden)
        }
    }

    /// With two profiles the list shows one profile's projects. The row at the foot has the avatars in the profiles'
    /// order, the one shown ringed; a click on another lists that one's and moves only the ring, and a swipe steps
    /// back, as far as the first. The title bar shows the avatar of the
    /// project on screen, and a project's Profile ▸ checks its own.
    @Test func withTwoProfilesTheSidebarListsOneProfilesProjects() async throws {
        let (repos, worktrees) = twoProjects()
        let (vc, o, window) = try sidebar(repos, worktrees, profiles: [work])
        defer { withExtendedLifetime(window) {} }
        let app = vc.app, row = vc.profileRow
        app.arrangement.projectProfiles = ["r2": work.id]
        await turn()
        #expect(listed(vc) == ["p:r1"])
        #expect(!row.isHidden)
        /// Where each avatar and the "+" stand in the row, laid out, and which avatars are ringed.
        func places() -> [CGRect] {
            vc.view.layoutSubtreeIfNeeded()
            return row.subviews.flatMap(\.subviews).map { row.convert($0.bounds, from: $0) }
        }
        func ringed() -> [Bool] {
            vc.view.layoutSubtreeIfNeeded()
            return row.avatars.map { row.convert($0.bounds, from: $0) == row.ring.frame }
        }
        #expect(row.avatars.map(\.toolTip) == ["Personal", "Work"])
        #expect(row.avatars.map { $0.accessibilityValue() as? Bool } == [true, false])
        #expect(ringed() == [true, false])
        let before = places(), avatars = row.avatars
        #expect(before.count == 3)   // two avatars and "+"
        row.avatars[1].performClick(nil)
        await turn()
        #expect(app.arrangement.shownProfile == work.id)
        #expect(listed(vc) == ["p:r2"])
        // The ring moves; the avatars stay, where they were, in the profiles' order.
        #expect(row.avatars == avatars)
        #expect(row.avatars.map { $0.accessibilityValue() as? Bool } == [false, true])
        #expect(ringed() == [false, true])
        #expect(places() == before)
        let items = try menu(vc, o, row: 0)
        let profiles = try #require(items.item(withTitle: "Profile")?.submenu)
        #expect(profiles.items.map(\.title) == ["Personal", "Work"])
        #expect(profiles.items.map(\.state) == [.off, .on])
        app.workbench.mainWorkspaceId = "w2"
        let bar = WindowBar(app: app)
        #expect(!bar.profileIcon.isHidden && bar.profileIcon.toolTip == "Profile: Work")
        for _ in 0..<2 { app.arrangement.stepProfile(-1) }
        await turn()
        #expect(listed(vc) == ["p:r1"])
    }

    /// On a switch the list slides in whole: the rows of the profile left don't fade where they stood, nor do the new
    /// ones fade in, and the ring glides to the avatar clicked. A row that comes within a profile still fades in.
    @Test func aSwitchSlidesTheListWholeAndGlidesTheRing() async throws {
        let (repos, worktrees) = twoProjects()
        let (vc, o, window) = try sidebar(repos, worktrees, profiles: [work])
        Motion.pinned = false
        window.orderFrontRegardless()   // rows move only in a list that is on screen
        defer {
            window.orderOut(nil)   // not closed: a window made in code releases itself when it closes
            Motion.pinned = nil
        }
        let app = vc.app, row = vc.profileRow, list = try #require(o.enclosingScrollView)
        app.arrangement.projectProfiles = ["r2": work.id]
        await turn()
        window.setContentSize(NSSize(width: 280, height: 600))   // the controller shrank it to its own size, none
        vc.view.layoutSubtreeIfNeeded()
        func faded() -> [String] {
            (0..<o.numberOfRows).compactMap { at in
                o.rowView(atRow: at, makeIfNecessary: false)?.layer?.animation(forKey: "arrive") != nil
                    ? (o.item(atRow: at) as? SidebarController.Node)?.key : nil
            }
        }
        func ghosts() -> Int { list.subviews.filter { $0 is NSImageView }.count }
        row.avatars[1].performClick(nil)
        await turn()
        #expect(listed(vc) == ["p:r2"])
        #expect(faded() == [] && ghosts() == 0)
        let glide = try #require(row.ring.animation(forKey: "glide") as? CABasicAnimation)
        #expect((glide.fromValue as? NSValue)?.pointValue.x ?? 0 < row.ring.position.x)   // from Personal's, on the left
        app.arrangement.projectProfiles = ["r1": work.id, "r2": work.id]   // Atlas comes to Work too
        await turn()
        #expect(faded() == ["p:r1"])
    }

    /// Opening a project of another profile (Quick Open, ⌃Tab, the next agent that needs you) lists that profile's
    /// projects, as does a chat outside every project started in another; switching the list leaves the window as it
    /// was. No Project lists the chats of the profile shown.
    @Test func openingAProjectOfAnotherProfileListsItsProfile() async throws {
        let (repos, worktrees) = twoProjects()
        let loose = Repo(id: "np", name: "No Project", path: NoProject.path)
        let scratch = Worktree(id: "wn", repoId: loose.id, branch: "", path: NoProject.path)
        var chat = Session(id: "c", worktreeId: "wn", cwd: "/", command: "claude", agent: "claude", status: .working)
        chat.kelpProfile = work.id
        let (vc, _, window) = try sidebar(repos + [loose], worktrees + [scratch], sessions: [chat], profiles: [work])
        defer { withExtendedLifetime(window) {} }
        let app = vc.app
        app.arrangement.projectProfiles = ["r2": work.id]
        app.workbench.show(workspace: "w1")
        await turn()
        #expect(listed(vc) == ["p:r1", "p:np"])
        #expect(vc.roots.last?.children.isEmpty == true)   // Work's chat isn't Personal's
        app.workbench.show(workspace: "w2")
        await turn()
        #expect(app.arrangement.shownProfile == work.id && listed(vc) == ["p:r2", "p:np"])
        #expect(vc.roots.last?.children.map(\.key) == ["a:c"])
        app.arrangement.showProfile(Profile.defaultId)
        #expect(app.workbench.workspaceId == "w2")
        app.workbench.focus(session: "c")
        #expect(app.arrangement.shownProfile == work.id)
    }

    /// Needs You counts the agents of every profile, and going to the next one lists its profile's projects.
    @Test func needsYouCountsAgentsOfEveryProfile() async throws {
        let (repos, worktrees) = twoProjects()
        let asks = Session(id: "q", worktreeId: "w2", cwd: "/", command: "claude", agent: "claude", status: .waiting)
        let (vc, _, window) = try sidebar(repos, worktrees, sessions: [asks], profiles: [work])
        defer { withExtendedLifetime(window) {} }
        let app = vc.app
        app.arrangement.projectProfiles = ["r2": work.id]
        await turn()
        #expect(listed(vc) == ["p:r1"])
        #expect(AttentionQueue(app).sessions.map(\.id) == ["q"])
        app.workbench.showNextNeedingAttention()
        #expect(app.arrangement.shownProfile == work.id)
    }

    /// A chat started outside every project asks for the profile the sidebar lists; a project's chats ask for none
    /// (theirs is the project's), nor do any with one profile.
    @Test func aChatOutsideEveryProjectAsksForTheProfileShown() throws {
        let (repos, worktrees) = twoProjects()
        let loose = Repo(id: "np", name: "No Project", path: NoProject.path)
        let scratch = Worktree(id: "wn", repoId: loose.id, branch: "", path: NoProject.path)
        let rows: [(profiles: [Profile], shown: String, in: String, asks: String?)] = [
            ([], work.id, "wn", nil),
            ([work], work.id, "wn", work.id),
            ([work], Profile.defaultId, "wn", nil),
            ([work], work.id, "w1", nil)
        ]
        for row in rows {
            try withSidebar(
                repos: repos + [loose], worktrees: worktrees + [scratch], sessions: [],
                settings: try saved(row.profiles)
            ) { vc, _ in
                vc.app.arrangement.showProfile(row.shown)
                #expect(vc.app.arrangement.chatProfile(in: row.in) == row.asks, "\(row)")
            }
        }
    }

    /// The avatars' art starts where the project icons do, and the row ends as far over the window's edge as the editor
    /// area's card does.
    @Test func theAvatarsStandOnTheSidebarsGrid() async throws {
        let (repos, worktrees) = twoProjects()
        let (vc, o, window) = try sidebar(repos, worktrees, profiles: [work])
        defer { withExtendedLifetime(window) {} }
        await turn()
        vc.view.layoutSubtreeIfNeeded()
        let row = vc.profileRow, avatar = try #require(row.avatars.first)
        let cell = try #require(o.view(atColumn: 0, row: 0, makeIfNecessary: true))
        func images(_ v: NSView) -> [NSImageView] {
            ((v as? NSImageView).map { [$0] } ?? []) + v.subviews.flatMap(images)
        }
        let icon = try #require(images(cell).first { !$0.isHidden && $0.frame.width > 0 })
        let iconX = vc.view.convert(icon.bounds, from: icon).minX
        let art = try #require(avatar.image).size.width
        let place = vc.view.convert(avatar.bounds, from: avatar)
        #expect(place.midX - art / 2 == iconX)
        #expect(place.minY == Card.gap)
    }
}

/// A two-finger swipe sideways across the list steps once per gesture, the other way for the other direction, and a
/// scroll up and down steps nowhere.
@MainActor @Test func aSwipeAcrossTheListStepsOncePerGesture() throws {
    let scroll = SidebarScrollView()
    var told: [Int] = []
    scroll.swiped = { told.append($0) }
    func gesture(_ dx: Int32, _ dy: Int32) throws {
        for (phase, step) in [(Int64(1), Int32(0)), (2, 1), (2, 1), (2, 1), (2, 1), (4, 0)] {   // began, changed…, ended
            let cg = try #require(
                CGEvent(
                    scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy * step, wheel2: dx * step,
                    wheel3: 0))
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            scroll.scrollWheel(with: try #require(NSEvent(cgEvent: cg)))
        }
    }
    try gesture(-30, 0)
    #expect(told.count == 1)
    try gesture(30, 0)
    #expect(told.count == 2 && told[1] == -told[0])
    try gesture(2, -30)
    #expect(told.count == 2)
}

/// Moving a project with Profile ▸ moves it in the daemon, and a project added goes to the profile picked, or to the
/// one the sidebar lists.
@MainActor @Test func profileMenuMovesAProjectAndAddProjectUsesThePickedProfile() async throws {
    let rig = try await AppRig()
    defer { rig.done() }
    let app = rig.app
    app.connected = true
    let profiles = try saved([work])
    _ = try await rig.client.call(
        SettingsSet(key: SettingKeys.kelpProfiles.key, value: profiles[SettingKeys.kelpProfiles.key]))
    app.settings.apply(profiles)
    let vc = SidebarController(app: app)
    let moves = vc.profileMenu(rig.project)
    #expect(moves.items.map(\.state) == [.on, .off])
    moves.performActionForItem(at: 1)
    try await waitFor { !app.arrangement.projectProfiles.isEmpty }
    #expect(try await rig.client.call(RepoProfiles()) == [rig.project.id: work.id])
    #expect(vc.profileMenu(rig.project).items.map(\.state) == [.off, .on])

    func newRepo(_ name: String) throws -> String {
        let path = rig.root.appendingPathComponent(name).path
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        try Git.run(["init", "-q", "-b", "main"], cwd: path, remotes: .none)
        return path
    }
    let picked = try #require(await app.workbench.add(path: try newRepo("picked"), profile: work.id))
    app.arrangement.showProfile(Profile.defaultId)   // showing the project added listed its profile's
    #expect(
        Profile.picker(app.arrangement.profiles, picked: app.arrangement.shownProfile).pickedProfile
            == Profile.defaultId)
    let unpicked = try #require(await app.workbench.add(path: try newRepo("unpicked")))
    app.arrangement.showProfile(work.id)
    #expect(Profile.picker(app.arrangement.profiles, picked: app.arrangement.shownProfile).pickedProfile == work.id)
    let shown = try #require(await app.workbench.add(path: try newRepo("shown")))
    let bound = try await rig.client.call(RepoProfiles())
    #expect(bound[picked] == work.id && bound[unpicked] == nil && bound[shown] == work.id)
}
