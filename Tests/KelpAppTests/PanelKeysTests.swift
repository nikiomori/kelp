import AppKit
import Testing

@testable import BuiltinAgents
@testable import KelpApp
@testable import KelpKit

/// Notes which item ran, and says whether an item is enabled.
@MainActor private final class Target: NSObject, NSMenuItemValidation {
    var off: Set<String> = []
    var ran: [String] = []
    func validateMenuItem(_ item: NSMenuItem) -> Bool { !off.contains(item.title) }
    @objc func act(_ sender: NSMenuItem) { ran.append(sender.title) }
}

@MainActor
struct PanelKeysTests {
    private static func key(_ text: String, _ mods: NSEvent.ModifierFlags = .command) -> NSEvent? {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0, context: nil,
            characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: 0)
    }

    /// Save, with nothing to save, gives its key to the next enabled item that has it: none when that item is off, has
    /// another key, or the key wasn't pressed (a click on File › Save).
    @Test(
        arguments: [
            ("s", nil, true, ["Sidebar"]),
            ("s", "Sidebar", false, []),
            ("e", nil, true, ["Inspector"]),
            ("x", nil, false, []),
            ("", nil, false, [])   // not a key: a click
        ] as [(String, String?, Bool, [String])])
    func saveHandsItsKeyOn(pressed: String, off: String?, passed: Bool, ran: [String]) throws {
        _ = NSApplication.shared
        let target = Target()
        target.off = Set([off].compactMap(\.self))
        let bar = NSMenu(), file = NSMenu(), view = NSMenu()
        for (menu, title, id, key) in [
            (file, "Save", "editor.save", "s"), (view, "Sidebar", "toggleSidebar", "s"),
            (view, "Inspector", "toggleInspector", "e")
        ] {
            let item = menu.addItem(withTitle: title, action: #selector(Target.act(_:)), keyEquivalent: key)
            item.target = target
            item.identifier = NSUserInterfaceItemIdentifier(id)
        }
        bar.addItem(withTitle: "File", action: nil, keyEquivalent: "").submenu = file
        bar.addItem(withTitle: "View", action: nil, keyEquivalent: "").submenu = view
        let event = pressed.isEmpty ? nil : Self.key(pressed)
        #expect(bar.passOn(event, from: "editor.save") == passed)
        #expect(target.ran == ran)
    }

    /// ⌘S is File › Save and View › Show Sidebar, Save first, so it saves in a tab that can and hands the key on
    /// elsewhere. ⌘E is Show Inspector's alone.
    @Test func sidebarAndInspectorKeys() throws {
        _ = testHome
        _ = NSApplication.shared
        let before = NSApp.mainMenu
        defer { NSApp.mainMenu = before }
        let delegate = AppDelegate(builtins: Builtins.all)
        delegate.app.extensions.reload()
        delegate.buildMenu()
        let leaves = try #require(NSApp.mainMenu).leaves().map(\.item)
        func holders(_ key: String) -> [String] {
            leaves.filter { Self.key(key).map($0.answers) == true }.compactMap { $0.identifier?.rawValue }
        }
        #expect(holders("s") == ["editor.save", "workbench.toggleSidebar"])
        #expect(holders("e") == ["workbench.toggleInspector"])
    }
}
