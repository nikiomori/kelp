import AppKit
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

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

    /// A key on two items is the first one's that can run. A hidden item gives its key away, unless it is there for the
    /// key alone.
    @Test(
        arguments: [
            ("s", [], nil, ["Save"]), ("s", ["Save"], nil, ["Sidebar"]), ("s", ["Save", "Sidebar"], nil, []),
            ("s", [], false, ["Sidebar"]), ("s", [], true, ["Save"]), ("x", [], nil, [])
        ] as [(String, Set<String>, Bool?, [String])])
    func aKeyIsTheFirstItemsThatCanRun(pressed: String, off: Set<String>, hidden: Bool?, ran: [String]) throws {
        _ = NSApplication.shared
        let target = Target(), bar = MenuBar()
        target.off = off
        for title in ["Save", "Sidebar"] {
            let menu = NSMenu()
            menu.addItem(withTitle: title, action: #selector(Target.act(_:)), keyEquivalent: "s").target = target
            bar.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = menu
        }
        if let hidden, let save = bar.leaves().first?.item {   // with its key, or without
            (save.isHidden, save.allowsKeyEquivalentWhenHidden) = (true, hidden)
        }
        _ = bar.performKeyEquivalent(with: try #require(Self.key(pressed)))
        #expect(target.ran == ran)
    }

    /// ⌘S is File › Save and View › Show Sidebar, Save first, so it saves in a tab that can and shows the sidebar
    /// elsewhere. ⌘E is Show Inspector's alone. No key stands on an item after one that can always run, where it would
    /// never get there, but for the editor's: it takes its keys before the menu bar does.
    @Test func everyKeyReachesWhatItStandsOn() throws {
        _ = testHome
        _ = NSApplication.shared
        let before = NSApp.mainMenu
        defer { NSApp.mainMenu = before }
        let delegate = AppDelegate(builtins: Builtins.tested)
        delegate.app.extensions.reload()
        delegate.buildMenu()
        let items = try #require(NSApp.mainMenu).leaves().map(\.item).filter(\.takesKeys)
        func holders(_ key: String, _ mods: NSEvent.ModifierFlags = .command) -> [NSMenuItem] {
            items.filter { Self.key(key, mods).map($0.answers) == true }
        }
        func ids(_ items: some Sequence<NSMenuItem>) -> [String] { items.compactMap { $0.identifier?.rawValue } }
        #expect(ids(holders("s")) == ["editor.save", "workbench.toggleSidebar"])
        #expect(ids(holders("e")) == ["workbench.toggleInspector"])
        for item in items where !item.keyEquivalent.isEmpty {
            let having = holders(item.keyEquivalent, item.keyEquivalentModifierMask)
            // With nothing open, what can run now always can.
            let always = having.firstIndex { $0.target !== delegate || delegate.validateMenuItem($0) } ?? having.count
            #expect(ids(having.dropFirst(always + 1)).allSatisfy { $0.hasPrefix("editor.") }, "\(ids(having))")
        }
    }
}
