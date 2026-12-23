import AppKit
import Testing

@testable import DesignKit
@testable import KelpKit

/// What floats stands on the cards' ground, so nothing under it shows through: the card's colour, a hairline, corners
/// by its size. In a view it casts the small shadow; in a window of its own (Quick Open, the switcher) the window casts
/// one.
@MainActor @Test(arguments: [(Metrics.radiusMD, true), (Metrics.radiusLG, true), (Metrics.radiusXL, false)])
func whatFloatsStandsOnTheCardsGround(radius: CGFloat, inView: Bool) throws {
    NSColor.setCardGround(nil)   // a theme with a ground of its own; glass has its test below
    let content = NSView()
    let made = inView ? FloatingCard(content, radius: radius) : FloatingCard.ground(content, radius: radius)
    let ground = try #require(inView ? made.subviews.first : made)
    #expect(ground is CardGround && content.superview === ground)
    #expect(ground.layer?.cornerRadius == radius && ground.layer?.borderWidth == Metrics.hairline)
    #expect(ground.layer?.backgroundColor?.alpha == 1)
    #expect((made.shadow != nil) == inView)
}

/// A card in a window of its own is glass where the theme's window is, under a veil that keeps its text readable; in a
/// theme with a ground of its own, and in a view (where this material would show the desktop), it is solid.
@MainActor @Test(arguments: [(true, true, true), (false, true, false), (true, false, false)])
func aCardIsGlassWhereItsWindowIs(theme: Bool, ownWindow: Bool, glass: Bool) throws {
    NSColor.setCardGround(.black, glass: theme)
    defer { NSColor.setCardGround(nil) }
    let ground = CardGround(glass: ownWindow)
    ground.updateLayer()
    let material = ground.subviews.first { $0 is NSVisualEffectView && !$0.isHidden }
    #expect((material != nil) == glass && (ground.layer?.backgroundColor == nil) == glass)
    if let material {
        #expect(try #require(material.subviews.first).layer?.backgroundColor?.alpha == NSColor.glassVeil)
    }
    // Another content takes the first one's place, over the same glass.
    let first = NSView(), second = NSView()
    ground.hold(first)
    ground.hold(second)
    #expect(first.superview == nil && ground.subviews.last === second)
    #expect(ground.subviews.count == (ownWindow ? 2 : 1))
}

/// A hiding sidebar that slides in over the editor has the material it has docked, in a theme of macOS's own material
/// too: no glass, so it is one sidebar, docked or not.
@MainActor @Test func aSlidingSidebarHasItsDockedMaterial() {
    let floater = Floater(width: 260, inset: Metrics.gapTight, autosave: "test.floater.\(UUID())")
    floater.show(WindowLook())
    let materials = floater.allSubviews(of: NSVisualEffectView.self)
    #expect(materials.map(\.material) == [.sidebar] && materials.allSatisfy { !$0.isHidden })
    #expect(!floater.allSubviews(of: NSView.self).contains { String(describing: type(of: $0)).contains("Glass") })
}

/// Needs You is words in the orange of "your move", as the rows and tabs have it, with no plate under them: no card,
/// no glass, no material.
@MainActor @Test func needsYouIsOrangeWordsWithNoPlate() {
    let summary = AgentSummary(app: AppModel(builtins: []))
    #expect(summary.allSubviews(of: NSTextField.self).contains { $0.textColor == SidebarInk.asks })
    let views = summary.allSubviews(of: NSView.self)
    #expect(!views.contains { $0 is FloatingCard || $0 is NSVisualEffectView })
    #expect(!views.contains { String(describing: type(of: $0)).contains("Glass") })
}
