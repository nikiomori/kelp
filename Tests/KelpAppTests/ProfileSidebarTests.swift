import AppKit
import Core
import DesignKit
import GitKit
import TestSupport
import Testing

@testable import KelpApp
@testable import KelpKit

// Kelp profiles in the window: the sidebar lists one profile's projects, with the profiles' marks at its foot, the
// title bar shows the profile's mark, and a project's menu moves it to another. With one profile none of it shows.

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
    _ repos: [Repo], _ worktrees: [Worktree], sessions: [Session] = [], profiles: [Profile] = [],
    settings: [String: JSONValue] = [:]
) throws -> (vc: SidebarController, o: NSOutlineView, window: NSWindow) {
    _ = testHome
    let app = AppModel(builtins: Builtins.all)
    app.settings.apply(try saved(profiles).merging(settings) { $1 })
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

/// Whether two colours draw the same in light and in dark (a profile's colour is made anew each time it's asked for).
@MainActor private func same(_ a: NSColor?, _ b: NSColor) -> Bool {
    [NSAppearance.Name.aqua, .darkAqua].allSatisfy { name in
        var drawn: (CGColor?, CGColor)?
        NSAppearance(named: name)?.performAsCurrentDrawingAppearance { drawn = (a?.cgColor, b.cgColor) }
        return drawn.map { $0.0 == $0.1 } ?? false
    }
}

/// A profile's avatar is round wherever it shows (menus, Settings' tiles, Usage), with its initials or with its icon:
/// the art's corners, which a project's rounded square fills, stay clear.
@MainActor @Test(arguments: [nil, "briefcase-business"]) func aProfilesAvatarIsRound(symbol: String?) throws {
    var profile = Profile(id: "p", name: "Side Project")
    profile.symbol = symbol
    let side = 32
    let rep = try #require(
        NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    profile.avatar.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
    NSGraphicsContext.restoreGraphicsState()
    func alpha(_ x: Int, _ y: Int) -> CGFloat { rep.colorAt(x: x, y: y)?.alphaComponent ?? 0 }
    #expect(alpha(side / 2, side / 2) > 0)
    #expect([alpha(3, 3), alpha(side - 4, 3), alpha(3, side - 4), alpha(side - 4, side - 4)] == [0, 0, 0, 0])
}

/// Every icon the picker offers is one Kelp ships, as a template for a button to tint, each a picture of its own.
@MainActor @Test func everyProfileIconIsShipped() throws {
    let names = Profile.icons.flatMap(\.names)
    #expect(names.count == 24 && Set(names).count == names.count)
    for name in names {
        let icon = try #require(Profile.icon(name), "\(name)")
        #expect(icon.isTemplate, "\(name)")
    }
    #expect(Profile.icon("no-such-icon") == nil)
}

/// A profile saved while its icons were SF Symbols shows the icon that took that symbol's place; one of today's names
/// reads as itself.
@MainActor @Test(arguments: [
    ("briefcase", "briefcase-business"), ("house", "house"), ("person", "user"), ("building.2", "building-2"),
    ("graduationcap", "graduation-cap"), ("star", "star"), ("heart", "heart"), ("leaf", "leaf"), ("zap", "zap")
])
func anIconSavedAsASymbolShowsItsLucideIcon(saved: String, shows: String) throws {
    var profile = Profile(id: "p", name: "Side")
    profile.symbol = saved
    #expect(profile.icon == shows)
    #expect(Profile.icon(shows) != nil)
}

/// In the switcher a mark is the profile's icon or initials alone, with no plate: the shown one and the line under it
/// in its profile's colour, the others grey until the pointer is on them, when they take theirs. Behind another window
/// the line goes faint.
@MainActor @Test(arguments: [true, false]) func theShownProfilesMarkAndLineAreInItsColour(front: Bool) throws {
    _ = testHome
    let app = AppModel(builtins: [])
    var briefcase = work
    briefcase.symbol = "briefcase-business"
    app.settings.apply(try saved([briefcase]))
    let row = ProfileRow(app: app)
    // Never shown, so never in front: a row in no window counts as in front.
    let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
    if !front { window.contentView?.addSubview(row) }
    defer { withExtendedLifetime(window) {} }
    let (personal, other) = (app.arrangement.profiles[0], app.arrangement.profiles[1])
    #expect(row.avatars.map { $0.image?.isTemplate } == [true, true])   // Personal's initials, Work's briefcase
    #expect(row.avatars.map(\.bare) == [true, true])
    let (shown, grey) = (row.avatars[0].tints, row.avatars[1].tints)
    #expect(same(shown?.rest, personal.hue.color) && same(shown?.hover, personal.hue.color))
    #expect(grey?.rest == .secondaryLabelColor && same(grey?.hover, other.hue.color))
    #expect(row.capsule.chosen === row.avatars[0])
    #expect(same(row.capsule.lineColor, front ? personal.hue.color : personal.hue.color.ink(.faint)))
}

/// The shown profile's name follows the avatars, cut short in a narrow sidebar, and left out when not even its first
/// letter fits beside the "+".
@MainActor @Test(arguments: [(280, "whole"), (124, "cut"), (96, "none")])
func theShownProfilesNameFollowsTheAvatars(width: CGFloat, shows: String) throws {
    _ = testHome
    let app = AppModel(builtins: [])
    app.settings.apply(try saved([work]))
    let row = ProfileRow(app: app)
    row.frame = NSRect(x: 0, y: 0, width: width, height: 40)
    row.layoutSubtreeIfNeeded()
    #expect(row.name.stringValue == "Personal")
    let whole = row.name.frame.width >= row.name.intrinsicContentSize.width
    #expect((row.name.isHidden ? "none" : whole ? "whole" : "cut") == shows)
    #expect(row.name.frame.maxX <= row.add.alignmentRect(forFrame: row.add.frame).minX)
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
            #expect(!vc.outline.endsAtLastRow)   // the list keeps its air over the blocks
            let items = try menu(vc, o, row: 0)
            #expect(items.item(withTitle: "Profile") == nil)
            vc.app.workbench.mainWorkspaceId = "w2"
            #expect(WindowBar(app: vc.app).profileIcon.isHidden)
        }
    }

    /// With two profiles the list shows one profile's projects. The row under it has the marks in the profiles'
    /// order, the line under the one shown; a click on another lists that one's and moves only the line, and a swipe
    /// steps back, as far as the first. The title bar shows the mark of the project on screen, and a project's
    /// Profile ▸ checks its own.
    @Test func withTwoProfilesTheSidebarListsOneProfilesProjects() async throws {
        let (repos, worktrees) = twoProjects()
        let (vc, o, window) = try sidebar(repos, worktrees, profiles: [work])
        defer { withExtendedLifetime(window) {} }
        let app = vc.app, row = vc.profileRow
        app.arrangement.projectProfiles = ["r2": work.id]
        await turn()
        #expect(listed(vc) == ["p:r1"])
        #expect(!row.isHidden)
        /// Where each avatar and the "+" stand in the row, laid out, and which avatars are on the plate.
        func places() -> [CGRect] {
            vc.view.layoutSubtreeIfNeeded()
            func buttons(_ view: NSView) -> [NSView] { view is IconButton ? [view] : view.subviews.flatMap(buttons) }
            return buttons(row).map { row.convert($0.bounds, from: $0) }
        }
        func lined() -> [Bool] { row.avatars.map { row.capsule.chosen === $0 } }
        #expect(row.avatars.map(\.toolTip) == ["Personal", "Work"])
        #expect(row.avatars.map { $0.accessibilityValue() as? Bool } == [true, false])
        #expect(row.name.stringValue == "Personal")
        #expect(lined() == [true, false])
        let before = places(), avatars = row.avatars
        #expect(before.count == 3)   // two avatars and "+"
        click(row.avatars[1])
        await turn()
        #expect(app.arrangement.shownProfile == work.id)
        #expect(listed(vc) == ["p:r2"])
        // The line moves, in Work's colour; the marks stay, where they were, in the profiles' order.
        #expect(row.avatars == avatars)
        #expect(row.avatars.map { $0.accessibilityValue() as? Bool } == [false, true])
        #expect(lined() == [false, true])
        #expect(same(row.capsule.lineColor, work.hue.color.ink(.faint)))   // faint: the window isn't in front
        #expect(row.name.stringValue == "Work")   // the name follows the list
        #expect(places() == before)
        let items = try menu(vc, o, row: 0)
        let profiles = try #require(items.item(withTitle: "Profile")?.submenu)
        #expect(profiles.items.map(\.title) == ["Personal", "Work"])
        #expect(profiles.items.map(\.state) == [.off, .on])
        app.workbench.mainWorkspaceId = "w2"
        let bar = WindowBar(app: app)
        #expect(!bar.profileIcon.isHidden && bar.profileIcon.toolTip == "Profile: Work")
        // Its mark with no plate, in its colour, as the switcher shows it.
        #expect(bar.profileIcon.image?.isTemplate == true && same(bar.profileIcon.contentTintColor, work.hue.color))
        #expect(bar.profileIcon.accessibilityLabel() == "Profile: Work")   // VoiceOver reads it, not "image"
        for _ in 0..<2 { app.arrangement.stepProfile(-1) }
        await turn()
        #expect(listed(vc) == ["p:r1"])
    }

    /// On a switch the list slides in whole: the rows of the profile left don't fade where they stood, nor do the new
    /// ones fade in, and the line glides to the mark clicked, taking its colour. A row that comes within a profile
    /// still fades in.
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
        click(row.avatars[1])
        await turn()
        #expect(listed(vc) == ["p:r2"])
        #expect(faded() == [] && ghosts() == 0)
        let glide = try #require(row.capsule.pill.animation(forKey: "position") as? CABasicAnimation)
        #expect((glide.fromValue as? NSValue)?.pointValue.x ?? 0 < row.capsule.pill.position.x)   // from Personal's
        #expect(row.capsule.pill.animation(forKey: "blend") != nil)   // taking Work's colour as it goes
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

    /// The marks start a gap in from where the list's cards do, where they stood in the capsule they had. Under a list
    /// scrolled to its end, the room over them, from the last card, is the room under them, to the line that starts
    /// the blocks: the step between two cards and that gap. The "+" stands in the blocks' column: its glyph ends a wide
    /// gap in from the edge, as theirs.
    @Test func theAvatarsStandOnTheSidebarsGrid() async throws {
        let repos = (0..<30).map { Repo(id: "r\($0)", name: "P\($0)", path: tmp().path) }
        let worktrees = repos.map { Worktree(id: "w" + $0.id, repoId: $0.id, branch: "main", path: $0.path) }
        let (vc, o, window) = try sidebar(
            repos, worktrees, profiles: [work], settings: [SettingKeys.projectColor.key: .string("card")])
        defer { withExtendedLifetime(window) {} }
        await turn()
        window.setContentSize(NSSize(width: 280, height: 600))   // the controller shrank it to its own size, none
        vc.view.layoutSubtreeIfNeeded()
        let clip = vc.scroll.contentView
        clip.scroll(to: NSPoint(x: 0, y: o.frame.height - clip.bounds.height))   // to the list's end
        NSAnimationContext.runAnimationGroup({ $0.duration = 0; vc.placeCards() }, completionHandler: nil)   // at rest
        let cards = o.subviews.filter { $0 is ProjectCard }.map { vc.view.convert($0.bounds, from: $0) }
            .sorted { $0.minY > $1.minY }
        let row = vc.profileRow, last = try #require(cards.last)
        let capsule = vc.view.convert(row.capsule.bounds, from: row.capsule)
        let line = vc.view.convert(row.bounds, from: row).minY
        #expect(capsule.minX == last.minX + Metrics.iconGap)
        let step = cards[cards.count - 2].minY - last.maxY, room = step + Metrics.iconGap
        #expect([last.minY - capsule.maxY, capsule.minY - line] == [room, room])
        #expect(row.add.alignmentRect(forFrame: row.add.frame).maxX == row.bounds.maxX - Metrics.gapWide)
        #expect(vc.outline.endsAtLastRow)
    }

    /// The avatars stand straight under the list, over every block of the sidebar (Machines, the plan limits) and the
    /// line that starts them.
    @Test func theProfilesStandBetweenTheListAndTheBlocks() async throws {
        let (repos, worktrees) = twoProjects()
        let (vc, _, window) = try sidebar(repos, worktrees, profiles: [work])
        defer { withExtendedLifetime(window) {} }
        vc.app.extensions.reload()   // the built-ins' blocks
        await turn()
        vc.view.layoutSubtreeIfNeeded()
        let blocks = try #require(vc.sections).arrangedSubviews
        #expect(blocks.count > 1)   // the built-ins' blocks are there to stand over
        #expect(blocks.firstIndex { $0 === vc.profileRow } == 0)
        let row = vc.view.convert(vc.profileRow.bounds, from: vc.profileRow)
        #expect(row.maxY == vc.view.convert(vc.scroll.bounds, from: vc.scroll).minY)
        for block in blocks.dropFirst() { #expect(vc.view.convert(block.bounds, from: block).maxY <= row.minY) }
    }

    /// On a switch the line glides from the mark it was under, blending into the next profile's colour; under Reduce
    /// Motion it jumps there in that colour.
    @Test func theLineGlidesOrJumpsUnderReduceMotion() async throws {
        for reduced in [false, true] {
            let (repos, worktrees) = twoProjects()
            Motion.pinned = reduced   // before the row is made: going behind another window blends the line too
            let (vc, _, window) = try sidebar(repos, worktrees, profiles: [work])
            window.orderFrontRegardless()   // a layer moves only in a window that is on screen
            defer {
                window.orderOut(nil)   // not closed: a window made in code releases itself when it closes
                Motion.pinned = nil
            }
            await turn()
            vc.view.layoutSubtreeIfNeeded()
            let row = vc.profileRow, line = row.capsule.pill
            click(row.avatars[1])
            await turn()
            let mark = row.capsule.convert(row.avatars[1].bounds, from: row.avatars[1])
            #expect(line.frame.midX == mark.midX && line.frame.minY == mark.minY, "\(reduced)")   // under Work's mark
            #expect((line.animation(forKey: "position") != nil) == !reduced, "\(reduced)")
            #expect((line.animation(forKey: "blend") != nil) == !reduced, "\(reduced)")
        }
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
