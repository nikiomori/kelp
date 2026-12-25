import AppKit
import Core
import DesignKit

/// The card a side panel sits on (the sidebar's list, the inspector's panel), as round as the editor area's beside it.
/// On the window's glass it is a veil of the editor card's colour: the desktop still tints it, but can't make its text
/// hard to read. On a theme's own ground, and where the user made the window see-through, it is a frame alone.
@MainActor
final class SidebarCard: NSView {
    var look = WindowLook() { didSet { needsDisplay = true } }
    /// Whether it lies over a tab or a page, which its ground then covers whole.
    var isOver = false { didSet { needsDisplay = true } }
    /// Told as the pointer comes over it and leaves.
    var onPointer: ((Bool) -> Void)? {
        didSet { if oldValue == nil, onPointer != nil { _ = trackPointer(.activeInKeyWindow) } }
    }
    override func mouseEntered(with event: NSEvent) { onPointer?(true) }
    override func mouseExited(with event: NSEvent) { onPointer?(false) }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        let veiled = look.surface == nil && !look.seeThrough, ground = look.card ?? .windowBackgroundColor
        layer?.backgroundColor =
            isOver
            ? ground.withAlphaComponent(1).cgColor
            : veiled ? ground.withAlphaComponent(NSColor.glassVeil).cgColor : nil
        layer?.borderColor = (look.border ?? .separatorColor).cgColor
        layer?.borderWidth = look.borderWidth
        layer?.cornerRadius = look.radius
    }
}
