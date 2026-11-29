import AppKit
import DesignKit
import Testing

@testable import BuiltinFiles

/// Popovers made from a view open at its size, its text column inside the popover's inset, as the system's do.
@MainActor
struct PopoverColumnTests {
    /// A popover holding a view opens at the view's size and its inset, with no layout pass of its own first.
    @Test func aPopoverOpensAtItsContentsSize() throws {
        let content = NSView()
        content.widthAnchor.constraint(equalToConstant: Metrics.popoverWidth).isActive = true
        content.heightAnchor.constraint(equalToConstant: Metrics.popoverWidth / 2).isActive = true
        let holder = try #require(Popover.make(content).contentViewController?.view)
        #expect(holder.frame.width == Metrics.popoverWidth + 2 * Metrics.popoverInset)
        #expect(holder.frame.height == Metrics.popoverWidth / 2 + 2 * Metrics.popoverInset)
    }

    /// Export Video's options take the whole text column, and the popover gives them its inset.
    @Test func exportOptionsFillTheTextColumn() throws {
        let options = MotionExportPopover(MotionExport(), stage: (width: 1280, height: 720), recent: []) { _ in }
        let column = try #require(options.content() as? NSStackView)
        column.frame.size = column.fittingSize
        column.layoutSubtreeIfNeeded()
        #expect(column.frame.width == Metrics.popoverWidth)
        #expect(column.edgeInsets.left == 0 && column.edgeInsets.right == 0)
        let foot = try #require(column.arrangedSubviews.first { ($0 as? NSStackView)?.orientation == .horizontal })
        #expect(foot.frame.width == Metrics.popoverWidth)
    }
}
