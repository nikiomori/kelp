import DesignKit
import SwiftUI

/// The field's words with the settings at their right end, on one line. Words that need more take the whole width, with
/// the settings under them at the right; so do the field's own words in a pane too narrow for both, and what is typed
/// there then, so the first letter doesn't move the field. While something else stands in the settings' place, a third,
/// hidden view is as wide as they are.
struct ChatFieldLine: Layout {
    /// How wide the field's own words are on one line, and what is typed. nil for more than a line.
    let says: CGFloat, typed: CGFloat?
    static let gap = Metrics.inset, under = Metrics.gapWide

    /// The width of the words beside `settings`, or nil where they don't fit there, or the field's own don't beside the
    /// settings `atRest`.
    func beside(_ width: CGFloat, _ settings: CGFloat, atRest: CGFloat) -> CGFloat? {
        let left = width - settings - Self.gap
        guard let typed, typed <= left, says <= width - atRest - Self.gap else { return nil }
        return left
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        let (words, settings) = frames(width, subviews)
        return CGSize(width: width, height: max(words.maxY, settings.maxY))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (words, settings) = frames(bounds.width, subviews)
        for (view, frame) in zip(subviews, [words, settings]) {
            view.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .init(frame.size))
        }
    }

    private func frames(_ width: CGFloat, _ views: Subviews) -> (words: CGRect, settings: CGRect) {
        func size(_ view: Int, _ width: CGFloat?) -> CGSize {
            views[view].sizeThatFits(.init(width: width, height: nil))
        }
        let line = size(1, nil)
        if let left = beside(width, line.width, atRest: views.count > 2 ? size(2, nil).width : line.width) {
            let words = size(0, left).height, height = max(words, line.height)
            return (
                CGRect(x: 0, y: (height - words) / 2, width: left, height: words),
                CGRect(x: width - line.width, y: height - line.height, width: line.width, height: line.height)
            )
        }
        // As far in from the field's right side as from its left.
        let words = size(0, width - Self.under).height, settings = size(1, width), top = Metrics.gapTight
        return (
            CGRect(x: 0, y: top, width: width - Self.under, height: words),
            CGRect(
                x: width - settings.width, y: top + words + Self.under, width: settings.width, height: settings.height)
        )
    }
}
