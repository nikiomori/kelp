import AppKit

/// Keeps Kelp's windows on their display: a frame saved on a larger one, or a display that went or shrank, left a
/// window running past the screen's edge with no corner to grab.
extension NSWindow {
    /// Moves and shrinks the window into its display's visible part (the main display's when it is on none). A window
    /// in full screen is left alone.
    func keepOnScreen() {
        guard !styleMask.contains(.fullScreen), let visible = (screen ?? NSScreen.main)?.visibleFrame else { return }
        let fitted = Self.fitted(frame, in: visible)
        if fitted != frame { setFrame(fitted, display: isVisible) }
    }

    /// `frame` within `visible`: no larger than it, its top kept where it can be, then moved in from any edge.
    static func fitted(_ frame: NSRect, in visible: NSRect) -> NSRect {
        let width = min(frame.width, visible.width), height = min(frame.height, visible.height)
        let x = min(max(frame.minX, visible.minX), visible.maxX - width)
        let y = min(max(frame.maxY - height, visible.minY), visible.maxY - height)
        return NSRect(x: x, y: y, width: width, height: height)
    }
}
