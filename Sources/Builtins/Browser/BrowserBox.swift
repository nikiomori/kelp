import AppKit
import WebKit

/// Holds a browser tab. While the focus is in the tab (the page or its address field), ⌘R reloads the page before the
/// menu bar can give the key to Run, as in Safari. Elsewhere ⌘R stays Run. ⌘F in the tab finds on the page. A page with
/// a use of its own for these keys has it: Google Docs finds with ⌘F, Figma zooms with ⌘+. The keys of the card the tab
/// lies on (`PlaceGlance`) are the tab's too.
final class BrowserBox: NSView {
    var reload: () -> Void = {}
    var find: (NSFindPanelAction?) -> Void = { _ in }
    /// ⌘+, ⌘− and ⌘0 in the tab size the page (`PageZoom`); elsewhere they size the code and the terminals.
    var zoom: (Int) -> Void = { _ in }
    /// Whether a page is there to hear a key: none under Kelp's own word about a failure, nor one whose process quit or
    /// hangs.
    var isHeard: () -> Bool = { false }
    /// Stops a load. Returns whether there was one.
    var stop: () -> Bool = { false }
    /// Whether the page has just given the pointer back at Esc (PagePointer.swift).
    var freed: () -> Bool = { false }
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
        guard let own = own(event, mods) else {
            // WebKit takes every key for its page first. One that isn't there gives none back.
            if focus is WKWebView, !isHeard(), NSApp.mainMenu?.performKeyEquivalent(with: event) == true { return true }
            return super.performKeyEquivalent(with: event)
        }
        // WebKit sends a key that the page has no use for once more, and doesn't take it then.
        if focus is WKWebView, isHeard(), super.performKeyEquivalent(with: event) { return true }
        own()
        return true
    }
    /// Esc gets here once the page had no use for it. It closes the card that the tab lies on, or else stops the load.
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, freed() { return }
        let isOnCard = sequence(first: self as NSView, next: \.superview).contains { $0 is PlaceGlance }
        if event.keyCode != 53 || isOnCard || !stop() { super.keyDown(with: event) }
    }
    /// What a key does in the tab.
    private func own(_ event: NSEvent, _ mods: NSEvent.ModifierFlags) -> (() -> Void)? {
        if let way = PageZoom.way(event) { return { self.zoom(way) } }
        guard mods == .command else { return nil }
        // ⌘F is matched by key code, because a Russian layout sends another letter. Otherwise the address field's
        // editor would take it.
        if event.keyCode == 3 { return { self.find(nil) } }
        return event.charactersIgnoringModifiers?.lowercased() == "r" ? reload : nil
    }
}
