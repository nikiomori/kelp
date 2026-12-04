import AppKit
import Core
import SwiftUI
import TestSupport
import Testing

@testable import KelpApp
@testable import KelpKit

/// ⌘P with its panel built, not shown, listing the settings (no menu bar in a test).
@MainActor private func palette() -> QuickOpen {
    _ = testHome
    _ = NSApplication.shared
    let app = AppModel(builtins: Builtins.all)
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
    let app = AppModel(builtins: Builtins.all), target = Target()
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
