import AppKit
import SwiftUI

/// Something that floats over a tab's content or a list (a find bar, the Markdown selection bar, the banner, a
/// capsule): the ground every card Kelp opens has (`KelpCard`), with the theme's card colour, a hairline and a small
/// shadow, so nothing under it shows through. What floats is rounded by its size: `radius` is 8 for a strip of controls
/// and 10 for a card, and a panel of its own (Quick Open, the switcher) has 12. Glass is only what macOS draws: menus,
/// tooltips, sheets, alerts.
@MainActor
public final class FloatingCard: NSView {
    public init(_ content: NSView, radius: CGFloat = Metrics.radiusLG) {
        super.init(frame: .zero)
        shadow = .floating
        let ground = CardGround(radius: radius)
        pin(ground)
        ground.pin(content)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The card's ground without a shadow, for a window of its own, which casts the window's (Quick Open, the agent
    /// strip, a new task): glass where the window is.
    public static func ground(_ content: NSView, radius: CGFloat) -> NSView {
        let ground = CardGround(radius: radius, glass: true)
        ground.pin(content)
        return ground
    }
}

extension View {
    /// A `FloatingCard` round a SwiftUI view (a chart's tip): the card's ground, a hairline and the small shadow.
    public func floatingCard(radius: CGFloat = Metrics.radiusLG) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(Color(nsColor: .cardGround), in: shape)
            .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: Metrics.hairline))
            .compositingGroup()
            .shadow(color: .black.opacity(0.2), radius: 3, y: 2)   // NSShadow.floating: SwiftUI's radius is half a blur
    }
}

extension View {
    /// The orange edge of a small card that calls for the user, with its light around it.
    public func callingEdge(_ calls: Bool, radius: CGFloat) -> some View {
        overlay {
            if calls {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.textOrange, lineWidth: Metrics.underline)
            }
        }
        .shadow(color: calls ? .textOrange.opacity(0.55) : .clear, radius: Metrics.iconGlow)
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
