import AppKit
import Core
import DesignKit

/// The card the sidebar's list sits on, like the editor area's beside it: rounded, with a hairline round it, in the
/// terminal's background.
@MainActor
final class SidebarCard: NSView {
    var ink: SidebarInk? { didSet { needsDisplay = true } }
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
        layer?.backgroundColor = (ink?.bg ?? .textBackgroundColor).cgColor
        layer?.borderColor = (look.border ?? .separatorColor).cgColor
        layer?.borderWidth = look.borderWidth
        layer?.cornerRadius = look.radius
    }
}
