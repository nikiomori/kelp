import AppKit

/// A window whose content runs under a transparent title bar (the main window, a place's own window). AppKit's title
/// bar lies behind the content there, so it never sees a double-click on it: the window takes one on the title bar's
/// empty part itself and does what System Settings › Desktop & Dock says, as other apps' title bars do.
@MainActor
@_spi(Window) public final class TitleBarWindow: NSWindow {
    /// What a double-click on a title bar does, from the system's setting (`AppleActionOnDoubleClick`).
    enum DoubleClick: Equatable {
        case zoom, minimize, nothing

        /// Limit: "Fill" (macOS 15) zooms, which fills the screen too but without the tiling margins: AppKit's own
        /// fill has no public call.
        init(setting: String?) {
            switch setting {
            case "Minimize": self = .minimize
            case "None": self = .nothing
            default: self = .zoom   // "Maximize", "Fill", or never set
            }
        }
    }

    public override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, event.clickCount == 2, isEmptyTitleBar(at: event.locationInWindow) {
            switch DoubleClick(setting: UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick")) {
            case .zoom: performZoom(nil)
            case .minimize: performMiniaturize(nil)
            case .nothing: break
            }
            return
        }
        super.sendEvent(event)
    }

    /// Whether `point` (in the window) is in the title bar's band and on nothing that takes clicks itself: the same
    /// places a drag moves the window from, which is anything but a control (`TabButton`).
    func isEmptyTitleBar(at point: NSPoint) -> Bool {
        guard point.y >= contentLayoutRect.maxY, let hit = contentView?.superview?.hitTest(point) else { return false }
        return hit.mouseDownCanMoveWindow && !sequence(first: hit, next: \.superview).contains { $0 is NSControl }
    }
}
