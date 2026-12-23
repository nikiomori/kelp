import AppKit
import Core
import DesignKit

/// The card a side panel sits on (the sidebar's list, the inspector's panel), as round as the editor area's beside it.
/// On the window's glass it is a veil of the editor card's colour: the desktop still tints it, but can't make its text
/// hard to read. On a theme's own ground, and where the user made the window see-through, it is a frame alone.
@MainActor
final class SidebarCard: NSView {
    var look = WindowLook() { didSet { needsDisplay = true } }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        let veiled = look.surface == nil && !look.seeThrough
        layer?.backgroundColor =
            veiled ? (look.card ?? .windowBackgroundColor).withAlphaComponent(NSColor.glassVeil).cgColor : nil
        layer?.borderColor = (look.border ?? .separatorColor).cgColor
        layer?.borderWidth = look.borderWidth
        layer?.cornerRadius = look.radius
    }
}
