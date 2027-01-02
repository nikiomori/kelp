import AppKit
import Core
import CoreDatabases
import DesignKit
import Testing

@testable import AppTestKit
@testable import BuiltinDatabases
@testable import BuiltinGit
@testable import BuiltinTasks
@_spi(Window) @testable import KelpKit

@MainActor private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }

/// A view that changes how it looks (hover on or off, folded or open, active or not), and the views that must stand
/// where they stood either way.
@MainActor private struct Change {
    let name: String
    let set: (Bool) -> Void
    /// The view laid out, and the views in it that must stand still.
    let still: () -> (root: NSView, views: [NSView])

    /// Where each of the views stands in the root, after `set(on)`.
    func frames(_ on: Bool) -> [NSRect] {
        set(on)
        let (root, views) = still()
        root.layoutSubtreeIfNeeded()
        return views.map { $0.convert($0.bounds, to: root) }
    }
}

@MainActor private func sized(_ view: NSView, _ width: CGFloat = 300, _ height: CGFloat = Metrics.rowSection)
    -> NSView
{
    view.frame = NSRect(x: 0, y: 0, width: width, height: height)
    return view
}

/// The words and marks a row shows, past its hover actions. A hidden one isn't seen, wherever its frame was left.
@MainActor private func marks(_ root: NSView) -> (root: NSView, views: [NSView]) {
    let actions = all(root).compactMap { $0 as? HoverActions }
    let views = all(root).filter { view in
        (view is NSTextField || view is NSImageView) && !view.isHiddenOrHasHiddenAncestor
            && !actions.contains { view.isDescendant(of: $0) }
    }
    return (root, views)
}
@MainActor private func fields(_ root: NSView) -> (root: NSView, views: [NSView]) {
    (root, all(root).filter { $0 is NSTextField })
}

@MainActor private func enter(_ view: NSView, _ on: Bool) {
    let event = NSEvent.enterExitEvent(
        with: on ? .mouseEntered : .mouseExited, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)
    guard let event else { return }
    if on { view.mouseEntered(with: event) } else { view.mouseExited(with: event) }
}

@MainActor private func changes() -> [Change] {
    let section = SectionCell(
        title: "Graph", count: 3, expanded: true, actions: [RowAction("arrow.clockwise", "Refresh") {}])
    let task = TaskCell(
        BareApp().app,
        TaskViews.rows(
            [
                (
                    "kelp",
                    [
                        TaskPage(
                            path: "/p/doc.md", slug: "tasks", title: "Tasks",
                            tasks: [TaskLine(id: "a", text: "Squeeze", proposed: true)], isList: true)
                    ]
                )
            ], session: { _ in nil })[0], place: "Inbox")
    // Tabs side by side at their own widths, as the strip sets them.
    let titles = ["Refactor the login screen", "Two", "Three"]
    let tabs = titles.map { title in
        let tab = TabButton()
        tab.set(TabStrip.Item(id: title, title: title, toolTip: nil), selected: title == titles[0], groupFocused: false)
        return tab
    }
    let strip = sized(NSStackView(views: tabs), 900, 40)
    let commit = CommitRow(
        subject: "Teach the sync popover to keep its rows where they stand", hash: "4f9c2e1", trailing: "2h")
    // In a narrow panel, where the name is cut short.
    let database = DatabasePanelRows(panel: DatabasesPanel(app: AppModel(builtins: []))).database(
        DatabaseInfo(name: "analytics_warehouse_replica", engine: .postgres), library: true, health: nil)
    _ = [sized(section), sized(task, 300, 40), sized(commit), sized(database, 160, 40)]
    var heading = NSView(), run = NSView()
    return [
        Change(name: "a section's heading under the pointer", set: section.setHover) { marks(section) },
        Change(
            name: "a section's heading folded",
            set: {
                section.show(
                    title: "Graph", count: 3, expanded: !$0, actions: [RowAction("arrow.clockwise", "Refresh") {}])
            }
        ) { fields(section) },
        Change(name: "a section list's heading folded", set: { heading = sized(SectionHeading("Changes", open: !$0)) })
        {
            fields(heading)
        },
        Change(name: "a task under the pointer", set: { enter(task, $0) }) { marks(task) },
        Change(name: "the tabs after one that turns active", set: { tabs[0].groupFocused = $0 }) {
            (strip, Array(tabs.dropFirst()))
        },
        Change(
            name: "the tabs after one whose agent finished unseen",
            set: { done in
                let badge = done ? TabBadge(status: .done, unread: true) : nil
                tabs[0].set(
                    TabStrip.Item(id: "a", title: titles[0], toolTip: nil, badge: badge), selected: false,
                    groupFocused: false)
            }
        ) { (strip, Array(tabs.dropFirst())) },
        Change(name: "a database of the library under the pointer", set: { (database as? Hoverable)?.setHover($0) }) {
            marks(database)
        },
        Change(name: "a commit to push under the pointer", set: commit.show(hovering:)) { fields(commit) },
        Change(
            name: "a CI run's name whatever the run's state",
            set: { done in
                let mark = done ? CIRunLook.mark("completed", "success") : CIRunLook.mark("in_progress", nil)
                run = sized(NSStackView(views: [mark, NSTextField(labelWithString: "build")]))
            }
        ) { fields(run) }
    ]
}

/// Showing or hiding hover controls, folding a section, a tab turning active, a CI run changing state: none of it moves
/// anything else on the row or the strip.
@MainActor @Test func nothingMovesWhenARowShowsMore() {
    for change in changes() {
        let off = change.frames(false), on = change.frames(true)
        #expect(!off.isEmpty, "\(change.name)")
        #expect(off == on, "\(change.name): \(off) → \(on)")
    }
}

/// In a narrow panel a changed file's row gives its name the room at rest: three buttons' room kept there left it four
/// letters. Under the pointer the buttons come in where the folder was, and the name still starts where it did. A
/// section's counts and its buttons take turns the same way.
@MainActor @Test func aFileRowGivesItsNameTheRoomUntilThePointerComes() throws {
    let actions = ["arrow.up.forward.app", "arrow.uturn.backward", "plus"].map { RowAction($0, $0) {} }
    let file = FileCell()
    file.frame = NSRect(x: 0, y: 0, width: 220, height: Metrics.row)
    file.show(
        FileChange(path: "src/styles/colors.css", index: ".", worktree: "M"), icon: NSImage(),
        letter: ("M", .textOrange), indent: SectionCell.indent, actions: actions)
    let section = SectionCell()
    section.frame = NSRect(x: 0, y: 0, width: 220, height: Metrics.rowSection)
    section.show(
        title: "Changes", count: 64, expanded: true, actions: actions,
        detail: GitFolders.changes(added: 3600, removed: 412))
    let cases: [(cell: NSView & Hoverable, words: String, gives: String?)] = [
        (file, "colors.css", "src/styles"), (section, "+3600 −412", "+3600 −412")
    ]
    for row in cases {
        row.cell.layoutSubtreeIfNeeded()
        let words = try #require(all(row.cell).compactMap { $0 as? NSTextField }.first { $0.stringValue == row.words })
        let buttons = try #require(all(row.cell).compactMap { $0 as? HoverActions }.first)
        #expect(words.frame.width >= words.intrinsicContentSize.width - 0.5, "\(row.words) is cut: \(words.frame)")
        #expect(buttons.isHidden, "\(row.words)")
        let start = words.convert(words.bounds, to: row.cell).minX
        row.cell.setHover(true)
        row.cell.layoutSubtreeIfNeeded()
        #expect(!buttons.isHidden, "\(row.words)")
        let gives = all(row.cell).compactMap { $0 as? NSTextField }.first { $0.stringValue == row.gives }
        #expect(gives?.isHidden == true, "\(row.words)")
        if row.cell === file { #expect(words.convert(words.bounds, to: row.cell).minX == start) }
        row.cell.setHover(false)
    }
}

/// A row's buttons are made the first time the pointer is on it, as most rows only scroll by. The row is another file's
/// next, and they do that file's work; a section's first one shows its wait, also when no pointer ever came.
@MainActor @Test func aRowsButtonsAreMadeUnderThePointer() throws {
    var ran: [String] = []
    let cell = FileCell(), section = SectionCell()
    func show(_ path: String, _ symbols: [String]) {
        cell.show(
            FileChange(path: path, index: ".", worktree: "M"), icon: NSImage(), letter: ("M", .textOrange), indent: 0,
            actions: symbols.map { symbol in RowAction(symbol, symbol) { ran.append("\(symbol) \(path)") } })
    }
    func buttons(_ row: NSView) -> [IconButton] { all(row).compactMap { $0 as? IconButton } }
    show("a.txt", ["plus", "minus"])
    #expect(buttons(cell).isEmpty)
    cell.setHover(true)
    let made = buttons(cell)
    #expect(made.count == 2)

    show("b.txt", ["plus", "minus"])
    cell.setHover(true)
    #expect(buttons(cell) == made)
    click(try #require(made.first))
    show("c.txt", ["trash"])
    cell.setHover(true)
    #expect(buttons(cell).count == 1)
    click(try #require(buttons(cell).first))
    #expect(ran == ["plus b.txt", "trash c.txt"])

    section.show(title: "Graph", count: nil, expanded: true, actions: [RowAction("arrow.clockwise", "Refresh") {}])
    #expect(buttons(section).isEmpty)
    section.busy = true
    #expect(buttons(section).map(\.busy) == [true])
    section.busy = false
    #expect(buttons(section).map(\.busy) == [false])
}
