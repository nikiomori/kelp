import AppKit

/// Something small that floats over a tab's content (a find bar, the Markdown selection bar, the banner): the popover
/// material on a continuous rounded rect, with a small shadow. What floats is rounded by its size: `radius` is 8 for
/// a strip of controls and 10 for a card, and a panel of its own (Quick Open, the switcher) has 12.
@MainActor
public final class FloatingCard: NSView {
    private let material = NSVisualEffectView()

    public init(_ content: NSView, radius: CGFloat = Metrics.radiusLG) {
        super.init(frame: .zero)
        material.material = .popover
        material.blendingMode = .withinWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = radius
        material.layer?.cornerCurve = .continuous
        material.layer?.masksToBounds = true
        shadow = .floating
        pin(material)
        material.pin(content)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Liquid Glass where there is glass (macOS 26), and this card before, with the same radius.
    public static func ground(_ content: NSView, radius: CGFloat) -> NSView {
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = radius
            glass.contentView = content
            return glass
        }
        return FloatingCard(content, radius: radius)
    }

    /// The glass of a capsule that floats over a list (the sidebar's Needs You, `EdgeLocator`): Liquid Glass where
    /// there is glass (macOS 26), and the popover material before. Glass is only for what floats.
    public static func capsuleGlass(radius: CGFloat) -> NSView {
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = radius
            return glass
        }
        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .withinWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = radius
        effect.layer?.masksToBounds = true
        return effect
    }
}

extension NSShadow {
    /// What floats casts it: a card in a tab, a part of a page under the pointer (shadow-floating-sm: 0 2 6, black 20 %).
    public static var floating: NSShadow {
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 6
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        shadow.shadowColor = .black.withAlphaComponent(0.2)
        return shadow
    }
}
