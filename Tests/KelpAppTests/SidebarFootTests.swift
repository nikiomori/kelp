import AppKit
import Core
import DesignKit
import SwiftUI
import Testing

@testable import BuiltinAgents
@testable import BuiltinMachines
@testable import KelpKit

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

/// A Linux machine, running unless said otherwise, with an agent running a command in it.
private func machine(_ state: VMState = .running) -> VMInfo {
    var info = VMInfo(
        machine: VMMachine(name: "dev", image: "ubuntu", cpus: 2, memoryMiB: 2048, diskGiB: 20, user: "kelp"),
        state: state)
    info.sessions = ["s1"]
    return info
}

extension OneAtATime {
    /// The Machines block shows while a machine runs (paused or starting too); asleep, off or failed, it draws nothing,
    /// and the machine is started from Settings › Machines or the + menu.
    @Test(arguments: [(VMState.running, true), (.paused, true), (.starting, true), (.sleeping, false), (.off, false)])
    func theMachinesBlockShowsWhileAMachineRuns(state: VMState, shows: Bool) throws {
        try withSidebar(repos: [atlas], worktrees: [home], sessions: []) { vc, _ in
            vc.app.extensions.reload()
            vc.makeSections()
            vc.app.land(MachinesEvent(machines: [machine(state)]))
            vc.view.frame.size.width = 280
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            vc.view.layoutSubtreeIfNeeded()
            let block = try #require(vc.sections?.arrangedSubviews.first { $0 is NSHostingView<MachinesView> })
            #expect((block.frame.height > 0) == shows, "\(state): \(block.frame.height)")
        }
    }

    /// The Machines heading has its chevron centred on the projects' icons, its title where their names start and its
    /// + where their last mark ends; folded, it stands in the middle between the hairlines over and under it. Each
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
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            vc.view.layoutSubtreeIfNeeded()
            let column = try columns(vc, o)
            let block = try #require(vc.sections?.arrangedSubviews.first { $0 is NSHostingView<MachinesView> })
            let left = vc.view.convert(block.bounds, from: block).minX
            var ink = try Ink(block)
            let top = try #require(ink.hairlines.first)
            // The chevron, the title and the + (the heading's first 30 pt under its hairline).
            let heading = ink.runs(top + 1, top + 31)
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
            func plain(_ view: NSView) -> [NSView] {
                view.subviews.flatMap { type(of: $0) == NSView.self ? [$0] : plain($0) }
            }
            let anchor = try #require(plain(block).first)
            let under = vc.view.convert(anchor.bounds, from: anchor)
            near(under.minX, left + heading[2].minX - plus.rect.minX, "the menu's anchor")
            near(under.maxX, column.end, "the menu anchor's end")
            let glyph = heading[2].midY - plus.rect.midY + plus.size.height / 2
            near(under.midY, vc.view.convert(NSPoint(x: 0, y: glyph), from: block).y, "the menu anchor's middle")
            // The machine's row: its mark, its name over its line, and the agent's face at the end.
            let row = ink.runs(top + 40, top + 60)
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
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            vc.view.layoutSubtreeIfNeeded()
            ink = try Ink(block)
            // The heading's marks centre on its title, which stands on the row's bottom as a section heading's does.
            let folded = ink.runs(top + 1, block.bounds.height)
            try #require(folded.count >= 3, "\(folded)")   // the chevron, the title, what the fold sums up, the +
            let last = folded[folded.count - 1]
            near(
                last.midY - plus.rect.midY + plus.size.height / 2,
                folded[1].midY - title.rect.midY + title.size.height / 2, "the folded + beside its title")
            near(left + last.maxX + plus.size.width - plus.rect.maxX, column.end, "the folded +")
        }
    }

    /// The foot is one line under a hairline, a row's height: the shown profile's badge on the projects' icon column
    /// and each plan's use ending where their last mark does. With one profile and no plan used it takes no room.
    @Test(arguments: [true, false])
    func theFootIsOneLineOnTheSidebarsColumns(filled: Bool) throws {
        let profiles: [String: JSONValue] = [
            SettingKeys.kelpProfiles.key: .array([try JSONValue.from(Profile(id: "work", name: "Work"))])
        ]
        try withSidebar(repos: [atlas], worktrees: [home], sessions: [], settings: filled ? profiles : [:]) { vc, o in
            vc.view.frame.size.width = 280
            let rows = [("claude", "Claude", 0.99), ("grok", "Grok", 0.16)].map {
                UsageView.Row(
                    id: $0.0, name: $0.1, fullName: $0.1,
                    lines: [UsageView.Line(label: "Week", used: $0.2, kind: "week")])
            }
            let limits = NSHostingView(rootView: UsageView(app: vc.app, rows: filled ? rows : []))
            limits.sizingOptions = [.intrinsicContentSize]
            let foot = SidebarFoot(profile: vc.profileRow, ends: [limits])
            let sections = try #require(vc.sections)
            sections.arrangedSubviews.forEach { $0.removeFromSuperview() }
            sections.addArrangedSubview(foot)
            foot.widthAnchor.constraint(equalTo: sections.widthAnchor).isActive = true
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            vc.view.layoutSubtreeIfNeeded()
            vc.view.layoutSubtreeIfNeeded()   // the foot takes its room once it has seen what it holds
            #expect(foot.frame.height == (filled ? Metrics.rowCard : 0))
            #expect(foot.rule.isHidden == !filled)
            guard filled else { return }
            let column = try columns(vc, o)
            let badge = vc.view.convert(vc.profileRow.badge.bounds, from: vc.profileRow.badge)
            near(badge.midX, column.icon, "the profile's badge")
            near(vc.view.convert(limits.bounds, from: limits).maxX, column.end, "the last share")
            #expect(vc.profileRow.name.stringValue == "Personal")
        }
    }

    /// However narrow the sidebar, the plan readings never run over the profile's badge: its name gives way first, then
    /// the emptiest agents. They were drawn over the badge (a line that kept its whole width).
    @Test(arguments: [(280.0, 3), (200.0, 2), (160.0, 1)])   // how many agents fit
    func theReadingsGiveWayBeforeTheProfile(width: Double, agents: Int) throws {
        let profiles: [String: JSONValue] = [
            SettingKeys.kelpProfiles.key: .array([try JSONValue.from(Profile(id: "work", name: "Work"))])
        ]
        try withSidebar(repos: [atlas], worktrees: [home], sessions: [], settings: profiles) { vc, _ in
            vc.view.frame.size.width = width
            let rows = [("claude", 0.72), ("grok", 0.09), ("codex", 0.18)].map {
                UsageView.Row(
                    id: $0.0, name: $0.0, fullName: $0.0,
                    lines: [UsageView.Line(label: "Week", used: $0.1, kind: "week")])
            }
            let limits = UsageFooter.make(vc.app, rows: rows)
            let foot = SidebarFoot(profile: vc.profileRow, ends: [limits])
            let sections = try #require(vc.sections)
            sections.arrangedSubviews.forEach { $0.removeFromSuperview() }
            sections.addArrangedSubview(foot)
            foot.widthAnchor.constraint(equalTo: sections.widthAnchor).isActive = true
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            vc.view.layoutSubtreeIfNeeded()
            vc.view.layoutSubtreeIfNeeded()
            let badge = vc.view.convert(vc.profileRow.badge.bounds, from: vc.profileRow.badge)
            let line = vc.view.convert(limits.bounds, from: limits)
            #expect(
                line.minX >= badge.maxX,
                "\(width) pt: the readings start at \(line.minX), the badge ends at \(badge.maxX)")
            #expect(line.maxX <= vc.view.convert(foot.bounds, from: foot).maxX)
            // Short of room the line is narrower than all its agents: it dropped some rather than spread.
            #expect((line.width < limits.intrinsicContentSize.width - 1) == (agents < 3), "\(width) pt")
            // Nothing of the readings is drawn left of their place: with the profile out of sight, the foot left of the
            // line is bare. They were drawn past it, over the badge.
            vc.profileRow.alphaValue = 0
            let rep = try #require(foot.bitmapImageRepForCachingDisplay(in: foot.bounds))
            foot.cacheDisplay(in: foot.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / foot.bounds.width
            let start = Int((foot.convert(limits.bounds, from: limits).minX - 1) * scale)
            let bare = (0..<max(0, start)).allSatisfy { x in
                (Int(scale * 4)..<rep.pixelsHigh).allSatisfy { y in (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) < 0.1
                }
            }
            #expect(bare, "\(width) pt")
        }
    }
}
