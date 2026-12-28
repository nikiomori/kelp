import AppKit

/// Holds a browser tab. While the focus is in the tab (the page or its address field), ⌘R reloads the page before the
/// menu bar can give the key to Run, as in Safari. Elsewhere ⌘R stays Run. ⌘F in the tab finds on the page. The keys of
/// the card the tab lies on (`PlaceGlance`) are the tab's too.
final class BrowserBox: NSView {
    var reload: () -> Void = {}
    var find: (NSFindPanelAction?) -> Void = { _ in }
    /// ⌘+, ⌘− and ⌘0 in the tab size the page (`PageZoom`); elsewhere they size the code and the terminals.
    var zoom: (Int) -> Void = { _ in }
    /// Whether a key of an extension's was pressed. ⌘ alone with a letter is Kelp's.
    var command: (NSEvent) -> Bool = { _ in false }
    /// Called when the tab came on screen or left it.
    var moved: () -> Void = {}

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        moved()
    }

    /// Answers Edit › Find and ⌘G from the page, which WKWebView doesn't answer, with the tab's find card.
    @objc func performFindPanelAction(_ sender: Any?) {
        find(NSFindPanelAction(rawValue: UInt((sender as? NSMenuItem)?.tag ?? 1)))
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        // ⌃Tab is the menu's. The page would take it to go to the next view of the window.
        if event.keyCode == 48, mods.subtracting(.shift) == .control {
            return NSApp.mainMenu?.performKeyEquivalent(with: event) == true
        }
        guard mods.contains(.command), let focus = window?.firstResponder as? NSView,
            focus.isDescendant(of: self) || focus is PlaceGlance && isDescendant(of: focus)
        else { return super.performKeyEquivalent(with: event) }
        if mods != .command, command(event) { return true }
        if let way = PageZoom.way(event) {
            zoom(way)
            return true
        }
        guard mods == .command else { return super.performKeyEquivalent(with: event) }
        // ⌘F is matched by key code, because a Russian layout sends another letter. Otherwise the address field's
        // editor would take it.
        if event.keyCode == 3 {
            find(nil)
            return true
        }
        guard event.charactersIgnoringModifiers?.lowercased() == "r" else {
            return super.performKeyEquivalent(with: event)
        }
        reload()
        return true
    }
}
