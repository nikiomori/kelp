// The chats' list beside a web page: the same list, cut to its icons. Under the pointer it comes out over the page, as
// wide as it was, and no icon moves.
import AppKit
import Core
import DesignKit

/// Whether the list is cut to its icons, and is open over the page meanwhile.
@MainActor
struct ListCut {
    fileprivate(set) var isOn = false, isOpen = false
    fileprivate var hold: WidthHold?
    /// How wide the card was in sight before its last change (`glide`).
    fileprivate var from: CGFloat?
    fileprivate let rest = Debounce()
    fileprivate var hidesNames: Bool { isOn && !isOpen }
}

extension SidebarController {
    /// How wide the cut list's column is: its card, and the gap at the window's edge.
    static let cutWidth: CGFloat = 72
    /// Where a row's icon ends, with the mark on its corner.
    private static let iconEnd = SidebarCell.lead + Metrics.iconSlot + Metrics.gapTight

    /// What stands on the card, which keeps its width while the card is cut.
    private var content: NSView? { listCard?.subviews.first }
    private var dock: SideDock? { view.superview?.superview as? SideDock }
    private var lists: [SidebarController] { [self, chats].compactMap { $0 } }

    /// Cuts the list, or shows all of it. The caller gives it its width then, and has its edge go there (`glide`).
    func cut(_ on: Bool) {
        guard on != cut.isOn, let card = listCard, let content else { return }
        cut.from = shownWidth
        if on {
            cut.hold = WidthHold(content, in: card, edge: .trailing, width: content.frame.width)
        } else {
            cut.hold?.release()
        }
        cut.rest.cancel()
        lists.forEach { ($0.cut.isOn, $0.cut.isOpen) = (on, false) }
        if !on { cover(false) }
        card.onPointer = { [weak self] in self?.pointer($0) }
        showNames()
        summary.isCut = on
    }

    /// Opens the cut list over what is beside it, or closes it again.
    func openCut(_ on: Bool) {
        guard cut.isOn, on != cut.isOpen, let dock, let content else { return }
        cut.rest.cancel()
        cut.from = shownWidth
        for list in lists {
            list.cut.isOpen = on
            if !on { list.card.close() }
        }
        if on { cover(true) }
        showNames()
        summary.isCut = !on
        dock.reach(on ? content.frame.width + Card.gap : nil)
        dock.superview?.layoutSubtreeIfNeeded()
        glide()
    }
    private var shownWidth: CGFloat? {
        (listCard?.layer?.presentation() ?? listCard?.layer)?.bounds.width
    }
    /// Shows the card's edge going from where it was to where it stands now, laid out once.
    func glide() {
        guard let card = listCard, let from = cut.from else { return }
        cut.from = nil
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {   // Core Animation runs it on the main thread
                if self?.cut.isOpen == false { self?.cover(false) }
            }
        }
        if !Motion.reduced, from != card.frame.width {
            let edge = CABasicAnimation(keyPath: "bounds.size.width")
            edge.fromValue = from
            edge.toValue = card.frame.width
            edge.duration = Motion.appear
            edge.timingFunction = Motion.soft
            card.layer?.add(edge, forKey: "glide")
        }
        CATransaction.commit()
    }
    /// Over a page, the card has a ground of its own and a shadow.
    private func cover(_ on: Bool) {
        listCard?.isOver = on
        dock?.shadow = on ? .floating : nil
    }

    private func pointer(_ isInside: Bool) {
        guard cut.isOn else { return }
        guard isInside else { return leaveCut() }
        cut.rest.after(Motion.edgeRest) { [weak self] in self?.openCut(true) }
    }
    /// Closes the open list once the pointer is off it, and off a card of it, and nothing in it is in use.
    func leaveCut() {
        cut.rest.cancel()
        guard cut.isOpen, listCard?.pointerInside == false else { return }
        guard isInUse else { return openCut(false) }
        cut.rest.after(Motion.base) { [weak self] in self?.leaveCut() }
    }
    private var isInUse: Bool {
        lists.contains { $0.renaming != nil || $0.outline.menuRow >= 0 }
            || view.window?.childWindows?.contains {
                let margin = -2 * Metrics.gapWide
                return $0.isVisible && $0.frame.insetBy(dx: margin, dy: margin).contains(NSEvent.mouseLocation)
            } == true
    }

    /// Fades the names out, or in: all but the icons, in the rows and in the blocks at the foot.
    private func showNames() {
        for list in lists {
            list.outline.enumerateAvailableRowViews { row, _ in
                for case let cell as NSTableCellView in row.subviews {
                    (cell as? SidebarCell)?.update()   // the icon says more while it is alone
                    (cell as? SidebarCell)?.showAction()
                    list.cutNames(of: cell, fading: true)
                }
            }
        }
        cutFoot(fading: true)
        addProject?.animator().alphaValue = cut.hidesNames ? 0 : 1
    }
    /// The same for a row as it is made.
    func cutNames(of cell: NSView?, fading: Bool = false) {
        cell?.cut(at: cut.hidesNames ? Self.iconEnd : nil, fading: fading)
    }
    func cutFoot(fading: Bool = false) {
        for block in sections?.arrangedSubviews ?? [] {
            let end = block === profileRow ? profileRow.marksEnd : SidebarOutline.lead + Self.iconEnd
            block.cut(at: cut.hidesNames ? end : nil, fading: fading)
        }
    }
}

/// Lets through what stands before a line, and as much of the rest as it is told.
private final class CutMask: CALayer {
    let rest = CALayer()
    init(at x: CGFloat) {
        super.init()
        let far: CGFloat = 10_000, icons = CALayer()   // past any row, so it needn't follow its size
        icons.frame = CGRect(x: -far, y: -far, width: far + x, height: 2 * far)
        rest.frame = CGRect(x: x, y: -far, width: far, height: 2 * far)
        for part in [icons, rest] {
            part.backgroundColor = .black
            addSublayer(part)
        }
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }
}

extension NSView {
    /// Leaves in sight only what stands before `x`; without it, all of the view again.
    func cut(at x: CGFloat?, fading: Bool) {
        if let x, !(layer?.mask is CutMask) {
            wantsLayer = true
            layer?.mask = CutMask(at: x)
        }
        guard let mask = layer?.mask as? CutMask else { return }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {   // Core Animation runs it on the main thread
                if mask.rest.opacity == 1, self?.layer?.mask === mask { self?.layer?.mask = nil }
            }
        }
        mask.rest.animate("opacity", to: x == nil ? 1 : 0, duration: fading ? Motion.fast : 0)
        CATransaction.commit()
    }
    /// Whether only its icon is in sight.
    var showsIconAlone: Bool { (layer?.mask as? CutMask)?.rest.opacity == 0 }
}
