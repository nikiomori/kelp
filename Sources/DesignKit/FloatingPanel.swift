import AppKit

/// A card in a window of its own, over every app: it takes the keys without bringing Kelp forward, moves by its ground,
/// and Escape closes it (Quick Entry, connecting the OpenBot bots). It comes and goes as Quick Open does
/// (`NSWindow.floatIn`).
@MainActor
public final class FloatingPanel: NSPanel {
    /// What Escape does.
    public var onEscape: () -> Void = {}

    public init(width: CGFloat, _ content: NSView) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 0),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView], backing: .buffered, defer: true)
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(kind)?.isHidden = true
        }
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        // The card's ground, as Quick Open has; the window casts the shadow.
        isOpaque = false
        backgroundColor = .clear
        contentView = FloatingCard.ground(content, radius: Metrics.radiusXL)
    }

    override public var canBecomeKey: Bool { true }
    override public func cancelOperation(_ sender: Any?) { onEscape() }
}

extension PointerButton {
    /// A panel over another app takes the first click; a window behind it only comes forward.
    override open func acceptsFirstMouse(for event: NSEvent?) -> Bool { window is FloatingPanel }
}
