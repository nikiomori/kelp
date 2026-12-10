import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import BuiltinRun
@testable import KelpKit

@MainActor private func find<Part: NSView>(_ type: Part.Type, in view: NSView) -> Part? {
    (view as? Part) ?? view.subviews.compactMap { find(type, in: $0) }.first
}

extension OneAtATime {
    /// A tab says a paused agent as its sidebar row does, with a dimmed icon and no mark, and an asking one with the
    /// mark in the icon's corner. In a pane without focus it fades with the others, where one that asks stays bright.
    /// VoiceOver hears the state after the title, and that a file has unsaved changes.
    @Test func aTabSaysPausedAndEditedWithoutGettingLouder() throws {
        Motion.pinned = true   // the fade is over at once
        defer { Motion.pinned = nil }
        let tab = TabButton()
        tab.stripDimmed = true
        let mark = try #require(find(StatusMark.self, in: tab)), row = try #require(find(NSStackView.self, in: tab))
        let face = try #require(find(AgentFace.self, in: tab))
        let cases: [(status: AgentStatus?, edited: Bool, marked: Bool, bright: Bool, said: String)] = [
            (.paused, false, false, false, "One, Paused"),
            (.waiting, false, true, true, "One, Needs your input"),
            (.idle, false, false, false, "One, Ready"),
            (nil, true, false, false, "One, Edited"),
            (nil, false, false, false, "One")
        ]
        for item in cases {
            let badge = item.status.map { TabBadge(status: $0) }
            tab.set(
                TabStrip.Item(id: "a", title: "One", toolTip: nil, edited: item.edited, badge: badge), selected: false,
                groupFocused: false)
            #expect((mark.alphaValue == 1 && !mark.isHidden) == item.marked, "\(item.said)")
            #expect((row.alphaValue == 1) == item.bright, "\(item.said)")
            #expect((face.alphaValue < 1) == (item.status == .paused), "\(item.said)")
            #expect(tab.accessibilityLabel() == item.said)
        }
    }
}

extension OneAtATime {
    /// The tabs' row grows with Settings › Appearance › Text size, a strip already built too, and is as it was for normal
    /// text. A capsule in the window bar grows as well, but leaves 2 pt of the title bar above it and below it.
    @Test func theTabsAndTheBarsCapsulesGrowWithTheText() {
        defer { TextSize.apply(nil) }
        let strip = TabStrip()
        strip.set([TabStrip.Item(id: "a", title: "One", toolTip: nil)], selected: "a")
        func heights(_ row: TabStrip) -> [CGFloat] { [row.fittingSize.height, row.buttons[0].fittingSize.height] }
        #expect(heights(strip) == [40, 28] && ChipCapsule().fittingSize.height == 22)
        strip.low = true
        #expect(heights(strip) == [32, 24])
        strip.low = false
        for size in ["large", "larger"] {
            TextSize.apply(size)
            strip.restyle()   // as the editor area does when the setting changes
            let grown = heights(strip), fresh = TabStrip()
            fresh.set([TabStrip.Item(id: "a", title: "One", toolTip: nil)], selected: "a")
            #expect(grown[0] > 40 && grown[1] > 28 && grown == heights(fresh), "\(size)")
            let capsule = ChipCapsule().fittingSize.height
            #expect(capsule > 22 && capsule <= WindowBar.height - 4, "\(size)")
        }
        TextSize.apply(nil)
        strip.restyle()
        #expect(heights(strip) == [40, 28])
    }
}

/// A muted agent's or terminal's tab shows the grey bell a muted row shows, and VoiceOver hears it: while the session's
/// own mute, or its workspace's or project's, lasts. A tab on screen takes it when the mute comes.
@MainActor
@Test(arguments: [
    ("own", false, true), ("workspace", false, true), ("", false, false), ("ran out", false, false),
    ("own", true, true), ("workspace", true, true), ("", true, false)
])
func aMutedSessionsTabShowsTheBellItsRowDoes(muted: String, terminal: Bool, bell: Bool) async throws {
    let app = AppModel()
    let session = Session(
        worktreeId: "w", cwd: "/", command: terminal ? "zsh" : "claude", agent: terminal ? nil : "claude",
        status: .working)
    app.upsert(session)
    let area = EditorArea(app: app, workspaceId: "w")
    area.reconcile()
    func tab() -> TabButton? { area.groupViews.values.first?.strip.buttons.first }
    #expect(try #require(tab()).item?.muted == false)
    let ids = ["own": session.id, "workspace": "w", "ran out": session.id]
    if let id = ids[muted] {
        app.arrangement.mute([id], until: muted == "ran out" ? Date().addingTimeInterval(-1) : Mutes.forever)
    }
    #expect(try await waitFor { tab()?.item?.muted == bell })
    #expect(tab()?.accessibilityLabel()?.contains("Notifications muted") == bell)
}

/// A terminal's or an agent's tab starts its menu with Mute Notifications, which mutes it for the time picked, as the
/// agent's row does. Then the menu offers Unmute there, which ends the mute.
@MainActor @Test(arguments: [true, false]) func aSessionsTabMutesItAndUnmutesIt(terminal: Bool) throws {
    _ = NSApplication.shared   // a menu item's action goes through NSApp
    let app = AppModel()
    let session = Session(
        worktreeId: "w", cwd: "/", command: terminal ? "zsh" : "claude",
        agent: terminal ? Session.shellAgent : "claude", status: .idle)
    app.upsert(session)
    @MainActor func menu() -> NSMenu {
        let m = NSMenu()
        AgentActions(app).addSessionItems(to: m, session.id) {}   // what the tab's menu shows (`SessionTab.menu`)
        return m
    }
    #expect(menu().items.first?.title == "Mute Notifications")
    let times = try #require(menu().items.first?.submenu)
    #expect(times.items.map(\.title) == ["For 1 Hour", "For Today", "Until I Unmute"])
    times.performActionForItem(at: 2)
    #expect(app.arrangement.mutedUntil([session.id]) == Mutes.forever)
    let muted = menu()
    #expect(muted.items.first?.title == "Unmute Notifications")
    muted.performActionForItem(at: 0)
    #expect(!Mutes.isMuted(session, in: app))
}

/// A window laid out round where the pointer is now, `at` its point under the pointer, never shown: what's under a
/// pointer that stays still.
@MainActor private func underThePointer(_ view: NSView, size: NSSize, at point: NSPoint) -> NSWindow {
    let pointer = NSEvent.mouseLocation
    let window = NSWindow(
        contentRect: NSRect(origin: NSPoint(x: pointer.x - point.x, y: pointer.y - point.y), size: size),
        styleMask: [.borderless], backing: .buffered, defer: true)
    window.contentView = view
    view.layoutSubtreeIfNeeded()
    return window
}

@MainActor private func enter(_ view: NSView) {
    let event = NSEvent.enterExitEvent(
        with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
        eventNumber: 0, trackingNumber: 0, userData: nil)
    if let event { view.mouseEntered(with: event) }
}

extension OneAtATime {
    /// The title bar's buttons are the squares icon buttons are in every other bar, Back and Forward two of them
    /// `iconGap` apart. The cup is one in each of its states, so the search doesn't move when it changes.
    @Test func theTitleBarsButtonsAreTheSquaresOfEveryBar() {
        _ = testHome
        let bar = WindowBar(app: AppModel(builtins: []))
        bar.frame = NSRect(x: 0, y: 0, width: 1000, height: WindowBar.height)
        bar.layoutSubtreeIfNeeded()
        let square = IconButton(.symbol("gear", "Settings"), tip: "Settings") {}.fittingSize
        let toggle = NSButton.titlebar("sidebar.left", "Sidebar", tip: "Show or hide the sidebar")
        var cases: [(name: String, size: NSSize)] = [
            ("Back", bar.back.frame.size), ("Forward", bar.forward.frame.size),
            ("Side by Side", bar.sideBySide.fittingSize), ("panel toggle", toggle.fittingSize)
        ]
        for mode in ["off", "working", "always"] {
            bar.showAwake(mode)
            cases.append(("cup, \(mode)", bar.awake.fittingSize))
        }
        for item in cases { #expect(item.size == square, "\(item.name)") }
        #expect(bar.forward.frame.minX - bar.back.frame.maxX == Metrics.iconGap)
    }

    /// The cup is orange only while the Mac stays awake for good, the one state that doesn't end by itself; else it
    /// is in the title bar's label colour.
    @Test(
        arguments: [
            ("always", NSColor.systemOrange), ("working", nil), ("agents", nil), ("off", nil)
        ] as [(String, NSColor?)])
    func theCupIsOrangeOnlyWhileAwakeForGood(mode: String, tint: NSColor?) {
        _ = testHome
        let bar = WindowBar(app: AppModel(builtins: []))
        bar.showAwake(mode)
        #expect(bar.awake.contentTintColor == tint)
    }

    /// A full strip scrolled under a pointer that stays still: the tab that went from under it loses its hover (fill
    /// and ✕), and the one that came under it has it.
    @Test func tabsScrolledUnderAStillPointerFollowIt() throws {
        let strip = TabStrip()
        strip.set(
            (1...12).map { TabStrip.Item(id: "\($0)", title: "A tab with a long name \($0)", toolTip: nil) },
            selected: "1")
        let window = underThePointer(strip, size: NSSize(width: 400, height: 40), at: NSPoint(x: 100, y: 20))
        func pointed() -> TabButton? {
            strip.buttons.first { $0.bounds.contains($0.convert(window.mouseLocationOutsideOfEventStream, from: nil)) }
        }
        let first = try #require(pointed())
        first.followPointer()
        #expect(first.hover)
        let clip = try #require(first.enclosingScrollView?.contentView)
        clip.scroll(to: NSPoint(x: clip.bounds.minX + first.frame.width * 2, y: clip.bounds.minY))
        let next = try #require(pointed())
        #expect(next !== first && next.hover && !first.hover)
    }

    /// The new-agent button's logo takes its colour under the pointer in a fade, with the fill coming in under it.
    @Test func theNewAgentLogoFadesToItsColour() throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        let segment = CapsuleSegment(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
        let colour = try #require(NSImage(systemSymbolName: "sparkle", accessibilityDescription: nil))
        let grey = try #require(NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil))
        segment.show(colour, atRest: grey)
        enter(segment)
        #expect(segment.image === colour)
        #expect(segment.layer?.animation(forKey: kCATransition) != nil)
    }

    /// Switching panels, the icon that's chosen brightens, and the one left greys, over the time the pill under them
    /// takes to glide from one to the other.
    @Test func aChosenPanelIconBrightensAsThePillGlides() throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        let icons = [PanelIcon("doc", "Files"), PanelIcon("magnifyingglass", "Search")]
        let row = CapsuleStack(views: icons)
        row.spacing = 0
        let window = underThePointer(row, size: NSSize(width: 80, height: 28), at: .zero)
        row.chosen = icons[0]
        icons[0].state = .on
        row.layoutSubtreeIfNeeded()
        row.chosen = icons[1]
        icons[0].state = .off
        icons[1].state = .on
        let glide = try #require(row.layer?.sublayers?.compactMap { $0.animation(forKey: "position") }.first)
        for icon in icons {
            #expect(icon.layer?.animation(forKey: kCATransition)?.duration == glide.duration, "\(icon.toolTip ?? "")")
        }
        _ = window
    }

    /// The Side by Side button goes in a fade, as the bar's other buttons do, when the agents it tiles drop below two,
    /// and comes back from where its fade got to.
    @Test func sideBySideFadesOutWithTheSecondAgent() async throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        _ = testHome
        let app = AppModel(builtins: [])
        let agents = ["a", "b"].map {
            Session(id: $0, worktreeId: "w", cwd: "/", command: "claude", agent: "claude", status: .working)
        }
        app.sessions = agents
        app.workbench.mainWorkspaceId = "w"
        let bar = WindowBar(app: app)
        let window = underThePointer(bar, size: NSSize(width: 1000, height: WindowBar.height), at: .zero)
        /// The button as the bar's `track` left it: read on the same turn of the main queue, before its fade ends.
        func shown(after sessions: [Session]) async -> (hidden: Bool, alpha: CGFloat) {
            app.sessions = sessions
            return await withCheckedContinuation { read in
                DispatchQueue.main.async {
                    read.resume(returning: (bar.sideBySide.isHidden, bar.sideBySide.alphaValue))
                }
            }
        }
        await mainActorTurns()
        #expect(!bar.sideBySide.isHidden && bar.sideBySide.alphaValue == 1)
        let fading = await shown(after: [agents[0]])
        #expect(!fading.hidden && fading.alpha == 0)   // still there, fading
        let back = await shown(after: agents)
        #expect(!back.hidden && back.alpha == 1)
        _ = await shown(after: [agents[0]])
        try await waitFor { bar.sideBySide.isHidden }   // gone once faded
        _ = window
    }
}

/// Pull and Push get their arrows and counts after the bar is made, and their squares still stand `iconGap` apart, as
/// ⋯'s does after Push. Spaced once, while they were empty, the arrows stood 2 pt apart and the squares overlapped.
@MainActor @Test func iconButtonsStayApartWhenTheirTitlesChange() {
    let pull = IconButton(nil, tip: "Pull") {}, push = IconButton(nil, tip: "Push") {}
    let more = IconButton(.symbol("ellipsis.circle"), tip: "More Actions") {}
    let bar = Bar.panel([NSTextField(labelWithString: "main")], [pull, push, more])
    bar.frame = NSRect(x: 0, y: 0, width: 300, height: Metrics.panelHeader)
    bar.layoutSubtreeIfNeeded()
    let cases: [(pull: Int?, push: Int?)] = [(nil, 219), (3, 12), (nil, nil)]
    for row in cases {
        for (button, arrow, count) in [(pull, "arrow.down", row.pull), (push, "arrow.up", row.push)] {
            button.attributedTitle = .signed(arrow, count, size: TextSize.row, color: .labelColor)
            button.imagePosition = .noImage
        }
        bar.layoutSubtreeIfNeeded()
        // Within half a point, as a 1x screen (CI's) places them: 1.5 pt apart there, never overlapping.
        #expect(abs(push.frame.minX - pull.frame.maxX - Metrics.iconGap) <= 0.5, "\(row): \(pull.frame) \(push.frame)")
        #expect(abs(more.frame.minX - push.frame.maxX - Metrics.iconGap) <= 0.5, "\(row): \(push.frame) \(more.frame)")
    }
}

/// Terminals that read the same in the window add the folder their shell ran the command in, “npm run dev — web”, up
/// a level while the last parts are the same: not a lone one, not two in one folder, not a name set by hand, not a name
/// that is the folder, and not two a port already tells apart. A row is the window's terminals: "name @folder" runs the
/// command it is named after in that folder, "!name" was named by hand, ":port" is the port its tab shows.
@Test(
    arguments: [
        (["npm run dev @/p/web", "npm run dev @/p/api", "zsh"], ["web", "api", nil]),
        (["npm run dev @/p/web", "zsh"], [nil, nil]),
        (["npm run dev @/p/web", "npm run dev @/p/web"], [nil, nil]),
        (["!npm run dev @/p/web", "npm run dev @/p/api"], [nil, "api"]),
        (["web", "web"], [nil, nil]),
        (["npm run dev @/p/web :5173", "npm run dev @/p/api :5174"], [nil, nil]),
        (["npm run dev @/p/web :5173", "npm run dev @/p/api :5173"], ["web", "api"]),
        (["npm run dev @/p/apps/web", "npm run dev @/p/examples/web"], ["apps/web", "examples/web"]),
        (["npm run dev @/p/a/web", "npm run dev @/p/b/web", "npm run dev @/p/api"], ["a/web", "b/web", "api"])
    ] as [([String], [String?])])
@MainActor func terminalsThatReadAlikeAddTheirFolders(terminals: [String], folders: [String?]) {
    var ports: [String: Int] = [:]
    let sessions = terminals.enumerated().map { i, row in
        var words = row.split(separator: " ").map(String.init)
        let port = words.last?.hasPrefix(":") == true ? Int(words.removeLast().dropFirst()) : nil
        let dir = words.last?.hasPrefix("@") == true ? String(words.removeLast().dropFirst()) : nil
        let byHand = row.hasPrefix("!")
        let title = String(words.joined(separator: " ").drop { $0 == "!" })
        var session = Session(id: "t\(i)", cwd: "/p", command: "zsh", title: title, titleManual: byHand)
        if let dir { session.shellCommand = ShellCommand(line: byHand ? "vim" : title, started: Date(), dir: dir) }
        ports[session.id] = port
        return session
    }
    let found = EditorArea.folders(sessions) { ports[$0.id] }
    #expect(sessions.map { found[$0.id] } == folders)
}

extension OneAtATime {
    /// Two terminals running one command in two folders show the folder on their tabs, in any pane of the window.
    @Test func aTerminalsTabShowsItsFolderBesideANamesake() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        _ = NSApplication.shared
        rig.app.extensions.reload()
        let area = EditorArea(app: rig.app, workspaceId: rig.workspace.id)
        area.arrangedByHand()
        let sessions = ["web", "api"].map { folder in
            var session = Session(
                id: folder, worktreeId: rig.workspace.id, cwd: rig.repo, command: "zsh", title: "npm run dev")
            session.shellCommand = ShellCommand(line: "npm run dev", started: Date(), dir: rig.repo + "/" + folder)
            return session
        }
        rig.app.sessions += sessions
        let tabs = sessions.map { session in
            area.layout.tab(uri: TabURI.session(session.id)) ?? area.layout.add(TabURI.session(session.id))
        }
        let item = area.runLook(.init(id: tabs[1].id, title: "npm run dev", icon: nil, toolTip: nil), tabs[1])
        #expect(item.title == "npm run dev" && item.folder == "api")
        // ⌘P's row of the terminal shows the same folder after its name.
        let main = MainWindowController(app: rig.app)
        defer { withExtendedLifetime(main) {} }
        main.showWorkspace(rig.workspace.id)
        let shown = try #require(main.editors.current)
        sessions.forEach { shown.open(TabURI.session($0.id)) }
        let palette = QuickOpen(app: rig.app)
        palette.collect()
        let rows = palette.all.filter { $0.kind == "Terminal" }
        #expect(rows.map(\.title) == ["npm run dev", "npm run dev"] && rows.map(\.folder) == ["web", "api"])
    }
}

/// The end of a folder that tells it apart: its last part, then up a level while another ends the same way; a folder in
/// home from "~". A row is the folders and what each shows.
@Test(arguments: [
    (["/p/web", "/p/api"], ["web", "api"]),
    (["/p/apps/web", "/p/examples/web"], ["apps/web", "examples/web"]),
    (["/r/src/auth", "/r/test/auth", "/r/lib"], ["src/auth", "test/auth", "lib"]),
    (["/a/web", "/x/a/web"], ["a/web", "x/a/web"]),
    ([NSHomeDirectory(), NSHomeDirectory() + "/web"], ["~", "web"])
])
@MainActor func aFoldersEndGoesUpUntilItDiffers(dirs: [String], shown: [String]) {
    #expect(EditorArea.tails(dirs) == shown)
}

/// Two files with one name in a pane add their folders, up until they differ; a lone name and a tab named otherwise add
/// nothing.
@MainActor @Test func namesakeFilesAddTheFolderThatTellsThemApart() {
    let paths = ["/r/src/auth/index.ts", "/r/test/auth/index.ts", "/r/README.md"]
    var layout = WorkspaceLayout()
    let tabs = paths.map { layout.add(TabURI.file($0)) }
    let items = zip(tabs, paths).map { tab, path in
        TabStrip.Item(id: tab.id, title: (path as NSString).lastPathComponent, icon: nil, toolTip: nil)
    }
    let shown = EditorArea.disambiguated(items, tabs)
    #expect(shown.map(\.title) == ["index.ts", "index.ts", "README.md"])
    #expect(shown.map(\.folder) == ["src/auth", "test/auth", nil])
}

/// The folder after a name is drawn in the secondary colour, the name in the tab's own.
@MainActor @Test func aTabsFolderIsDimmed() {
    let tab = TabButton()
    tab.set(
        TabStrip.Item(id: "a", title: "npm run dev", icon: nil, toolTip: nil, folder: "apps/web"), selected: true,
        groupFocused: true)
    let title = tab.subviews.flatMap { [$0] + $0.subviews }.compactMap { $0 as? NSTextField }
        .first { $0.stringValue == "npm run dev — apps/web" }
    let text = title?.attributedStringValue
    #expect(text?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .labelColor)
    #expect(text?.attribute(.foregroundColor, at: 13, effectiveRange: nil) as? NSColor == .secondaryLabelColor)
}
