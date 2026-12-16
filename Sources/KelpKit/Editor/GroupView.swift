import AppKit
import DesignKit

/// One editor group: its tab strip over the selected tab's content. Dropping a tab on an edge splits the group.
@MainActor
final class GroupView: NSView {
    let groupId: String
    let strip = TabStrip()
    let container = NSView()   // what shows the selected tab
    let hint = DropHint()
    private(set) weak var shown: NSView?
    private let veil = Veil()
    /// A glow along the inside of the content's edges when the tab's agent calls for you (it clears once you've looked
    /// or answered). It keeps to the edge, a line and a short light, and leaves the text under it untinted.
    private let ring = EdgeGlow(radius: Metrics.radiusSM, spread: 6, strength: 0.35, line: 0.9, width: 1.5)
    var attention: NSColor? {
        didSet { if attention != oldValue { ring.show(attention, breathing: breathing) } }
    }
    /// The outline of the tabs whose page an agent has, the chosen one's going on round the content.
    private let outline = HoldOutline()
    /// The glow breathes while the agent waits for an answer (it stays still with Reduce Motion).
    var breathing = false {
        didSet { if breathing != oldValue { ring.show(attention, breathing: breathing) } }
    }
    var onDropTab: ((String, NSRectEdge?) -> Void)?   // nil edge = into this group
    /// What the tab dragged now does in the middle in place of coming into this group, nil for most: a web page goes to
    /// the chat shown here (`ChatGift`).
    struct TabGift { let icon: NSImage?, words: String, give: () -> Void }
    var giftTab: ((NSPasteboard) -> TabGift?)?
    /// Files from Finder or the Files panel, dropped on a tab that isn't a terminal (a terminal types their paths).
    var onDropFiles: (([URL]) -> Void)?
    /// Handles a tab dropped right at an outer side of the whole editor area, which splits along all of it.
    var onDropOuter: ((String, NSRectEdge) -> Void)?
    /// The editor area's frame in window coordinates (nil when there is none), and a hint drawn across it.
    var editorFrame: (() -> NSRect?)?
    var showOuterHint: ((NSRectEdge?) -> Void)?
    /// Whether this is a pane without focus, among several. Such a pane fades toward the terminal's background (Ghostty
    /// does the same).
    var dimmed = false {
        didSet {
            guard dimmed != oldValue else { return }
            veil.layer?.backgroundColor = themes.terminalBackground.withAlphaComponent(Metrics.paneDim).cgColor
            if dimmed {
                veil.alphaValue = 0
                veil.isHidden = false
            }
            NSAnimationContext.runAnimationGroup(
                { ctx in
                    ctx.duration = Motion.duration(Motion.fast)
                    veil.animator().alphaValue = dimmed ? 1 : 0
                },
                completionHandler: { [weak self] in
                    MainActor.assumeIsolated {   // AppKit runs the completion on the main thread
                        if let self, !self.dimmed { self.veil.isHidden = true }
                    }
                })
        }
    }

    private let themes: ThemeManager

    init(groupId: String, themes: ThemeManager) {
        self.groupId = groupId
        self.themes = themes
        super.init(frame: .zero)
        veil.wantsLayer = true
        veil.isHidden = true
        for subview in [strip, container, veil, ring] as [NSView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            addSubview(subview)
        }
        outline.translatesAutoresizingMaskIntoConstraints = false
        addSubview(outline)
        outline.shapes = { [weak self] in self?.holdShapes() ?? [] }
        strip.onArranged = { [weak self] in self?.outline.needsDisplay = true }
        addSubview(hint)
        // A pane smaller than what its tab needs cuts the tab at its far edges, under the window's own size: held at
        // required, each pane split off beside or under the others widened or heightened the window past the screen.
        clipsToBounds = true
        let fits = NSLayoutConstraint.Priority.windowSizeStayPut - 10
        NSLayoutConstraint.activate([
            strip.topAnchor.constraint(equalTo: topAnchor), strip.leadingAnchor.constraint(equalTo: leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: trailingAnchor),
            container.topAnchor.constraint(equalTo: strip.bottomAnchor),
            container.leadingAnchor.constraint(equalTo: leadingAnchor),
            container.trailingAnchor.constraint(equalTo: trailingAnchor).withPriority(fits.rawValue),
            container.bottomAnchor.constraint(equalTo: bottomAnchor).withPriority(fits.rawValue),
            veil.topAnchor.constraint(equalTo: container.topAnchor),
            veil.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            veil.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            veil.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            ring.topAnchor.constraint(equalTo: container.topAnchor, constant: 1),
            ring.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -1),
            ring.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 1),
            ring.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -1),
            outline.topAnchor.constraint(equalTo: topAnchor), outline.bottomAnchor.constraint(equalTo: bottomAnchor),
            outline.leadingAnchor.constraint(equalTo: leadingAnchor),
            outline.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        registerForDraggedTypes([.kelpTab, .fileURL])
        strip.onDropFile = { [weak self] drag, inFront in self?.drop(drag, inFront: inFront) ?? false }
        track(owner: self) {
            themes.look.card
        } changed: { [strip] in
            strip.fill = $0
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        outline.needsDisplay = true
    }

    /// The outlines of the tabs whose page an agent has: the chosen tab's goes round the content too, a tab behind
    /// another's round that tab alone.
    func holdShapes() -> [HoldOutline.Shape] {
        let content = container.convert(container.bounds, to: outline)
        return strip.holds(in: outline).map { tab in
            let frame = tab.frame.insetBy(dx: 0, dy: Self.tabInset)
            return HoldOutline.Shape(
                path: HoldOutline.outline(tab: frame, content: tab.chosen ? content : nil), hold: tab.hold)
        }
    }
    /// How far the outline keeps from the strip's top and bottom round a tab.
    private static let tabInset: CGFloat = 3

    func show(_ content: NSView?) {
        guard content !== shown || content?.superview !== container else { return }
        // Remove the old view only if it's still here, because a tab moved to another group took its view along.
        if shown?.superview === container {
            if content != nil { container.crossfade() }   // one tab's content fades into the next
            shown?.removeFromSuperview()
        }
        shown = content
        guard let content else { return }
        content.removeFromSuperview()
        container.pin(content)
    }

    /// After a switch: the tab strip settles at once and the content, with what lies over it, `delay` later.
    func settle(after delay: TimeInterval) {
        strip.settleIn(after: 0)
        for part in [container, veil, ring, outline] as [NSView] { part.settleIn(after: delay) }
    }

    // MARK: tab dropped on the content: an edge splits, the middle moves the tab here or gives its page to the chat

    /// Returns the side of this group that is also a side of the editor area, when the drop is within 18 pt of it.
    private func outerEdge(_ sender: NSDraggingInfo) -> NSRectEdge? {
        guard let area = editorFrame?() else { return nil }
        let me = convert(bounds, to: nil), point = sender.draggingLocation, near: CGFloat = 18
        if abs(me.minX - area.minX) < 1, point.x - me.minX < near { return .minX }
        if abs(me.maxX - area.maxX) < 1, me.maxX - point.x < near { return .maxX }
        if abs(me.maxY - area.maxY) < 1, me.maxY - point.y < near, point.y < me.maxY - strip.frame.height {
            return .maxY
        }
        if abs(me.minY - area.minY) < 1, point.y - me.minY < near { return .minY }
        return nil
    }
    private func edge(_ sender: NSDraggingInfo) -> NSRectEdge? {
        let point = container.convert(sender.draggingLocation, from: nil), inner = container.bounds
        guard inner.width > 0, inner.height > 0 else { return nil }
        let fx = point.x / inner.width, fy = point.y / inner.height
        let nearest = min(fx, 1 - fx, fy, 1 - fy)
        guard nearest < 0.25 else { return nil }
        if nearest == fx { return .minX }
        if nearest == 1 - fx { return .maxX }
        return nearest == fy ? .minY : .maxY
    }
    private func showHint(_ edge: NSRectEdge?, _ gift: TabGift? = nil) {
        var hintFrame = DropHint.across(container.frame)
        if let edge { hintFrame = hintFrame.share(1 / 2, from: edge) }
        hint.say(gift?.words, icon: gift?.icon)
        hint.show(hintFrame)
    }
    /// A file dropped on a tab of this group (`TabButton`) or on its agent's sidebar row. On the tab in front, which
    /// spring-loading brings a held one to, it lands as on the pane: the pane's own drop when it takes one (an agent's
    /// types the path), else the group's. On another tab it lands on the group, where it opens, as it did before.
    func drop(_ drag: NSDraggingInfo, inFront: Bool) -> Bool {
        let carried = Set(drag.draggingPasteboard.types ?? [])
        let pane = inFront ? shown.flatMap { carried.isDisjoint(with: $0.registeredDraggedTypes) ? nil : $0 } : nil
        return (pane ?? self).performDragOperation(drag)
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.string(forType: .kelpTab) != nil else {
            guard !sender.draggingPasteboard.fileURLs.isEmpty else { return [] }
            showHint(nil)
            return .copy
        }
        if let outer = outerEdge(sender) {
            hint.hide()
            showOuterHint?(outer)
            return .move
        }
        showOuterHint?(nil)
        let side = edge(sender)
        showHint(side, side == nil ? giftTab?(sender.draggingPasteboard) : nil)
        return .move
    }
    override func draggingExited(_ sender: NSDraggingInfo?) {
        hint.hide()
        showOuterHint?(nil)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        hint.hide()
        showOuterHint?(nil)
        guard let id = sender.draggingPasteboard.string(forType: .kelpTab) else {
            let files = sender.draggingPasteboard.fileURLs
            onDropFiles?(files)
            return !files.isEmpty
        }
        if let outer = outerEdge(sender) {
            onDropOuter?(id, outer)
            return true
        }
        let side = edge(sender)
        if side == nil, let gift = giftTab?(sender.draggingPasteboard) {
            gift.give()
        } else {
            onDropTab?(id, side)
        }
        return true
    }
}

/// Paints over the content without taking its clicks.
private class Veil: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

extension NSRect {
    /// The `fraction` of the rect along `edge`'s side, starting at that edge: where a dropped tab's pane goes.
    func share(_ fraction: CGFloat, from edge: NSRectEdge) -> NSRect {
        let across = edge == .minX || edge == .maxX ? width : height
        return divided(atDistance: across * fraction, from: CGRectEdge(rawValue: UInt32(edge.rawValue)) ?? .minXEdge)
            .slice
    }
}

/// Where a dropped tab will go (in a pane and at the editor area's outer edges), or a file in an agent's pane: accent
/// fill, accent border. It fades in where it's needed, glides from half to whole as the drop's insertion mark does,
/// and fades out in two thirds of that.
@MainActor
package final class DropHint: NSView {
    /// `over`: the drop would land here. `ring` round a pane and `wash` under a row: it could, while it is dragged.
    package enum Look { case over, ring, wash }
    private var leaving = false, look: Look?
    /// Where a drop on a whole pane shows: the pane, a little in from its edges.
    static func across(_ pane: NSRect) -> NSRect { pane.insetBy(dx: 6, dy: 6) }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        isHidden = true
        layer?.borderWidth = Metrics.hairline
        layer?.cornerRadius = Metrics.radiusSM
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Shows across the whole of `pane`, over everything in it: a file dragged over an agent's terminal.
    package func show(over pane: NSView, as look: Look = .over) {
        if pane.subviews.last !== self { pane.addSubview(self) }
        show(Self.across(pane.bounds), as: look)
    }

    func show(_ place: NSRect, as look: Look = .over) {
        leaving = false
        if isHidden || look != self.look { colour(look, at: isHidden ? 0 : Motion.fast) }
        if isHidden {
            frame = place
        } else if frame != place {   // every move of the pointer comes here
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = Motion.duration(Motion.fast)
                ctx.timingFunction = Motion.soft
                animator().frame = place
            }
        }
        fadeIn()
    }

    private(set) lazy var pill = HintPill(in: self)
    /// Says in a pill in the middle what the drop does, where its place alone doesn't tell; nil takes the pill away.
    func say(_ words: String?, icon: NSImage?) {
        if words != nil || !subviews.isEmpty { pill.isHidden = words == nil }   // made at the first words
        guard let words else { return }
        (pill.label.stringValue, pill.icon.image) = (words, icon)
    }

    /// Coloured as it shows, so it has the theme's accent and the appearance as they are now.
    private func colour(_ look: Look, at duration: TimeInterval) {
        self.look = look
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let fill = NSColor.fillTint(.themeAccent)
            let ground = look == .over ? fill : look == .wash ? fill.withAlphaComponent(0.11) : .clear
            let edge = NSColor.themeAccent.withAlphaComponent(look == .over ? 0.6 : look == .ring ? 0.33 : 0)
            for (key, color) in [("backgroundColor", ground), ("borderColor", edge)] {
                layer?.animate(key, to: color.cgColor, duration: duration, timing: .easeOut)
            }
        }
    }

    package func hide() {
        guard !isHidden, !leaving else { return }
        leaving = true
        fadeOut(Motion.fast * 2 / 3) { [weak self] in
            defer { self?.leaving = false }
            return self?.leaving != true
        }
    }
}

/// The words on a `DropHint`, with an agent's logo before them.
final class HintPill: NSView {
    let label = NSTextField(labelWithString: ""), icon = NSImageView()

    init(in hint: NSView) {
        super.init(frame: .zero)
        label.font = .ui(TextSize.body, weight: .semibold)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [icon, label]), plate = NSView()
        row.spacing = Metrics.gapWide
        let inset = NSEdgeInsets(
            top: Metrics.gap, left: Metrics.inset, bottom: Metrics.gap, right: Metrics.inset)
        plate.pin(row, inset: inset)
        pin(FloatingCard(plate, radius: (label.fittingSize.height + inset.top + inset.bottom) / 2))   // a capsule
        translatesAutoresizingMaskIntoConstraints = false
        hint.addSubview(self)
        NSLayoutConstraint.activate([
            centerXAnchor.constraint(equalTo: hint.centerXAnchor),
            centerYAnchor.constraint(equalTo: hint.centerYAnchor),
            widthAnchor.constraint(lessThanOrEqualTo: hint.widthAnchor, constant: -Metrics.gapWide)
                .withPriority(NSLayoutConstraint.Priority.windowSizeStayPut.rawValue - 10)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}
