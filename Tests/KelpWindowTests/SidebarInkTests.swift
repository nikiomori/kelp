import AppKit
import Core
import DesignKit
import TestSupport
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// The sidebar in the terminal's ink: a chat's state in its name's colour and weight, a mark on its logo for the states
// that want you, a line under the row you're on and dotted ones under the chats in other panes, the projects spaced
// by whether they're open, and a hairline down each open parent.
private let atlas = Repo(id: "r1", name: "Atlas", path: "/tmp/kelp-ink-atlas")
private let home = Worktree(id: "w1", repoId: "r1", branch: "main", path: atlas.path)

private func chat(_ id: String, _ status: AgentStatus, unread: Bool = false, summary: String = "") -> Session {
    var session = Session(
        id: id, worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: status, title: "Chat \(id)")
    session.unread = unread
    session.summary = summary
    return session
}

/// The cell of row `row`, laid out.
@MainActor private func cell(_ vc: SidebarController, _ o: NSOutlineView, _ row: Int) throws -> SidebarCell {
    vc.view.layoutSubtreeIfNeeded()
    let cell = try #require(o.view(atColumn: 0, row: row, makeIfNecessary: true) as? SidebarCell)
    cell.layoutSubtreeIfNeeded()
    return cell
}

extension OneAtATime {
    /// Orange asks, red failed, grey is paused, and the rest is the ink; a working name shimmers. Only asking, failed
    /// and unseen done get a mark on the logo, which says they are new: their names are as light as the others. The line under an asking chat is its question alone.
    @Test(
        arguments: [
            (AgentStatus.waiting, true, "asks", AgentStatus.waiting, false),
            (.error, true, "failed", .error, false),
            (.working, false, "full", nil, true),
            (.done, true, "full", .done, false),
            (.done, false, "full", nil, false),
            (.paused, false, "dim", nil, false)
        ] as [(AgentStatus, Bool, String, AgentStatus?, Bool)])
    func aChatsNameSaysItsState(_ row: (AgentStatus, Bool, String, AgentStatus?, Bool)) throws {
        let (status, unread, ink, corner, shimmers) = row
        let session = chat("a", status, unread: unread, summary: "May I run npm test?")
        try withSidebar(repos: [atlas], worktrees: [home], sessions: [session]) { vc, o in
            let row = try cell(vc, o, 1)
            let inks = [
                "asks": SidebarInk.asks, "failed": SidebarInk.failed, "full": row.ink(.full), "dim": row.ink(.dim)
            ]
            #expect(row.nameInk == inks[ink])
            #expect(row.title.font == row.ink.font)
            #expect(row.face.mark.status == corner)
            #expect((row.title.layer?.mask != nil) == shimmers)
            if status == .waiting { #expect(row.ask.stringValue == "May I run npm test?") }
        }
    }

    /// A chat that has answered while its work still runs is blue with a glint, bold until it's read, with no mark, and
    /// calls nobody: it isn't among what wants you.
    @Test(arguments: [true, false])
    func anAnswerWhileWorkRunsIsABlueNameWithAGlint(unread: Bool) throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        var session = chat("a", .working, unread: unread)
        session.answered = true
        try withSidebar(repos: [atlas], worktrees: [home], sessions: [session]) { vc, o in
            let row = try cell(vc, o, 1)
            #expect(row.nameInk == SidebarInk.answered)
            #expect(row.title.font == (unread ? row.ink.news : row.ink.font))
            #expect(row.face.mark.status == nil)
            for look in [NSAppearance.Name.darkAqua, .aqua] {
                row.title.appearance = NSAppearance(named: look)
                row.update()
                let copy = row.title.glintCopy
                #expect((copy != nil) == (look == .darkAqua) && (row.title.layer?.mask == nil) == (copy != nil))
                #expect(copy == nil || copy?.stringValue == row.title.stringValue && copy?.font == row.title.font)
            }
            #expect(row.accessibilityLabel()?.contains("Answered, work still runs") == true)
            #expect(!session.wantsYou && AttentionQueue(vc.app).sessions.isEmpty)
        }
    }

    /// A working chat that stops to ask, fails or finishes with news has its new ink written into its name: the old
    /// name and a pen lie over it, and the new words show from the left. A chat that only stops gets its ink at once,
    /// and so does every change under Reduce Motion.
    @Test(
        arguments: [
            (AgentStatus.waiting, false, false, true),
            (.error, false, false, true),
            (.done, true, false, true),
            (.done, false, false, false),
            (.paused, false, false, false),
            (.waiting, false, true, false)
        ] as [(AgentStatus, Bool, Bool, Bool)])
    func aNewStateIsWrittenIntoTheName(_ row: (AgentStatus, Bool, Bool, Bool)) throws {
        let (status, unread, reduced, writes) = row
        Motion.pinned = reduced
        defer { Motion.pinned = nil }
        try withSidebar(repos: [atlas], worktrees: [home], sessions: [chat("a", .working)]) { vc, o in
            let name = try cell(vc, o, 1)
            #expect(name.shimmering && name.pen.layer.superlayer == nil)
            vc.app.sessions[0].status = status
            vc.app.sessions[0].unread = unread
            name.update()
            #expect(!name.shimmering)
            #expect((name.pen.layer.superlayer != nil) == writes)
            #expect((name.title.layer?.mask != nil) == writes)   // the new words show behind the pen
        }
    }

    /// A working chat that answers while its work still runs has the blue written in, by a blue pen, and the glint is
    /// there once the pen is done, on a dark ground and on a light one. A chat that was blue already isn't written
    /// again.
    @Test(arguments: [NSAppearance.Name.darkAqua, .aqua])
    func anAnswerWhileWorkRunsIsWrittenInInBlue(look: NSAppearance.Name) async throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        let (vc, o, window) = try makeSidebar(repos: [atlas], worktrees: [home], sessions: [chat("a", .working)])
        defer { withExtendedLifetime(window) {} }
        let name = try cell(vc, o, 1)
        name.title.appearance = NSAppearance(named: look)
        name.update()
        vc.app.sessions[0].answered = true
        name.update()
        #expect(name.pen.layer.superlayer != nil)
        #expect(name.pen.layer.sublayers?.last?.backgroundColor == SidebarInk.answered.cgColor)
        let reveal = name.title.layer?.mask
        #expect(reveal != nil && reveal?.name == nil)
        name.update()
        #expect(name.title.layer?.mask === reveal)   // news meanwhile doesn't cut the pen short
        let glints = { (name.title.glintCopy ?? name.title).layer?.mask }
        #expect(try await waitFor { name.pen.layer.superlayer == nil && glints()?.name == "shimmer" })
        name.update()
        #expect(name.pen.layer.superlayer == nil)
    }

    /// A working chat that has said nothing for minutes says for how long at the row's end, and its light is fainter
    /// but crosses at the same pace, on a dark ground and on a light one. News takes both away.
    @Test(arguments: [NSAppearance.Name.darkAqua, .aqua])
    func aQuietChatSaysHowLongItHasBeenQuiet(look: NSAppearance.Name) throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        var quiet = chat("a", .working)
        quiet.quietSince = Date(timeIntervalSinceNow: -7 * 60 - 5)
        try withSidebar(repos: [atlas], worktrees: [home], sessions: [quiet]) { vc, o in
            let name = try cell(vc, o, 1)
            name.title.appearance = NSAppearance(named: look)
            name.update()
            let lights = { name.title.layer?.mask?.sublayers?.first as? CAGradientLayer }
            /// How far the light's middle stands out from the words at its edge.
            let strength = {
                let inks = (lights()?.colors as? [CGColor] ?? []).map(\.alpha)
                return try CGFloat(#require(lights()).opacity)
                    * abs(#require(inks.first) - #require(inks.dropFirst(3).first))
            }
            let pass = { lights()?.animation(forKey: "shimmer")?.duration }
            #expect(name.trailing.stringValue == shortSpan(7 * 60) && !name.trailing.isHidden)
            let dozing = pass(), faint = try strength()
            #expect(dozing != nil && faint > 0)
            vc.app.sessions[0].quietSince = nil
            name.update()
            #expect(name.trailing.isHidden)
            #expect(pass() == dozing)
            #expect(try strength() > faint * 1.5)
        }
    }

    /// A chat a plan limit stopped is orange with its time, as a question is; told to go on at the reset it is grey, and
    /// put away it is a finished chat's.
    @Test func aLimitAsksUntilSomeoneSaysHowToGoOn() throws {
        var stopped = chat("a", .done)
        stopped.limitHit = LimitHit(kind: "5-hour", resets: "3:40pm")
        try withSidebar(repos: [atlas], worktrees: [home], sessions: [stopped]) { vc, o in
            let row = try cell(vc, o, 1)
            #expect(row.title.textColor == .textOrange && !row.trailing.stringValue.isEmpty)
            vc.app.sessions[0].continueAt = Date().addingTimeInterval(600)
            row.update()
            #expect(row.title.textColor == row.ink(.dim) && row.trailing.stringValue.isEmpty)
            vc.app.sessions[0].continueAt = nil
            vc.app.sessions[0].limitHit?.settled = true
            row.update()
            #expect(row.title.textColor == row.ink(.full))
        }
    }

    /// The row you're on has a solid line under its name, in the name's colour (a grey name turns to the ink with it)
    /// and faint while the window is behind another. A chat on screen in another pane has a dotted line, faint under a
    /// grey name. Other rows have none.
    @Test func theLineUnderANameMarksTheRowYoureOnAndTheChatsBesideIt() throws {
        Motion.pinned = true   // the line goes at once, not running out
        defer { Motion.pinned = nil }
        let sessions = [chat("a", .waiting, unread: true), chat("b", .paused), chat("c", .working)]
        try withSidebar(repos: [atlas], worktrees: [home], sessions: sessions) { vc, o in
            let asks = try cell(vc, o, 1), paused = try cell(vc, o, 2), other = try cell(vc, o, 3)
            #expect([asks, paused, other].allSatisfy { $0.underline.isHidden })
            paused.selected = true
            #expect(!paused.underline.isHidden && paused.underline.lineDashPattern == nil)
            #expect(paused.title.textColor == paused.ink(.full))   // the grey name in full ink
            #expect(paused.underline.strokeColor == paused.ink(.faint).cgColor)   // the test's window isn't key
            asks.onScreen = true
            other.onScreen = true
            #expect(!asks.underline.isHidden && asks.underline.lineDashPattern != nil)
            #expect(asks.underline.strokeColor == asks.ink(.other).cgColor)
            paused.selected = false
            paused.onScreen = true
            #expect(paused.title.textColor == paused.ink(.dim) && paused.underline.lineDashPattern != nil)
            #expect(paused.underline.strokeColor == paused.ink(.faint).cgColor)
            // The line is as wide as the name, under it.
            let name = paused.title.convert(paused.title.bounds, to: paused)
            let line = try #require(paused.underline.path?.boundingBox)
            #expect(abs(line.minX - name.minX - 2) < 0.5 && line.maxX <= name.maxX && line.maxY < name.midY)
            // The controller marks the chats the other panes show.
            vc.onScreen = ["c"]
            vc.refreshCell("a:c")
            let shown = try cell(vc, o, 3)
            #expect(shown.onScreen)
        }
    }

    /// An open project stands a step from the projects round it; folded ones follow each other with none. The list
    /// starts at its own inset and ends a step down.
    @Test func openProjectsStandAStepApartAndFoldedOnesFollowEachOther() throws {
        let repos = ["a", "b", "c", "d"].map { Repo(id: $0, name: $0.uppercased(), path: "/tmp/kelp-ink-\($0)") }
        let homes = repos.map { Worktree(id: "w" + $0.id, repoId: $0.id, branch: "main", path: $0.path) }
        let busy = Session(worktreeId: "wb", cwd: "/", command: "claude", agent: "claude", status: .idle, title: "B1")
        try withSidebar(repos: repos, worktrees: homes, sessions: [busy]) { vc, o in
            let tops = vc.roots.map { vc.pads($0).top }
            #expect(tops == [0, SidebarRowView.step, SidebarRowView.step, 0])
            let last = try #require(o.item(atRow: o.numberOfRows - 1) as? SidebarController.Node)
            #expect(vc.pads(last).bottom == SidebarRowView.step)
            #expect(vc.cards.isEmpty)   // no card under a project but in the Filled Card look
        }
    }

    /// A hairline runs down from an open project's icon to its last row.
    @Test func aHairlineRunsDownFromAnOpenParentsIcon() throws {
        let sessions = [chat("a", .idle), chat("b", .idle)]
        try withSidebar(repos: [atlas], worktrees: [home], sessions: sessions) { vc, o in
            vc.updateCard()
            let guide = try #require(vc.guides["p:r1"])
            let icon = o.frameOfCell(atColumn: 0, row: 0).minX + SidebarCell.lead + Metrics.iconSlot / 2
            #expect(abs(guide.frame.midX - icon) <= 0.5 && guide.frame.width == 1)
            #expect(guide.frame.minY == o.rect(ofRow: 0).maxY)
            let last = try #require(o.item(atRow: 2) as? SidebarController.Node)
            #expect(guide.frame.maxY == o.rect(ofRow: 2).maxY - vc.pads(last).bottom - Metrics.gapTight)
            vc.toggle(try #require(o.item(atRow: 0) as? SidebarController.Node))   // folded: nothing under it
            vc.updateCard()
            #expect(vc.guides.isEmpty)
        }
    }

    /// The rows take the terminal's colour and the system's font, at the chrome's row size, whatever the terminal's
    /// font is.
    @Test func theSidebarTakesTheTerminalsInk() throws {
        try withSidebar(
            repos: [atlas], worktrees: [home], sessions: [],
            settings: ["workbench.theme": .string("kelp.dark"), "terminal.fontFamily": .string("Menlo")]
        ) { vc, o in
            vc.app.themes.apply()
            #expect(SidebarInk.of(vc.app).fg == NSColor(hex: "#ececec"))
            vc.app.settings.apply(["workbench.theme": .string("nord"), "terminal.fontFamily": .string("Menlo")])
            vc.app.themes.apply()
            let ink = SidebarInk.of(vc.app)
            #expect(ink.fg == NSColor(hex: "#d8dee9"))
            #expect(ink.font == NSFont.ui(TextSize.row))
            let project = try cell(vc, o, 0)
            #expect(project.title.font == ink.font)   // a project's name is in the regular weight: bold is news
        }
    }

    /// A project with nothing in it is grey, its logo grey at half; one with a chat in it is in full ink, its logo as
    /// it is; and the quiet one you're on is in full ink too.
    @Test(arguments: [(false, false, true), (true, false, false), (false, true, false)])
    func aQuietProjectIsGrey(hasChat: Bool, onIt: Bool, grey: Bool) throws {
        try withSidebar(repos: [atlas], worktrees: [home], sessions: hasChat ? [chat("a", .working)] : []) { vc, o in
            let project = try cell(vc, o, 0)
            if onIt { project.selected = true }
            project.update()
            #expect((project.nameInk == project.ink(.dim)) == grey)
            #expect(project.icon.alphaValue == (grey ? 0.5 : 1))
            let logo = try #require(project.icon.image)
            #expect((logo === ProjectIcon.greyed(ProjectIcon.image(for: atlas.path, app: vc.app))) == grey)
        }
    }

    /// A project's colour glows round its icon while something is open in it or it is the one you're on. A quiet one
    /// glows only while its colour is being picked. The row lets the glow past its edge.
    @Test(arguments: [
        (false, false, false, false), (true, false, false, true), (false, true, false, true),
        (false, false, true, true)
    ])
    func aQuietProjectDoesntGlow(hasChat: Bool, onIt: Bool, picking: Bool, glows: Bool) throws {
        try withSidebar(
            repos: [atlas], worktrees: [home], sessions: hasChat ? [chat("a", .working)] : [],
            settings: ["workbench.sidebar.projectColor": "icon"]
        ) { vc, o in
            vc.app.arrangement.projectColors["r1"] = .blue
            if picking { vc.app.arrangement.colorPreview = ("r1", .blue) }
            let project = try cell(vc, o, 0)
            if onIt { project.selected = true }
            project.update()
            #expect((project.icon.shadow?.shadowColor != nil) == glows)
            #expect(o.rowView(atRow: 0, makeIfNecessary: true)?.clipsToBounds == false)
        }
    }

    /// No branch stands beside a project's name: its tooltip and its hover card say it after the folder, while it isn't
    /// the project's base.
    @Test(arguments: [("dev", true), ("main", false)])
    func aProjectsBranchIsOnItsCardNotItsRow(branch: String, said: Bool) throws {
        try withSidebar(repos: [atlas], worktrees: [home], sessions: []) { vc, o in
            let info = BranchInfo(current: branch, head: "abc1234", local: [], remote: [], merging: false)
            vc.app.land(GitEvent(worktree: "w1", branches: info))
            let project = try cell(vc, o, 0)
            project.update()
            let words = project.subviews.flatMap(\.subviews).compactMap { ($0 as? NSTextField)?.stringValue }
            #expect(words.contains("Atlas") && !words.contains { $0.contains(branch) })
            let place = vc.app.projectPlace(atlas) + (said ? " · branch \(branch)" : "")
            #expect(project.toolTip == place)
            #expect(CardModel(.project("r1"), app: vc.app)?.subtitle == place)
        }
    }

    /// No fill marks the row under the pointer: a quiet project's grey name comes up to full ink while the pointer is
    /// on it, while its right-click menu is open, and while a count over the list points at it, and goes back after.
    @Test(arguments: ["pointer", "menu", "count"])
    func aRowUnderThePointerRaisesItsName(by: String) throws {
        try withSidebar(repos: [atlas], worktrees: [home], sessions: []) { vc, o in
            let project = try cell(vc, o, 0)
            let row = try #require(o.rowView(atRow: 0, makeIfNecessary: true) as? SidebarRowView)
            project.update()
            #expect(project.title.textColor == project.ink(.dim))
            for on in [true, false] {
                switch by {
                case "pointer":
                    let event = try #require(
                        NSEvent.enterExitEvent(
                            with: on ? .mouseEntered : .mouseExited, location: .zero, modifierFlags: [], timestamp: 0,
                            windowNumber: 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
                    if on { row.mouseEntered(with: event) } else { row.mouseExited(with: event) }
                case "menu": row.menuTarget = on
                default: row.lit = on
                }
                #expect(project.title.textColor == project.ink(on ? .full : .dim))
            }
        }
    }
}

/// A quiet logo is grey whatever the screen's colours: white and blue came out violet on a wide-gamut one.
@MainActor
@Test(
    arguments: [CGColorSpace.sRGB, CGColorSpace.displayP3, CGColorSpace.extendedLinearSRGB].map { $0 as String })
func aQuietLogoIsGreyOnEveryScreen(space: String) throws {
    let colors: [NSColor] = [.white, .systemBlue, .systemIndigo, .systemTeal, .systemRed, .systemGreen]
    let logo = NSImage(size: NSSize(width: 16 * colors.count, height: 16), flipped: false) { _ in
        for (index, color) in colors.enumerated() {
            color.setFill()
            NSRect(x: 16 * index, y: 0, width: 16, height: 16).fill()
        }
        return true
    }
    let wide = space == CGColorSpace.extendedLinearSRGB as String
    let info =
        CGImageAlphaInfo.premultipliedLast.rawValue
        | (wide ? CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue : 0)
    let colorSpace = try #require(CGColorSpace(name: space as CFString))
    let screen = try #require(
        CGContext(
            data: nil, width: 2 * 16 * colors.count, height: 32, bitsPerComponent: wide ? 16 : 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: info))
    screen.scaleBy(x: 2, y: 2)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: screen, flipped: false)
    ProjectIcon.greyed(logo).draw(in: NSRect(origin: .zero, size: logo.size))
    NSGraphicsContext.restoreGraphicsState()
    let picture = try #require(screen.makeImage())
    let drawn = NSBitmapImageRep(cgImage: picture)
    for index in colors.indices {
        let dot = try #require(drawn.colorAt(x: 32 * index + 16, y: 16)?.usingColorSpace(.extendedSRGB))
        let parts = [dot.redComponent, dot.greenComponent, dot.blueComponent]
        #expect(parts.max()! - parts.min()! < 0.02, "\(colors[index]): \(parts)")
        #expect(dot.alphaComponent > 0.99)
    }
}

/// Chats outside any project, under the sidebar's last row.
@MainActor private var loose: Repo { Repo(id: "np", name: "Chats", path: NoProject.path) }
@MainActor private var looseHome: Worktree { Worktree(id: "wn", repoId: "np", branch: "main", path: NoProject.path) }

/// Atlas's second profile, when the sidebar has one.
private let work = Profile(id: "work", name: "Work")
/// Chats' row, in Chats' own list.
@MainActor private func chatsRow(_ vc: SidebarController) throws -> SidebarController.Node {
    try #require(vc.chats?.roots.first { $0.key == "p:np" })
}

/// A chat in Chats (`wn`) or in Atlas (`w1`), started in Work or not, by `agent`.
private struct BubbleChat: Sendable {
    var status: AgentStatus, worktree = "wn", work = false, agent = "claude"
}

extension OneAtATime {
    /// The Chats row's bubble is filled while a chat works under Chats, whatever its profile (Chats lists every
    /// profile's), or in a project of the profile on screen, and outlined otherwise: with no chats, with chats that
    /// rest, are paused, ask or are done, with work in another profile's project, and with a terminal at work.
    /// With profiles, the sidebar shows Personal and Atlas is Work's.
    @Test(
        arguments: [
            ([], false, false),
            ([.init(status: .done), .init(status: .paused)], false, false),
            ([.init(status: .waiting)], false, false),
            ([.init(status: .done), .init(status: .working)], false, true),
            ([.init(status: .working, worktree: "w1")], false, true),
            ([.init(status: .working, agent: Session.shellAgent)], false, false),
            ([.init(status: .working, worktree: "w1")], true, false),
            ([.init(status: .working, work: true)], true, true),
            ([.init(status: .working), .init(status: .done, work: true)], true, true)
        ] as [([BubbleChat], Bool, Bool)])
    fileprivate func theChatsBubbleFillsWhileAChatWorks(_ row: ([BubbleChat], Bool, Bool)) throws {
        let (chats, profiles, filled) = row, app = BareApp().app
        if profiles {
            app.settings.apply([
                SettingKeys.kelpProfiles.key: .array([try .from(Profile.personal), try .from(work)])
            ])
        }
        (app.repos, app.worktrees) = ([atlas, loose], [home, looseHome])
        if profiles { app.arrangement.projectProfiles = ["r1": work.id] }
        let sessions = chats.enumerated().map { i, chat in
            var session = Session(
                id: "c\(i)", worktreeId: chat.worktree, cwd: "/", command: chat.agent, agent: chat.agent,
                status: chat.status, title: "Chat \(i)")
            session.kelpProfile = chat.work ? work.id : nil
            return session
        }
        app.sessions = sessions
        #expect(SidebarCell.anyWorking(app.sessions, app) == filled)
    }

    /// A chat in a project that starts or stops work changes the bubble without the list being built again.
    @Test func theChatsBubbleFollowsItsChats() throws {
        var session = Session(
            id: "c", worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: .done, title: "Chat")
        try withSidebar(repos: [atlas, loose], worktrees: [home, looseHome], sessions: [session]) { vc, _ in
            let list = try #require(vc.chats), o = list.outline
            let chats = try cell(list, o, o.row(forItem: try chatsRow(vc)))
            #expect(chats.icon.image === NSImage.symbol("bubble.left"))
            session.status = .working
            vc.app.sessions = [session]
            list.sessionsChanged([session])
            #expect(chats.icon.image === NSImage.symbol("bubble.left.fill"))
        }
    }
}

extension OneAtATime {
    /// Chats' rows follow a new theme as the projects' do: a working chat's name, white on the dark theme, stayed white
    /// on the light one's panel, and was gone. With the theme left to Ghostty, they follow macOS's own switch.
    @Test(arguments: [("kelp.dark", "kelp.light"), ("ghostty", "ghostty")])
    func chatsNamesFollowTheTheme(dark: String, light: String) async throws {
        _ = NSApplication.shared
        let appearance = NSApp.appearance
        defer { NSApp.appearance = appearance }
        let chat = Session(
            worktreeId: "wn", cwd: NoProject.path, command: "claude", agent: "claude", status: .working, title: "Trip")
        let (vc, _, window) = try makeSidebar(
            repos: [loose], worktrees: [looseHome], sessions: [chat],
            settings: ["workbench.theme": .string(dark)])
        defer { withExtendedLifetime(window) {} }
        /// Paints the theme, as macOS looks then.
        func show(_ theme: String, _ look: NSAppearance.Name) {
            vc.app.settings.apply(["workbench.theme": .string(theme)])
            vc.app.themes.apply()
            if theme == "ghostty" { NSApp.appearance = NSAppearance(named: look) }
        }
        let list = try #require(vc.chats).outline
        list.layoutSubtreeIfNeeded()
        // The rows as they stand: asking for them to be made would make them in the new theme.
        func names() -> [CGFloat] {
            list.layoutSubtreeIfNeeded()
            return list.allSubviews(of: SidebarCell.self).compactMap { drawnInk($0.title)?.redComponent }
        }
        // The first look sets the text size too, which makes the rows again by itself: over before the switch.
        let first = list.allSubviews(of: SidebarCell.self).first
        show(dark, .darkAqua)
        #expect(try await waitFor(3) { list.allSubviews(of: SidebarCell.self).first !== first })
        #expect(try await waitFor(3) { !names().isEmpty && names().allSatisfy { $0 > 0.6 } })
        show(light, .aqua)
        #expect(try await waitFor(3) { !names().isEmpty && names().allSatisfy { $0 < 0.4 } })
    }
}
