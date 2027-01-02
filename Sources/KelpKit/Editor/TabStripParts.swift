// The tab strip's parts: an item it shows, its scroll, the capsule's buttons, a view's snapshot, a title's least width.
import AppKit
import Core
import DesignKit
import WorkbenchKit

extension TabStrip {
    struct Item: Equatable {
        let id: String
        var title: String
        var icon: NSImage?
        var toolTip: String?
        var edited = false
        /// A session's marks (its state, context ring, commands beside it), as its tab says them.
        var badge: TabBadge?
        /// A run's colour (from the Run menu): its tab glows steadily in that colour, below any call for attention.
        var run: NSColor?
        /// An agent's tab: under the pointer it shows the sidebar's card for that agent instead of a tooltip.
        var card: SidebarItem.Kind?
        /// The folder that tells it apart from a namesake ("apps/web"), shown dimmed after the title. Such a title
        /// truncates in the middle, so the folder stays.
        var folder: String?
        /// A mark after the title in blue, the user's own colour: a page an agent drives with the user's login.
        var trailing: NSImage?
        /// A muted agent's or terminal's tab: a grey crossed-out bell after the title, as a muted row has, so a finish
        /// that makes no sound isn't taken for a missed banner.
        var muted = false
        /// A built-in's mark after an agent's name (`RowMark`, `.tab`), such as the database it works with.
        var mark: RowMark?
        /// The agent's colour, on the tab of something an agent works with (`TabProvider.glow`): the tab glows in it.
        var glow: NSColor?
        /// The speaker after a web page's title, which a click mutes and unmutes.
        var sound: TabSound?
        /// Who has the page an agent drives in this tab, nil for any other tab and while the user has it: the tab and
        /// its pane are drawn in one outline (`HoldOutline`).
        var hold: PageHold?
        /// The line under a page's title while it shows in the pages' half: there it is in front, as a tab is in a
        /// pane.
        var line = TabButton.Line.none
    }
}

/// A page an agent has, as its tab and pane show it, in the order they call for the user: the agent has done nothing
/// there lately, it acts there now, or it waits for the user to answer.
package enum PageHold: Comparable, Sendable { case waiting, acting, asks }

extension TabStrip.Item {
    /// The title as the tab shows it: the name in `color`, then its folder in `dim`.
    func shownTitle(font: NSFont, color: NSColor, dim: NSColor) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = folder == nil ? .byTruncatingTail : .byTruncatingMiddle
        let text = NSMutableAttributedString(
            string: title, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
        if let folder {
            text.append(
                .init(string: " — " + folder, attributes: [.font: font, .foregroundColor: dim, .paragraphStyle: style]))
        }
        return text
    }
}

/// The tabs' scroll. It only goes sideways, so a mouse wheel's turn up or down moves the tabs sideways, down to the
/// right. A trackpad's sideways swipe scrolls them as ever, on AppKit's own thread: the turn is read by a watch on the
/// window's scroll events, because a scroll view that overrides `scrollWheel` scrolls on the main thread only.
final class StripScroll: NSScrollView {
    private var wheelWatch: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        wheelWatch.map(NSEvent.removeMonitor)
        wheelWatch = window.flatMap { _ in
            NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                // AppKit calls a local monitor on the main thread.
                let turned = MainActor.assumeIsolated {
                    guard let self, event.window === self.window,
                        self.bounds.contains(self.convert(event.locationInWindow, from: nil))
                    else { return false }
                    return self.turnSideways(event)
                }
                return turned ? nil : event
            }
        }
    }

    /// Moves the tabs sideways for an up or down turn over a strip that overflows, and returns whether it did; any
    /// other scroll goes on to the scroll view.
    func turnSideways(_ event: NSEvent) -> Bool {
        let room = (documentView?.frame.width ?? 0) - contentView.bounds.width
        guard room > 0, event.scrollingDeltaX == 0, event.scrollingDeltaY != 0 else { return false }
        let step = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : horizontalLineScroll)
        contentView.scroll(
            to: NSPoint(x: min(max(contentView.bounds.minX - step, 0), room), y: contentView.bounds.minY))
        reflectScrolledClipView(contentView)
        return true
    }
}

@MainActor
/// A pane's new-agent or "+" button: a bare glyph that brightens under the pointer, as the sidebar's "+" does, and
/// springs when clicked (`PointerButton`).
final class CapsuleSegment: PointerButton {
    private var images: (pointed: NSImage?, atRest: NSImage?)?
    private var pointed = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        imagePosition = .imageOnly
        radius = nil
        bare = true
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Shows `image` under the pointer and `atRest` otherwise.
    func show(_ image: NSImage?, atRest: NSImage?) {
        images = (image, atRest)
        self.image = pointed ? image : atRest
    }
    private func follow(_ on: Bool) {
        pointed = on
        guard let images else { return }
        let next = on ? images.pointed : images.atRest
        guard next !== image else { return }
        crossfade()   // the logo's colour comes as the fill under it fades in, not in one frame
        image = next
    }
    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        follow(true)
    }
    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        follow(false)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        follow(false)
    }
}

extension NSView {
    /// Returns what the view shows now as an image (for a dragged tab or pane).
    @_spi(Window) public func snapshot() -> NSImage {
        let img = NSImage(size: bounds.size)
        if let rep = bitmapImageRepForCachingDisplay(in: bounds) {
            cacheDisplay(in: bounds, to: rep)
            img.addRepresentation(rep)
        }
        return img
    }
}

extension TabButton {
    /// Returns the width of up to `letters` letters of `text` (all of a shorter text), so many tabs don't leave four
    /// letters of each.
    static func minTitle(_ text: String, font: NSFont, letters: Int = 12) -> CGFloat {
        let most = NSAttributedString(string: String(repeating: "n", count: letters), attributes: [.font: font]).size()
            .width
        return ceil(min(most, NSAttributedString(string: text, attributes: [.font: font]).size().width))
    }
}
