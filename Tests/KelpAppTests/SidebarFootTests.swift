import AppKit
import Core
import CoreMachines
import CoreUsage
import DesignKit
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@testable import BuiltinMachines
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// The blocks under the sidebar's list (Machines, the plan limits) stand on the list's columns. What they draw is read
// from their pixels and set against where a project's row puts its icon, its name and its last mark.

private let atlas = Repo(id: "r1", name: "Atlas", path: "/tmp/kelp-foot-atlas")
private let home = Worktree(id: "w1", repoId: "r1", branch: "main", path: atlas.path)

/// Where a project's row puts its icon's centre, its name and the end of its last mark, from the sidebar's left.
private struct Columns { var icon: CGFloat, name: CGFloat, end: CGFloat }

@MainActor private func columns(_ vc: SidebarController, _ o: NSOutlineView) throws -> Columns {
    let cell = try #require(o.view(atColumn: 0, row: 0, makeIfNecessary: true) as? SidebarCell)
    cell.layoutSubtreeIfNeeded()
    let root = vc.view
    let icon = root.convert(cell.icon.bounds, from: cell.icon)
    let title = root.convert(cell.title.alignmentRect(forFrame: cell.title.frame), from: cell.title.superview)
    return Columns(icon: icon.midX, name: title.minX, end: root.convert(cell.bounds, from: cell).maxX)
}

/// What a view draws, read from its pixels, in points from its top left.
@MainActor private struct Ink {
    let rep: NSBitmapImageRep
    let scale: CGFloat
    init(_ view: NSView) throws {
        view.layoutSubtreeIfNeeded()
        // At 2x on any Mac: CI's runners draw at 1x, where a pixel is as wide as the half point that's checked.
        scale = 2
        let rep = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * scale),
                pixelsHigh: Int(view.bounds.height * scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: rep)
        self.rep = rep
    }
    private func alpha(_ x: Int, _ y: Int) -> CGFloat { rep.colorAt(x: x, y: y)?.alphaComponent ?? 0 }

    /// The middle of each hairline drawn across the view, from the top.
    var hairlines: [CGFloat] {
        let across = (0..<rep.pixelsHigh).filter { y in
            (0..<rep.pixelsWide).count(where: { alpha($0, y) > 0.02 }) > rep.pixelsWide * 9 / 10
        }
        var lines: [[Int]] = []
        for y in across {
            if let last = lines.last?.last, last == y - 1 {
                lines[lines.count - 1].append(y)
            } else {
                lines.append([y])
            }
        }
        return lines.map { CGFloat($0.first! + $0.last! + 1) / 2 / scale }
    }

    /// The ink between `top` and `bottom` from left to right, as one rect for each run of columns with ink, split
    /// where more than 2.5 pt of columns have none (a word's letters stay one run).
    func runs(_ top: CGFloat, _ bottom: CGFloat) -> [CGRect] {
        let rows = Int((top * scale).rounded())..<min(rep.pixelsHigh, Int((bottom * scale).rounded()))
        var runs: [(from: Int, to: Int, top: Int, bottom: Int)] = []
        for x in 0..<rep.pixelsWide {
            let inked = rows.filter { alpha(x, $0) > 0.3 }
            guard let first = inked.first, let last = inked.last else { continue }
            if let run = runs.last, CGFloat(x - run.to) <= 3 * scale {
                runs[runs.count - 1] = (run.from, x, min(run.top, first), max(run.bottom, last))
            } else {
                runs.append((x, x, first, last))
            }
        }
        return runs.map {
            CGRect(
                x: CGFloat($0.from) / scale, y: CGFloat($0.top) / scale, width: CGFloat($0.to - $0.from + 1) / scale,
                height: CGFloat($0.bottom - $0.top + 1) / scale)
        }
    }
}

/// Where `view`, alone and at its own size, draws inside its frame: a glyph's or an icon's own margins.
@MainActor private func inkAlone(_ view: some View) throws -> (rect: CGRect, size: CGSize) {
    let host = NSHostingView(rootView: view.fixedSize())
    host.frame.size = host.fittingSize
    let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: true)   // never shown
    window.contentView?.addSubview(host)
    let ink = try Ink(host)
    let run = try #require(ink.runs(0, host.bounds.height).reduce(nil) { $0?.union($1) ?? $1 })
    return (run, host.bounds.size)
}

@MainActor private func near(_ a: CGFloat, _ b: CGFloat, _ what: String) {
    #expect(abs(a - b) <= 0.5, "\(what) is at \(a), the sidebar's column at \(b)")
}

/// A running Linux machine, with an agent running a command in it.
private func machine() -> VMInfo {
    var info = VMInfo(
        machine: VMMachine(name: "dev", image: "ubuntu", cpus: 2, memoryMiB: 2048, diskGiB: 20, user: "kelp"),
        state: .running)
    info.sessions = ["s1"]
    return info
}

extension OneAtATime {
    /// A line stands over the blocks that ask for one while they show something, at their own top; Machines goes on
    /// from Chats above it with none.
    @Test func theFootHasALineOverTheBlocksThatAskForOne() throws {
        try withSidebar(repos: [atlas], worktrees: [home], sessions: []) { vc, _ in
            let foot = try #require(vc.sections as? SidebarFoot)
            foot.arrangedSubviews.forEach { $0.removeFromSuperview() }
            vc.view.layoutSubtreeIfNeeded()
            #expect(foot.lines.isEmpty)
            let blocks = (0..<3).map { _ in NSView() }
            for block in blocks {
                block.heightAnchor.constraint(equalToConstant: 30).isActive = true
                foot.addArrangedSubview(block)
                block.widthAnchor.constraint(equalTo: foot.widthAnchor).isActive = true
            }
            foot.lined = [blocks[1], blocks[2]]
            vc.view.layoutSubtreeIfNeeded()
            #expect(try Ink(foot).hairlines == [30, 60].map { $0 + Metrics.hairline / 2 })
            blocks[1].isHidden = true
            vc.view.layoutSubtreeIfNeeded()
            #expect(try Ink(foot).hairlines == [30 + Metrics.hairline / 2])
        }
    }

    /// With nothing to count, Add Project stands on the rows' columns, not at the card's edge, which its corner curves
    /// away from.
    @Test func addProjectStandsOnTheRowsColumns() throws {
        try withSidebar(repos: [atlas], worktrees: [home], sessions: []) { vc, o in
            vc.app.settings.apply([SettingKeys.projectsBar.key: .bool(false)])
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            vc.view.layoutSubtreeIfNeeded()
            let column = try columns(vc, o)
            let add = try #require(vc.view.subviews.compactMap { $0 as? IconButton }.first { !$0.title.isEmpty })
            let glyph = try #require(try Ink(add).runs(0, add.bounds.height).first)
            #expect(abs(add.frame.minX + glyph.midX - column.icon) <= 1.5, "\(add.frame) \(glyph), \(column)")
        }
    }

    /// Chats' row stands in the middle between the line over it and what is under it.
    @Test func chatsStandsInTheMiddleOfItsBlock() throws {
        let loose = Repo(id: "r0", name: "No Project", path: NoProject.path)
        let desk = Worktree(id: "w0", repoId: "r0", branch: "", path: loose.path)
        try withSidebar(repos: [loose, atlas], worktrees: [desk, home], sessions: []) { vc, _ in
            let chats = try #require(vc.chats)
            vc.view.layoutSubtreeIfNeeded()
            let cell = try #require(chats.outline.view(atColumn: 0, row: 0, makeIfNecessary: true))
            let row = chats.view.convert(cell.bounds, from: cell), room = chats.view.bounds.height - Metrics.hairline
            #expect(room == TextSize.of(chats.rowBase) + 2 * Metrics.gapTight)
            #expect(abs(row.midY - (chats.view.isFlipped ? Metrics.hairline : 0) - room / 2) <= 0.5, "\(row)")
        }
    }

    /// The Machines heading has its chevron centred on the projects' icons, its title where their names start and its
    /// + where their last mark ends; folded, its marks stand in the middle of its title. Each
    /// machine's mark is centred on the icons too, its name starts on the names' line and its agents end on the last
    /// marks' line.
    @Test func theMachinesBlockStandsOnTheSidebarsColumns() throws {
        let claude = Session(id: "s1", worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: .idle)
        defer { UserDefaults.standard.removeObject(forKey: "machines.folded") }
        UserDefaults.standard.set(false, forKey: "machines.folded")
        try withSidebar(repos: [atlas], worktrees: [home], sessions: [claude]) { vc, o in
            vc.app.extensions.reload()   // the built-ins' blocks, Machines among them
            vc.makeSections()
            vc.app.land(MachinesEvent(machines: [machine()]))
            vc.view.frame.size.width = 280
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            vc.view.layoutSubtreeIfNeeded()
            let column = try columns(vc, o)
            let block = try #require(vc.sections?.arrangedSubviews.first { $0 is NSHostingView<MachinesView> })
            // It goes on from Chats, with no line between them; what comes after it has one.
            let foot = try #require(vc.sections as? SidebarFoot)
            #expect(foot.arrangedSubviews.first === block && !foot.lined.contains(block) && !foot.lined.isEmpty)
            let left = vc.view.convert(block.bounds, from: block).minX
            var ink = try Ink(block)
            #expect(ink.hairlines.isEmpty)   // its line is the foot's to draw
            // The chevron, the title and the + (the heading's first 30 pt).
            let heading = ink.runs(0, 30)
            try #require(heading.count == 3, "\(heading)")
            let title = try inkAlone(Text("Machines").sectionTitle().fontDesign(vc.app.themes.chromeDesign))
            let plus = try inkAlone(Image(systemName: "plus").font(.symbol(Metrics.iconSmall)))
            // A section heading's chevron slot starts where the rows' icon slot does, and the title follows it.
            let slot = column.icon - Metrics.appIcon / 2
            near(left + heading[0].midX, slot + SectionHeading.chevronWidth / 2, "the chevron's centre")
            near(
                left + heading[1].minX - title.rect.minX, slot + SectionHeading.chevronWidth + Metrics.gap, "the title")
            near(left + heading[2].maxX + plus.size.width - plus.rect.maxX, column.end, "the +")
            // Its menu drops down from the +'s own bounds: the AppKit view it pops up in is where the glyph is.
            @MainActor func plain(_ view: NSView) -> [NSView] {
                view.subviews.flatMap { type(of: $0) == NSView.self ? [$0] : plain($0) }
            }
            let anchor = try #require(plain(block).first)
            let under = vc.view.convert(anchor.bounds, from: anchor)
            near(under.minX, left + heading[2].minX - plus.rect.minX, "the menu's anchor")
            near(under.maxX, column.end, "the menu anchor's end")
            let glyph = heading[2].midY - plus.rect.midY + plus.size.height / 2
            near(under.midY, vc.view.convert(NSPoint(x: 0, y: glyph), from: block).y, "the menu anchor's middle")
            // The machine's row: its mark, its name over its line, and the agent's face at the end.
            let row = ink.runs(39, 59)
            try #require(row.count >= 3, "\(row)")
            let face = try inkAlone(
                Image(nsImage: try #require(vc.app.catalog.icon("claude", size: Metrics.iconLarge))))
            near(left + row[0].midX, column.icon, "the mark's centre")
            let words = try inkAlone(
                VStack(alignment: .leading, spacing: Metrics.lineGap) {
                    Text("dev").font(.ui(TextSize.body))
                    Text(Machines.machineLine(vc.app, machine(), short: true)).font(
                        .ui(TextSize.caption).monospacedDigit())
                }.fontDesign(vc.app.themes.chromeDesign))
            near(left + row[1].minX - words.rect.minX, column.name, "the machine's name")
            near(left + row[row.count - 1].maxX + face.size.width - face.rect.maxX, column.end, "the agent's face")

            UserDefaults.standard.set(true, forKey: "machines.folded")
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            vc.view.layoutSubtreeIfNeeded()
            ink = try Ink(block)
            // The heading's marks centre on its title, which stands on the row's bottom as a section heading's does.
            let folded = ink.runs(0, block.bounds.height)
            try #require(folded.count >= 3, "\(folded)")   // the chevron, the title, what the fold sums up, the +
            let last = folded[folded.count - 1]
            near(
                last.midY - plus.rect.midY + plus.size.height / 2,
                folded[1].midY - title.rect.midY + title.size.height / 2, "the folded + beside its title")
            near(left + last.maxX + plus.size.width - plus.rect.maxX, column.end, "the folded +")
        }
    }

    /// A plan limit's row is one line: its agent's icon centred on the projects' icons, its name where their names
    /// start, and its percent where their last mark ends, with the bar before it.
    @Test func thePlanLimitsStandOnTheSidebarsColumns() throws {
        try withSidebar(repos: [atlas], worktrees: [home], sessions: []) { vc, o in
            vc.view.frame.size.width = 280
            let row = UsageView.Row(
                id: "claude", name: "Claude", fullName: "Claude Code",
                lines: [UsageView.Line(label: "Week", used: 0.3, kind: "week")])
            let foot = NSHostingView(rootView: UsageView(app: vc.app, rows: [row]))
            foot.sizingOptions = [.intrinsicContentSize]
            let sections = try #require(vc.sections)
            sections.addArrangedSubview(foot)
            foot.widthAnchor.constraint(equalTo: sections.widthAnchor).isActive = true
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            vc.view.layoutSubtreeIfNeeded()
            let column = try columns(vc, o)
            let left = vc.view.convert(foot.bounds, from: foot).minX
            let ink = try Ink(foot)
            #expect(ink.hairlines.isEmpty)   // its line is the foot's to draw
            // The icon, the name and the percents (the 16 pt the icon takes, 8 pt down), then the bar.
            let line = ink.runs(8, 24)
            try #require(line.count >= 3, "\(line)")
            let icon = try inkAlone(
                Image(nsImage: try #require(vc.app.catalog.icon("claude"))).frame(width: 16, height: 16))
            let name = try inkAlone(Text("Claude").font(.ui(TextSize.caption)).fontDesign(vc.app.themes.chromeDesign))
            let share = try inkAlone(
                Text(UsageView.percent(0.3)).font(.ui(TextSize.caption)).monospacedDigit()
                    .fontDesign(vc.app.themes.chromeDesign))
            near(left + line[0].midX - icon.rect.midX + icon.size.width / 2, column.icon, "the agent's icon")
            near(left + line[1].minX - name.rect.minX, column.name, "the agent's name")
            near(left + line[line.count - 1].maxX + share.size.width - share.rect.maxX, column.end, "the last percent")
            #expect(ink.runs(Metrics.gapWide + Metrics.iconButton, foot.bounds.height).isEmpty, "a second line")
        }
    }

    /// A plan limit's row stays one line at any width, however many limits it has. In a narrow sidebar its time
    /// goes first (when it resets, or how old an old reading is), and then the name gives way; with the room it's
    /// whole.
    @Test(
        arguments: [
            (nil, 260, false, 1, true), ("larger", 320, true, 2, true), ("larger", 215, true, 2, false),
            ("larger", 150, false, 1, false)
        ] as [(String?, CGFloat, Bool, Int, Bool)])
    func aPlanLimitsRowIsOneLineAtAnyWidth(textSize: String?, width: CGFloat, old: Bool, limits: Int, whole: Bool)
        throws
    {
        TextSize.apply(textSize)
        defer { TextSize.apply(nil) }
        _ = NSApplication.shared
        let app = AppModel(builtins: [])
        app.settings.apply([SettingKeys.usageBarsShown.key: .array([.string("codex/session"), .string("codex/week")])])
        let reset = Date().addingTimeInterval(3600)
        let row = UsageView.Row(
            id: "codex", name: "Antigravity", fullName: "Codex",
            lines: [
                UsageView.Line(
                    label: "5 hours", used: 0.42, resets: "11:40 PM", resetAt: reset, window: 5 * 3600,
                    kind: "session"),
                UsageView.Line(label: "Week", used: 0.31, window: 7 * 86_400, kind: "week")
            ].prefix(limits).map { $0 }, readAt: old ? Date().addingTimeInterval(-2 * 86_400) : nil)
        func tall(_ rows: [UsageView.Row]) -> CGFloat {
            NSHostingController(rootView: UsageView(app: app, rows: rows))
                .sizeThatFits(in: NSSize(width: width, height: 1000)).height
        }
        let one = UsageView.Row(
            id: "codex", name: "C", fullName: "C", lines: [UsageView.Line(label: "Week", used: 0.31, kind: "week")])
        #expect(tall([row]) == tall([one]), "a row of \(limits) at \(width)")
        let view = UsageView(app: app, rows: [row]), foot = NSHostingView(rootView: view)
        foot.frame = NSRect(x: 0, y: 0, width: width, height: tall([row]))
        let window = NSWindow(contentRect: foot.frame, styleMask: [.titled], backing: .buffered, defer: true)   // not shown
        window.contentView?.addSubview(foot)
        let ink = try Ink(foot).runs(4, foot.bounds.height - 4).map(\.width)
        let name = try inkAlone(
            Text(verbatim: "Antigravity").font(.ui(TextSize.caption)).fontDesign(app.themes.chromeDesign)
        ).rect.width
        #expect(ink.contains { abs($0 - name) <= 1 } == whole, "\(name) in \(ink)")
    }

    /// The foot is as tall as its rows at the sidebar's width, narrow or wide: a limit that went to a line of its own
    /// was once cut off under the sidebar's edge. A row is one line now, so the height doesn't change with the width.
    @Test func theLimitsFootIsAsTallAsItsLines() async throws {
        TextSize.apply("larger")
        defer { TextSize.apply(nil) }
        _ = NSApplication.shared
        let app = AppModel(builtins: [])
        let row = UsageView.Row(
            id: "codex", name: "Codex", fullName: "Codex",
            lines: [
                UsageView.Line(label: "5 hours", used: 0.42, window: 5 * 3600, kind: "session"),
                UsageView.Line(label: "Week", used: 0.31, window: 7 * 86_400, kind: "week")
            ])
        let rows = NSHostingController(rootView: UsageView(app: app, rows: [row]))
            .sizeThatFits(in: NSSize(width: 215, height: 1000)).height
        let foot = UsageFooter.make(app, rows: [row])
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered,
            defer: true)   // not shown
        let content = try #require(window.contentView)
        foot.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(foot)
        let width = foot.widthAnchor.constraint(equalToConstant: 215)
        NSLayoutConstraint.activate([
            width, foot.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            foot.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])
        for points in [215, 320, 215] as [CGFloat] {
            width.constant = points
            let fits = try await waitFor {
                content.layoutSubtreeIfNeeded()
                return abs(foot.frame.height - rows) < 1 && foot.frame.width == points
            }
            #expect(fits, "\(foot.frame) at \(points), rows \(rows)")
        }
    }

    /// Agents with nothing used share the foot's last line: a foot of one agent with a limit and two with nothing is as
    /// tall as one of two agents.
    @Test func agentsWithNothingUsedShareTheLastLine() {
        _ = NSApplication.shared
        let app = AppModel(builtins: [])
        func row(_ id: String, _ used: Double) -> UsageView.Row {
            UsageView.Row(
                id: id, name: id, fullName: id, lines: [UsageView.Line(label: "Week", used: used, kind: "week")])
        }
        var openCode = UsageView.Row(id: "opencode", name: "OpenCode", fullName: "OpenCode")
        openCode.spend = UsageGet.Spend(month: 0, today: 0, requests: 441, requestsToday: 0)
        let freeDay = UsageView.Row(
            id: UsageView.openRouterID, name: "OpenRouter", fullName: "OpenRouter",
            lines: [UsageView.Line(label: "Day", used: 0, kind: "day")])
        func tall(_ rows: [UsageView.Row]) -> CGFloat {
            NSHostingController(rootView: UsageView(app: app, rows: rows))
                .sizeThatFits(in: NSSize(width: 260, height: 1000)).height
        }
        #expect(tall([row("claude", 0.5), openCode, freeDay]) == tall([row("claude", 0.5), row("codex", 0.3)]))
        #expect(tall([row("claude", 0.5), row("codex", 0.3)]) > tall([row("claude", 0.5)]))
    }

    /// A click on an agent's limits opens Usage narrowed to the agent; on the one row that stands for every agent, all
    /// of it; in Settings' preview it opens nothing.
    @Test(
        arguments: [("all", true, .agent("codex")), ("fullest", true, nil), ("all", false, .project("before"))]
            as [(String, Bool, UsageNarrowing.Only?)])
    func aClickOnTheLimitsOpensUsage(shown: String, inSidebar: Bool, only: UsageNarrowing.Only?) async throws {
        _ = NSApplication.shared
        let app = AppModel(builtins: [])
        app.settings.apply([SettingKeys.usageLimits.key: .string(shown)])
        let narrowing = app.part(UsageNarrowing.init)
        narrowing.only = .project("before")   // what a click leaves or replaces
        let row = UsageView.Row(
            id: "codex", name: "Codex", fullName: "Codex",
            lines: [UsageView.Line(label: "Week", used: 0.31, kind: "week")])
        let foot = NSHostingView(rootView: UsageView(app: app, inSidebar: inSidebar, rows: [row]))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 60), styleMask: [.titled], backing: .buffered,
            defer: true)   // not shown
        window.contentView = foot
        foot.layoutSubtreeIfNeeded()
        window.orderFront(nil)   // at alpha 0, as every window of the tests; SwiftUI's buttons take no click in one that isn't in
        defer { window.orderOut(nil) }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(
                try #require(
                    NSEvent.mouseEvent(
                        with: type, location: NSPoint(x: 130, y: foot.frame.midY), modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        }
        _ = try await waitFor(2) { narrowing.only == only }
        await mainActorTurns()   // a click that does too much has done it by now
        #expect(narrowing.only == only)
    }
}
