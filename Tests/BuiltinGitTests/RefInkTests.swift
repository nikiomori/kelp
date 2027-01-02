import AppKit
import Core
import DesignKit
import Testing

@testable import AppTestKit
@testable import BuiltinGit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

private func contrast(_ a: NSColor, _ b: NSColor) -> Double {
    func luminance(_ color: NSColor) -> Double {
        guard let c = color.usingColorSpace(.sRGB) else { return -1 }
        let f = { (v: CGFloat) in v <= 0.03928 ? Double(v) / 12.92 : pow((Double(v) + 0.055) / 1.055, 2.4) }
        return 0.2126 * f(c.redComponent) + 0.7152 * f(c.greenComponent) + 0.0722 * f(c.blueComponent)
    }
    let l = [luminance(a), luminance(b)].sorted()
    return (l[1] + 0.05) / (l[0] + 0.05)
}

/// A ref says what it is: a local branch, a tag, or a remote's branch (told by the list of remotes, not by a slash).
/// Only the branch you're on is drawn stronger.
@MainActor
@Test(
    arguments: [
        ("wfix5/all", RefLabel.Kind.branch, false), ("origin/dependabot/x-net", .remote, false),
        ("main", .branch, false),
        ("tag: v1", .tag, false), ("HEAD -> main", .branch, true)
    ])
func aRefSaysWhatItIs(ref: String, kind: RefLabel.Kind, strong: Bool) {
    let label = CommitCell.labels([ref], remotes: ["origin/main", "origin/dependabot/x-net"]).first
    #expect(label?.kind == kind && label?.strong == strong)
}

/// Every lane's text colour reads as text (4.5:1) on the panel, in light and dark appearances. The lane colours
/// themselves are made for lines and dots.
@MainActor @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
func everyLanesNameIsReadable(appearance: NSAppearance.Name) throws {
    let look = try #require(NSAppearance(named: appearance))
    look.performAsCurrentDrawingAppearance {
        let panel = NSColor.windowBackgroundColor.usingColorSpace(.sRGB) ?? .gray
        for (lane, color) in GraphView.textColors.enumerated() {
            let text = color.usingColorSpace(.sRGB) ?? .gray
            #expect(contrast(text, panel) >= 4.5, "\(appearance.rawValue) lane \(lane)")
        }
    }
}

/// A side panel's quiet text reads on the window's glass over a desktop that works against it (a white one under the
/// dark theme, a black one under the light): `glass` is a guess at the material's grey there, on the harsh side.
@MainActor
@Test(arguments: [("kelp.dark", 0.31), ("kelp.light", 0.78)])
func quietTextReadsOnAGlassPanel(id: String, glass: Double) throws {
    let theme = try #require(ThemeManager.builtin.first { $0.id == id })
    let card = SidebarCard()
    card.look = ThemeManager.windowLook(theme, terminalOpacity: 1, forced: nil)
    card.updateLayer()
    let veil = try #require(card.layer?.backgroundColor.flatMap(NSColor.init(cgColor:)))
    // By hand in sRGB, as the screen does it: `blended(withFraction:of:)` mixes in the calibrated space.
    let over = { (top: NSColor, under: NSColor) throws -> NSColor in
        let t = try #require(top.usingColorSpace(.sRGB)), u = try #require(under.usingColorSpace(.sRGB))
        let mix = { (a: CGFloat, b: CGFloat) in a * t.alphaComponent + b * (1 - t.alphaComponent) }
        return NSColor(
            srgbRed: mix(t.redComponent, u.redComponent), green: mix(t.greenComponent, u.greenComponent),
            blue: mix(t.blueComponent, u.blueComponent), alpha: 1)
    }
    let ground = try over(veil, NSColor(srgbRed: glass, green: glass, blue: glass, alpha: 1))
    let text = try #require((theme.terminal?.foreground).flatMap { NSColor(hex: $0) })
    for (shade, least) in [(InkShade.full, 7), (.dim, 4.5), (.faint, 4)] {
        let reads = contrast(try over(text.ink(shade), ground), ground)
        #expect(reads >= least, "\(id) \(shade): \(reads)")
    }
    // A window the user made see-through, or a theme's own ground, keeps the panel clear.
    card.look = ThemeManager.windowLook(theme, terminalOpacity: 0.6, forced: 0.6)
    card.updateLayer()
    #expect(card.layer?.backgroundColor == nil)
}
