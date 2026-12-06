import AppKit
import KelpKit
import TerminalKit

extension PaneView {
    /// The right-click menu, like Terminal's, shown where the program in the terminal doesn't take the mouse itself.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let terminal = ghostty else { return nil }
        let menu = NSMenu()
        addLinkItems(
            to: menu, words: terminal.word(at: terminal.convert(event.locationInWindow, from: nil))?.texts ?? [])
        menu.addItem(
            withTitle: String(localized: "Copy"), action: #selector(GhosttyTerminalView.copy(_:)), keyEquivalent: ""
        ).target = terminal
        menu.items.last?.isEnabled = terminal.hasSelection
        menu.autoenablesItems = false
        menu.addItem(withTitle: String(localized: "Paste"), action: #selector(pasteHere), keyEquivalent: "").target =
            self
        menu.addItem(
            withTitle: String(localized: "Select All"), action: #selector(GhosttyTerminalView.selectAll(_:)),
            keyEquivalent: ""
        ).target = terminal
        menu.addItem(.separator())
        let shell = app.session(sessionId)?.isTerminal == true
        addSend(to: menu, selection: terminal.selection)
        menu.add(String(localized: "Find…")) { [weak self] in self?.showFind(nil) }
        if shell {
            menu.add(String(localized: "Clear")) { _ = terminal.perform(action: "clear_screen") }
            menu.add(String(localized: "Reset Terminal")) { [weak self] in self?.resetTerminal() }
        }
        if embedded { return menu }
        menu.addItem(.separator())
        menu.add(String(localized: "New Terminal to the Right")) { [weak self] in
            self?.focus()
            self?.app.workbench.splitTerminal(.right)
        }
        menu.add(String(localized: "New Terminal Below")) { [weak self] in
            self?.focus()
            self?.app.workbench.splitTerminal(.down)
        }
        return menu
    }
}
