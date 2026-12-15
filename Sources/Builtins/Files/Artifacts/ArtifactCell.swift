import AppKit
import Core
import DesignKit
import KelpKit

/// The row for a page. Under the pointer, the row's time is swapped for ↗ (when the row has one), and the row tells
/// the panel, which shows the page's card. A page the chat in front uses is in full ink, the others go grey, as quiet
/// projects do in the sidebar (`show`).
final class ArtifactCell: NSStackView, Hoverable {
    /// How loud the row is: as any list's (no chat in front uses a page), in full ink, or grey.
    enum Look { case plain, used, quiet }

    var onHover: (Bool) -> Void = { _ in }
    /// The parts the ink colours. A row whose agents are on it now has no time, and only a page on claude.ai a logo.
    var icon = NSImageView(), name = NSTextField(), when: NSTextField?
    var logo: (view: NSImageView, colour: NSImage, grey: NSImage)?
    let pen = InkPen()
    private(set) var look = Look.plain
    private var ink: SidebarInk?, hovering = false

    func setHover(_ on: Bool) {
        hovering = on
        colourName()
        if let out = arrangedSubviews.last as? NSImageView, arrangedSubviews.count > 1 {
            if out.isHidden == on, window != nil { crossfade() }   // the time and ↗ fade into each other, as Stop does
            out.isHidden = !on
            arrangedSubviews[arrangedSubviews.count - 2].isHidden = on
        }
        onHover(on)
    }

    /// Shows the row in `look`. `written` is for another chat coming in front: a name that turns grey, or back, is
    /// written over by the pen, while its icon and time fade.
    func show(_ look: Look, _ ink: SidebarInk, written: Bool) {
        let turns = (look == .quiet) != (self.look == .quiet)
        let old = written && turns ? InkPen.old(name) : nil
        if old != nil { ([icon, when, logo?.view] as [NSView?]).forEach { $0?.crossfade(Motion.appear) } }
        self.look = look
        self.ink = ink
        colourName()
        icon.contentTintColor =
            switch look {
            case .plain: .secondaryLabelColor
            case .used: ink(.line)
            case .quiet: ink(.faint)
            }
        when?.textColor = look == .quiet ? ink(.faint) : .secondaryLabelColor
        if let logo {
            logo.view.image = look == .quiet ? logo.grey : logo.colour
            logo.view.alphaValue = look == .quiet ? 0.5 : 1
        }
        // A name's ink says nothing to VoiceOver, so the icon does.
        icon.setAccessibilityLabel(look == .used ? String(localized: "Used by this chat") : nil)
        if let old { pen.write(name, over: old, in: self, ink: ink(.full)) }
    }

    /// A grey name is in full ink under the pointer.
    private func colourName() {
        guard let ink, look != .plain else { return name.textColor = .labelColor }
        name.textColor = look == .quiet && !hovering ? ink(.dim) : ink(.full)
    }
}
