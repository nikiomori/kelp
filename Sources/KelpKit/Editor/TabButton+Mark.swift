// What says on a tab that an agent works with something: the mark after the agent's name, the glow of the thing's
// own tab, and the full ink of the tabs of the chat in the light.
import AppKit
import DesignKit

extension TabButton {
    func prepareMark() {
        workMark.radius = nil
        workMark.linesUpDrawn = true
        workMark.imagePosition = .imageOnly
        workMark.isHidden = true
        workMark.onClick = { [weak self] in self?.item?.mark?.open?() }
    }

    /// Shows the mark after the title. It fades from one look to the next (lit, grey, with a check).
    func showMark(_ mark: RowMark?) {
        workMark.isHidden = mark == nil
        workMark.toolTip = mark?.tip
        guard let mark, let symbol = mark.symbol else { return }
        let now = [symbol, "\(mark.checked)", mark.tint?.hexString ?? ""].joined(separator: " ")
        guard workMark.identifier?.rawValue != now else { return }
        if window != nil, workMark.identifier != nil { workMark.crossfade() }
        workMark.identifier = .init(now)
        workMark.image = Self.markImage(symbol, tint: mark.tint ?? .secondaryLabelColor, checked: mark.checked)
    }

    /// The mark's symbol in its colour, with a small grey check after it when `checked`. Its colours are read again at
    /// each draw, so they follow light and dark.
    static func markImage(_ symbol: String, tint: NSColor, checked: Bool) -> NSImage {
        var images = [(image: NSImage.symbol(symbol, size: Metrics.iconSmall), color: tint)]
        if checked, let check = NSImage.symbol("checkmark").withSymbolConfiguration(.chrome(Metrics.markCorner)) {
            images.append((check, .secondaryLabelColor))
        }
        let gap = Metrics.lineGap
        let width = images.reduce(0) { $0 + $1.image.size.width } + gap * CGFloat(images.count - 1)
        let height = images.map(\.image.size.height).max() ?? 0
        return NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for (image, color) in images {
                let place = NSRect(
                    x: x, y: (height - image.size.height) / 2, width: image.size.width, height: image.size.height)
                let tinted = NSImage(size: image.size, flipped: false) { rect in
                    image.draw(in: rect)
                    color.set()
                    rect.fill(using: .sourceAtop)
                    return true
                }
                tinted.draw(in: place)
                x = place.maxX + gap
            }
            return true
        }
    }

    /// The glow runs round the plate's edge. Cast by the whole tab, it would blur the words and fill the plate, which
    /// lets it through.
    func placeGlow() {
        let round = layer?.cornerRadius ?? 0
        let plate = CGPath(roundedRect: bounds, cornerWidth: round, cornerHeight: round, transform: nil)
        layer?.shadowPath = plate.copy(
            strokingWithWidth: Metrics.gapTight, lineCap: .round, lineJoin: .round, miterLimit: 0)
    }

    /// Lights the tab in the colour of the agent that works with what it shows.
    func showGlow() {
        let glow = item?.glow
        fadeBackground(to: glow.map { .fillTint($0) })
        layer?.shadowOffset = .zero
        layer?.shadowRadius = Metrics.iconGlow
        if let glow { layer?.shadowColor = glow.cgColor }
        layer?.animate("shadowOpacity", to: glow == nil ? 0 : 0.6, duration: Motion.fast, timing: .easeOut)
    }
}

extension TabButton {
    /// One of the tabs of the chat in the light (`TabStrip.lit`): it stays bright in a dimmed pane.
    var lit: Bool { item.map { strip?.lit.contains($0.id) == true } ?? false }
    /// While the pointer rests on a chat, a tab that isn't one of that chat's, as the sidebar greys the rows that
    /// aren't (`SidebarCell.outsideLight`).
    var outOfLight: Bool { strip?.pointing == true && !lit }

    /// Whether a tab's title is a step down from the ink, as its chat's name is in the sidebar
    /// (`SidebarCell.showRaised`): a paused agent's, but on the tab you're on, and a tab out of the light. Under the
    /// pointer, and at work, the title is in ink.
    static func dimTitle(paused: Bool, working: Bool, selected: Bool, outOfLight: Bool, hover: Bool) -> Bool {
        !hover && !working && (paused ? !selected || outOfLight : outOfLight)
    }

    /// The label's colour at `shade`, made in the tab's own look: the label's colour with an alpha keeps the look it
    /// was made in.
    func shade(_ shade: InkShade) -> NSColor {
        var color = NSColor.labelColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            color = NSColor(cgColor: NSColor.labelColor.ink(shade).cgColor) ?? color
        }
        return color
    }

    /// The tab came into the light or left it: its title changes ink in a fade.
    func showLit() {
        content?.crossfade()
        updateLook()
    }
}
