import AppKit

/// Where you are, when it scrolled out of a list: a small glass capsule at the edge the current item went past, with
/// the item's icon and an arrow toward it, as Arc's sidebar does. A click brings the item back (`onClick`). It comes a
/// moment after the item left (`delay`), so scrolling past brings nothing, and goes as soon as the item shows again.
/// It is about where you are only; it never pulses.
@MainActor
public final class EdgeLocator: PointerControl {
    public enum Edge: Sendable { case top, bottom, left, right }

    public static let height: CGFloat = 28
    /// How long the item stays out of view before the capsule comes.
    public static let delay: TimeInterval = 0.15

    /// The edge it shows at, nil while it's hidden.
    public private(set) var edge: Edge?
    /// The arrow's symbol, toward the item.
    public private(set) var arrowName = ""
    private var pending: Edge?
    let wait = Debounce()
    /// The glass, made the first time the capsule shows: every list has a locator that mostly never shows, and a glass
    /// view takes about a millisecond and a SwiftUI graph of its own to make.
    private(set) var glass: NSView?
    /// The grey the pointer brings, over the glass and under the icons, because a fill behind the glass wouldn't show.
    private let sheen = NSView()
    private let icon = NSImageView()
    private let arrow = NSImageView()
    private var places: [Edge: [NSLayoutConstraint]] = [:]
    /// The list it stands over (`place(over:)`).
    private weak var area: NSView?

    override public init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        sheen.wantsLayer = true
        sheen.layer?.cornerRadius = Self.height / 2
        sheen.layer?.cornerCurve = .continuous
        pin(sheen)
        icon.imageScaling = .scaleProportionallyUpOrDown
        arrow.symbolConfiguration = .chrome(Metrics.iconSmall)
        arrow.contentTintColor = .secondaryLabelColor
        let content = NSStackView(views: [icon, arrow])
        content.spacing = Metrics.gapTight
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.height),
            icon.widthAnchor.constraint(equalToConstant: Metrics.appIcon),
            icon.heightAnchor.constraint(equalToConstant: Metrics.appIcon),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Metrics.gapWide),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Metrics.gapWide)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// A click leaves the keyboard where it was.
    override public var acceptsFirstResponder: Bool { false }

    override public func showPointer(hovering: Bool, pressed: Bool) {
        sheen.fadeBackground(to: pressed ? .fillSelected : hovering ? .fillHover : nil, held: pressed)
    }

    /// Puts the capsule over `area` (a list's scroll view), in its superview: centred and a gap inside the edge it
    /// shows at.
    public func place(over area: NSView) {
        guard let parent = area.superview else { return }
        self.area = area
        translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(self, positioned: .above, relativeTo: area)
        let inset = Metrics.gapWide
        places = [
            .top: [topAnchor.constraint(equalTo: area.topAnchor, constant: inset), centerX(area)],
            .bottom: [bottomAnchor.constraint(equalTo: area.bottomAnchor, constant: -inset), centerX(area)],
            .left: [leadingAnchor.constraint(equalTo: area.leadingAnchor, constant: inset), centerY(area)],
            .right: [trailingAnchor.constraint(equalTo: area.trailingAnchor, constant: -inset), centerY(area)]
        ]
    }
    private func centerX(_ area: NSView) -> NSLayoutConstraint { centerXAnchor.constraint(equalTo: area.centerXAnchor) }
    private func centerY(_ area: NSView) -> NSLayoutConstraint { centerYAnchor.constraint(equalTo: area.centerYAnchor) }

    /// The edge of `visible` that `item` lies wholly past, along a list running `vertical`ly (flipped: top is the
    /// smaller y), or nil while any of it shows. An item with no height or width (a row folding away) is past none.
    public static func edge(of item: NSRect, in visible: NSRect, vertical: Bool) -> Edge? {
        guard item.width > 0, item.height > 0 else { return nil }
        if vertical {
            return item.maxY <= visible.minY ? .top : item.minY >= visible.maxY ? .bottom : nil
        }
        return item.maxX <= visible.minX ? .left : item.minX >= visible.maxX ? .right : nil
    }

    /// Points at the current item past `edge` with its `image`, or hides for nil. A new edge waits `delay` first.
    public func point(to edge: Edge?, image: NSImage?, label: String) {
        pending = edge
        guard let edge else {
            wait.cancel()
            return hide()
        }
        icon.image = image
        if toolTip != label {   // asked at each step of a scroll
            setAccessibilityLabel(label)
            toolTip = label
        }
        guard edge != self.edge else { return }
        wait.after(Self.delay) { [weak self] in
            guard let self, let pending, pending == edge else { return }
            show(at: pending)
        }
    }

    private func show(at edge: Edge) {
        // The wait can end after the list was taken down: the capsule is then no longer beside it to stand on.
        guard let parent = superview, area?.superview === parent else { return }
        if glass == nil {
            let made = FloatingCard.capsuleGlass(radius: Self.height / 2)
            made.translatesAutoresizingMaskIntoConstraints = false
            addSubview(made, positioned: .below, relativeTo: sheen)   // under the sheen and the icons, as it was
            NSLayoutConstraint.activate([
                made.topAnchor.constraint(equalTo: topAnchor), made.bottomAnchor.constraint(equalTo: bottomAnchor),
                made.leadingAnchor.constraint(equalTo: leadingAnchor),
                made.trailingAnchor.constraint(equalTo: trailingAnchor)
            ])
            glass = made
        }
        places.values.forEach(NSLayoutConstraint.deactivate)
        NSLayoutConstraint.activate(places[edge] ?? [])
        self.edge = edge
        arrowName = Self.arrow(edge)
        arrow.image = .symbol(arrowName)
        superview?.layoutSubtreeIfNeeded()
        isHidden = false
        alphaValue = 1
        wantsLayer = true
        guard let layer else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = Motion.fast
        layer.add(fade, forKey: "fade")
        // It comes the last few points toward its edge; with less motion it only fades.
        guard !Motion.reduced else { return }
        // A layer's y runs the way its view's does.
        let toward = Metrics.gap, up: CGFloat = superview?.isFlipped == true ? -1 : 1
        let from: CGSize =
            switch edge {
            case .top: CGSize(width: 0, height: -toward * up)
            case .bottom: CGSize(width: 0, height: toward * up)
            case .left: CGSize(width: toward, height: 0)
            case .right: CGSize(width: -toward, height: 0)
            }
        let slide = CABasicAnimation(keyPath: "transform.translation")
        slide.fromValue = NSValue(size: from)
        slide.toValue = NSValue(size: .zero)
        slide.duration = Motion.fast
        slide.timingFunction = Motion.soft
        layer.add(slide, forKey: "slide")
    }

    private func hide() {
        guard edge != nil else { return }
        edge = nil
        guard window != nil else { return isHidden = true }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.fast
            animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {   // AppKit ends the group on the main thread
                guard let self, self.edge == nil else { return }
                self.isHidden = true
                self.alphaValue = 1
            }
        }
    }

    private static func arrow(_ edge: Edge) -> String {
        switch edge {
        case .top: "arrow.up"
        case .bottom: "arrow.down"
        case .left: "arrow.left"
        case .right: "arrow.right"
        }
    }
}

extension NSView {
    /// Lights `rect` (the bounds by default) briefly: a grey that swells and fades as a glow does, for the item a
    /// locator just brought back.
    public func lightUp(_ rect: NSRect? = nil, radius: CGFloat = Metrics.radiusSM) {
        wantsLayer = true
        guard let layer else { return }
        let light = CALayer()
        light.frame = rect ?? bounds
        light.cornerRadius = radius
        light.cornerCurve = .continuous
        effectiveAppearance.performAsCurrentDrawingAppearance { light.backgroundColor = NSColor.fillSelected.cgColor }
        light.opacity = 0
        let total = Motion.glowIn + Motion.glowOut
        let glow = CAKeyframeAnimation(keyPath: "opacity")
        glow.values = [0, 1, 0]
        glow.keyTimes = [0, NSNumber(value: Motion.glowIn / total), 1]
        glow.duration = total
        glow.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            MainActor.assumeIsolated { light.removeFromSuperlayer() }   // Core Animation runs it on the main thread
        }
        layer.addSublayer(light)
        light.add(glow, forKey: "flash")
        CATransaction.commit()
    }
}
