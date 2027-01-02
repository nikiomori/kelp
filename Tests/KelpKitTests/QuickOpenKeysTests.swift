import AppKit
import Core
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import DesignKit
@_spi(Window) @testable import KelpKit

/// ⌘P with its panel built, not shown, listing the settings (no menu bar in a test).
@MainActor private func palette() -> QuickOpen {
    _ = testHome
    _ = NSApplication.shared
    let app = AppModel(builtins: Builtins.tested)
    app.extensions.reload()   // the settings are the built-ins'
    let q = QuickOpen(app: app)
    q.build()
    return q
}

@MainActor private func selected(_ q: QuickOpen) -> QuickOpen.Item? {
    guard q.rows.indices.contains(q.table.selectedRow), case .item(let it) = q.rows[q.table.selectedRow] else {
        return nil
    }
    return it
}

/// Esc from a setting's choices lands back on that setting, with what was typed, not on the first row: trying a
/// second theme is one key.
@MainActor @Test(arguments: ["", "a"]) func escFromASettingsChoicesLandsOnTheSetting(typed: String) async throws {
    let q = palette()
    q.commandsOnly = true
    q.list(query: typed)
    await q.scoring?.value
    let withChoices = q.rows.indices.filter { if case .item(let it) = q.rows[$0] { it.value != nil } else { false } }
    let row = try #require(withChoices.dropFirst(2).first)   // not the first row
    q.table.selectRowIndexes([row], byExtendingSelection: false)
    let setting = selected(q)?.title
    q.activate()
    #expect(q.choosing != nil)
    #expect(q.command(#selector(NSResponder.cancelOperation(_:)), event: nil))
    await q.scoring?.value
    // Back on the setting, wherever it is now: chosen, it is listed first among the recently used.
    #expect(q.choosing == nil && q.field.stringValue == typed && selected(q)?.title == setting)
}

/// ⌘↑ and ⌘↓ go to the ends of ⌘P's list, past its headings, and ⌥↑ and ⌥↓ move a page. ⌃A and ⌃E, the same
/// commands from other keys, still move the caret in the field.
@MainActor @Test func listKeysGoToTheEndsAndByPages() throws {
    let q = palette()
    let items = (0..<80).map {
        QuickOpen.Item(kind: $0 < 40 ? "File" : "Tab", icon: "", title: "\($0)", detail: "", action: {})
    }
    q.setRows(items, grouped: true)   // under the headings Files and Tabs
    func key(_ arrow: String, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                characters: arrow, charactersIgnoringModifiers: arrow, isARepeat: false, keyCode: 125))
    }
    let down = try key("\u{F701}", [.option, .function]), up = try key("\u{F700}", [.option, .function])
    #expect(q.command(#selector(NSResponder.moveToEndOfDocument(_:)), event: nil) && selected(q)?.title == "79")
    #expect(q.command(#selector(NSResponder.moveToBeginningOfDocument(_:)), event: nil) && selected(q)?.title == "0")
    #expect(q.command(#selector(NSResponder.moveForward(_:)), event: down) && selected(q)?.title == "0")
    #expect(q.command(#selector(NSResponder.moveToEndOfParagraph(_:)), event: down))
    let paged = try #require(Int(selected(q)?.title ?? ""))
    #expect(paged > 1)
    #expect(q.command(#selector(NSResponder.moveToEndOfParagraph(_:)), event: down))
    #expect(Int(selected(q)?.title ?? "") ?? 0 > paged)
    #expect(q.command(#selector(NSResponder.moveToBeginningOfParagraph(_:)), event: up))
    #expect(selected(q)?.title == "\(paged)")
    let controlE = try key("e", [.control])
    #expect(!q.command(#selector(NSResponder.moveToEndOfParagraph(_:)), event: controlE))
}

private final class Target: NSObject {
    @objc func go(_ sender: Any?) {}
}

/// ⌘↩ on a command in ⇧⌘P opens Settings › Keyboard on it, ready to record: the page takes the command it was asked
/// for (and opens its menu and records its keys).
@MainActor @Test func commandReturnOnACommandRecordsItsShortcut() async throws {
    _ = testHome
    _ = NSApplication.shared
    let app = AppModel(builtins: Builtins.tested), target = Target()
    let item = NSMenuItem(title: "Go", action: #selector(Target.go(_:)), keyEquivalent: "")
    item.target = target
    let bar = NSMenu(), menu = NSMenu(title: "Test")
    menu.addItem(item)
    bar.addItem(withTitle: "Test", action: nil, keyEquivalent: "").submenu = menu
    KeyBindings.apply(to: bar, app.settings)
    let kept = NSApp.mainMenu
    NSApp.mainMenu = bar
    defer { NSApp.mainMenu = kept }
    let q = QuickOpen(app: app)
    q.build()
    q.commandsOnly = true
    q.list(query: "")
    #expect(q.all.contains { $0.title == "Go" && $0.alternate != nil })
    app.settings.askedShortcut = item.identifier?.rawValue   // as the alternate asks, without opening Settings
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: true)
    let page = NSHostingView(rootView: KeyboardSettings().environment(app))
    window.contentView = page
    page.layoutSubtreeIfNeeded()
    #expect(try await waitFor { app.settings.askedShortcut == nil })
}

extension OneAtATime {
    /// Rows kept from one letter to the next are made anew for another Text size, which their cells were made for.
    @Test func quickOpensRowsFollowTextSize() throws {
        defer { TextSize.apply(nil) }
        let palette = palette()
        func font() throws -> NSFont? {
            palette.setRows(
                [.init(kind: "File", icon: "", title: "a", detail: "in b", action: {})], grouped: false)
            let cell = palette.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? QuickOpenCell
            return try #require(cell).detail.font
        }
        #expect(try font() == .ui(TextSize.row))
        TextSize.apply("larger")
        #expect(try font() == .ui(TextSize.row))
    }

    /// A row filled again for another chat has that chat's mark at once: it doesn't fade in over the last one's, which
    /// leaves nothing behind.
    @Test func aRowHasItsChatsMarkAtOnce() {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        let cell = QuickOpenCell()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 40), styleMask: [.titled], backing: .buffered,
            defer: true)
        window.contentView = cell
        defer { withExtendedLifetime(window) {} }
        let chats: [(AgentStatus, unread: Bool, limited: Bool)] = [
            (.working, false, false), (.done, true, true), (.waiting, false, false), (.waiting, false, false),
            (.error, true, true), (.done, true, false)
        ]
        for (status, unread, limited) in chats {
            var chat = Session(cwd: "/", command: "claude", agent: "claude", status: status)
            chat.unread = unread
            chat.limitHit = limited ? .init(kind: "5-hour", resets: nil) : nil
            cell.show(lead: nil, session: chat)
            window.layoutIfNeeded()   // a mark with no size leaves no picture
            #expect(cell.mark.status == status && !cell.mark.isHidden)
            #expect(cell.mark.layer?.animation(forKey: kCATransition) == nil, "\(status)")
            #expect(cell.mark.superview?.ghosts.isEmpty == true, "\(status)")
        }
    }
}

/// Each letter fills the rows on screen again: made anew, they took longer than two frames. They look as they would in a
/// panel that never held others: its height, and a heading where an item was, not lit under the pointer as that was.
@MainActor @Test func aLetterKeepsTheRowsOnScreen() throws {
    /// So many files under their heading, then so many tabs.
    func show(_ q: QuickOpen, files: Int, tabs: Int) {
        let items = (0..<files + tabs).map {
            QuickOpen.Item(kind: $0 < files ? "File" : "Tab", icon: "", title: "\($0)", detail: "", action: {})
        }
        q.setRows(items, grouped: true)
        q.panel.layoutIfNeeded()
    }
    func looks(_ q: QuickOpen) -> [String] {
        ["\(q.panel.frame.height)"]
            + (0..<q.table.numberOfRows).map { row in
                let view = q.table.view(atColumn: 0, row: row, makeIfNecessary: true)
                return "\((view as? QuickOpenCell)?.title.stringValue ?? "heading") \(q.table.rect(ofRow: row))"
            }
    }
    let typed = palette()
    show(typed, files: 5, tabs: 2)
    let cells = Set(typed.table.allSubviews(of: QuickOpenCell.self))
    #expect(cells.count == 7)
    show(typed, files: 5, tabs: 2)
    #expect(Set(typed.table.allSubviews(of: QuickOpenCell.self)) == cells)

    let hand = Hand(window: typed.panel), third = try #require(typed.table.rowView(atRow: 2, makeIfNecessary: false))
    hand.point(third.spot())
    func isLit() -> Bool { third.layer?.sublayers?.contains { $0.backgroundColor != nil } == true }
    #expect(isLit())
    for (files, tabs) in [(1, 6), (2, 0), (9, 30)] {
        show(typed, files: files, tabs: tabs)
        let fresh = palette()
        show(fresh, files: files, tabs: tabs)
        #expect(looks(typed) == looks(fresh))
        if files == 1 { #expect(!isLit() && typed.table.rowView(atRow: 2, makeIfNecessary: false) === third) }
    }
}
