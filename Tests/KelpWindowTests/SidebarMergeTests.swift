import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}

private func chat(_ id: String, in worktree: String) -> Session {
    Session(
        id: id, worktreeId: worktree, cwd: "/", command: "claude", agent: "claude", status: .idle, title: "Chat \(id)")
}
private func project(_ n: Int) -> Repo { Repo(id: "r\(n)", name: "Project \(n)", path: "/tmp/kelp-merge/\(n)") }

/// Gives the app projects with screens of so many chats each: `[[1, 2], [0]]` is a project whose own screen has a chat
/// and whose other one has two, and a project with none. `maker` is the chat that made the other screens.
@MainActor private func deal(_ app: AppModel, _ chats: [[Int]], madeBy maker: String? = nil) {
    app.repos = chats.indices.map(project)
    app.worktrees = zip(app.repos, chats).flatMap { repo, screens in
        screens.indices.map { n in
            var screen = Worktree(
                id: "\(repo.id)w\(n)", repoId: repo.id, branch: n == 0 ? "main" : "b\(n)",
                path: n == 0 ? repo.path : repo.path + "/\(n)")
            if n > 0 { screen.madeBy = maker }
            return screen
        }
    }
    app.sessions = zip(app.worktrees, chats.joined()).flatMap { screen, count in
        (0..<count).map { chat("\(screen.id)c\($0)", in: screen.id) }
    }
}

/// What a list shows: each row with what it stands for, its level and place, and every view in sight in it with its
/// place and its words.
/// Places are to a tenth of a point: the outline adds up its rows' heights in another order after a change.
@MainActor private func look(_ vc: SidebarController) -> [String] {
    vc.view.layoutSubtreeIfNeeded()
    let list = vc.outline
    func at(_ place: NSRect) -> String {
        [place.minX, place.minY, place.width, place.height].map { String(format: "%.1f", $0) }.joined(separator: " ")
    }
    func parts(_ view: NSView) -> [String] {
        guard !view.isHidden else { return [] }
        let says = (view as? NSTextField)?.stringValue ?? (view as? NSButton)?.title ?? ""
        return ["\(type(of: view)) \(at(view.convert(view.bounds, to: list))) \(view.alphaValue) \(says)"]
            + view.subviews.flatMap(parts)
    }
    let rows = (0..<list.numberOfRows).flatMap { row in
        let node = list.item(atRow: row) as? SidebarController.Node
        let stands = [node?.workspace, node?.under, node?.branch].map { $0 ?? "-" }
        let opens = [list.isExpandable(node), list.isItemExpanded(node), list.isRowSelected(row)]
        return [
            "\(node?.key ?? "?") \(stands) \(node?.hidden ?? []) \(node?.older ?? [])",
            "\(list.level(forRow: row)) \(opens) \(at(list.rect(ofRow: row)))"
        ] + (list.rowView(atRow: row, makeIfNecessary: false).map(parts) ?? ["no view"])
    }
    let under = vc.cards.mapValues(\.frame).merging(vc.guides.mapValues(\.frame)) { card, _ in card }
    return rows + under.map { "under \($0.key) \(at($0.value))" }.sorted()
}

/// A sidebar in a window that is never seen, tall enough for every row.
@MainActor private func shown(
    _ app: AppModel, _ body: @MainActor (SidebarController, PointerWindow) throws -> Void
) rethrows {
    let vc = SidebarController(app: app)
    let window = PointerWindow(
        contentRect: NSRect(x: 0, y: 0, width: 280, height: 1400), styleMask: [.titled], backing: .buffered, defer: true
    )
    window.contentViewController = vc
    window.orderFrontRegardless()   // only a list on screen has rows (never seen: unseen.c)
    defer { window.orderOut(nil) }
    window.setContentSize(NSSize(width: 280, height: 1400))   // on screen it took the list's smallest size
    vc.view.layoutSubtreeIfNeeded()
    try body(vc, window)
}
@MainActor private func cells(_ vc: SidebarController) -> [String: SidebarCell] {
    (0..<vc.outline.numberOfRows).reduce(into: [:]) { all, row in
        let cell = vc.outline.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarCell
        if let cell { all[cell.node.key] = cell }
    }
}
@MainActor private func hovered(_ vc: SidebarController) -> [String] {
    cells(vc).filter { $0.value.hovering }.keys.sorted()
}

extension OneAtATime {
    /// A chat that comes or goes changes its own row. The others keep their views: made anew, all of them held the
    /// window up for nearly half a second. The pointer stood still, and what is under it now has its hover.
    @Test func aChatThatComesMakesOnlyItsRow() throws {
        _ = testHome
        let app = AppModel()
        app.repos = (0..<3).map(project)
        app.worktrees = app.repos.map { Worktree(id: "w" + $0.id, repoId: $0.id, branch: "main", path: $0.path) }
        app.sessions = [chat("a", in: "wr0"), chat("b", in: "wr0"), chat("c", in: "wr2")]
        try shown(app) { vc, window in
            let before = cells(vc)
            #expect(before.keys.sorted() == ["a:a", "a:b", "a:c", "p:r0", "p:r1", "p:r2"])
            let second = try #require(before["a:b"])
            window.pointer = second.convert(NSPoint(x: second.bounds.midX, y: second.bounds.midY), to: nil)
            vc.outline.enumerateAvailableRowViews { row, _ in (row as? SidebarRowView)?.recheckPointer() }
            #expect(hovered(vc) == ["a:b"])

            app.sessions.insert(chat("new", in: "wr0"), at: 0)
            vc.refresh()
            let after = cells(vc)
            #expect(after["a:new"] != nil && before.allSatisfy { after[$0.key] === $0.value })
            #expect(hovered(vc) == ["a:a"])

            app.sessions.removeAll { $0.id == "new" || $0.id == "a" }
            vc.refresh()
            #expect(cells(vc).keys.sorted() == ["a:b", "a:c", "p:r0", "p:r1", "p:r2"])
            #expect(cells(vc).allSatisfy { before[$0.key] === $0.value })
            #expect(vc.outline.kept.keys.sorted() == cells(vc).keys.sorted())   // a row that went takes its cell with it
        }
    }

    /// However projects, screens, chats and files came, went, moved and folded, the list looks as one made anew.
    @Test func aListChangedRowByRowLooksAsOneMadeAnew() throws {
        _ = testHome
        Motion.pinned = true   // rows go straight to their places
        defer { Motion.pinned = nil }
        var dice = Seeded(state: 88_172_645_463_325_252)
        func roll(_ sides: Int) -> Int { Int.random(in: 0..<sides, using: &dice) }
        let app = AppModel(), hour = Date.now + 3600
        try shown(app) { changed, _ in
            try shown(app) { anew, _ in
                @MainActor func agree(_ change: String) {
                    changed.refresh()
                    anew.shape = []
                    anew.refresh()
                    let (now, fresh) = (look(changed), look(anew))
                    let off = zip(now + ["the end"], fresh + ["the end"]).first { $0 != $1 }
                    #expect(off == nil, "\(change)")
                }
                // What the turns below seldom come to.
                deal(app, [[0]])
                app.worktrees = []
                agree("a project whose screens aren't known yet")
                deal(app, [[1], [0], [0]])
                agree("three projects, the first open")
                deal(app, [[0], [0]])
                agree("the room over a row is under it now, and the row is as tall")
                deal(app, [[1, 3]])
                agree("a chat and a group")
                deal(app, [[1, 3]], madeBy: "r0w0c0")
                agree("the group goes under the chat that made it")
                changed.collapsed = ["w:r0w1"]
                app.sessions.append(chat("n", in: "r0w0"))
                agree("a group folded in another window")
                changed.collapsed = []
                app.arrangement.parked["n"] = hour
                agree("a chat parked")
                app.arrangement.parked["r0w1c0"] = hour
                agree("two chats parked")
                for turn in 0..<12 {
                    let place = app.worktrees.randomElement(using: &dice)?.id ?? ""
                    switch roll(8) {
                    case 0:
                        let maker = roll(2) == 0 ? "r\(roll(3))w0c0" : nil
                        deal(app, (0..<5).map { _ in (0...roll(3)).map { _ in roll(4) } }, madeBy: maker)
                        app.repos = app.repos.shuffled(using: &dice).filter { _ in roll(5) > 0 }
                        app.sessions.shuffle(using: &dice)
                    case 1: app.sessions.removeAll { _ in roll(6) == 0 }
                    case 2, 3: app.sessions.insert(chat("n\(turn)", in: place), at: roll(app.sessions.count + 1))
                    case 4: if let id = app.sessions.first?.id { app.arrangement.parked[id] = hour }
                    case 5: app.arrangement.parked = [:]
                    case 6: app.workbench.layouts[place].add(TabURI.file("/tmp/kelp-merge/\(turn).swift"))
                    default:
                        // What a click folds (a project, a group, the row of a screen's open files), then a chat.
                        let folds = changed.index.byKey.filter { !$0.value.children.isEmpty }.keys.sorted()
                            .filter { ["p:", "w:", "o:"].contains($0.prefix(2)) }
                        if let key = folds.randomElement(using: &dice), let row = changed.node(key) {
                            changed.toggle(row)
                        }
                        app.sessions.append(chat("n\(turn)", in: place))
                    }
                    agree("turn \(turn)")
                }
            }
        }
    }
}
