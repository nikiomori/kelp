import AppKit
import GhosttyKit

/// A find step on its way: where the view was, and the card the match should land below.
struct SearchStep {
    let from: Double?
    weak var card: NSView?
    let at: ContinuousClock.Instant
}

extension GhosttyTerminalView {
    /// Steps to the next match or the previous one. Ghostty brings a match that's out of view to the top row, where the
    /// app's find `card` floats over it: such a match goes on two rows below the card.
    /// Limit: a match already in view stays where it is, under the card too, because Ghostty doesn't say where it is.
    public func stepSearch(forward: Bool, clearOf card: NSView?) {
        searchStep = SearchStep(from: scrolledTo, card: card, at: .now)
        perform(action: "navigate_search:" + (forward ? "next" : "previous"))
    }

    /// Where the scrollback is (offset 0 = its top). Moved right after a step, the view has the match on its top row,
    /// unless it stopped at the bottom.
    func scrolled(total: Double, offset: Double, length: Double) {
        scrollIndicator.show(total: total, offset: offset, length: length)
        scrolledTo = offset
        guard let step = searchStep, let card = step.card, !card.isHiddenOrHasHiddenAncestor, let surface,
            step.from != offset, offset + length < total,
            ContinuousClock.now - step.at < .seconds(1)
        else { return }
        searchStep = nil
        let box = convert(card.bounds, from: card)
        let cardBottom = isFlipped ? box.maxY : bounds.maxY - box.minY
        let row = Double(ghostty_surface_size(surface).cell_height_px) / (window?.backingScaleFactor ?? 2)
        let covered = Int(((cardBottom - Self.padY) / row).rounded(.up))
        perform(action: "scroll_to_row:\(max(0, Int(offset) - covered - 2))")
    }
}
