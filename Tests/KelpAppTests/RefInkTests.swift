import AppKit
import Core
import DesignKit
import Testing

@testable import BuiltinGit
@testable import KelpKit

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
