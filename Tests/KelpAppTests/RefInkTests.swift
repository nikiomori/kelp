import AppKit
import Core
import DesignKit
import Testing

@testable import BuiltinGit
@testable import KelpKit

private func views(_ view: NSView) -> [NSView] { view.subviews.flatMap { [$0] + views($0) } }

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

/// A ref's name is in its commit's lane colour, so it points to its line; the "+2" for the rest is grey.
@MainActor @Test func aRefTakesItsLanesColour() {
    for lane in 0..<10 {
        let badge = Badge(RefLabel(text: "main"), lane: lane)
        let color = badge.text.attribute(.foregroundColor, at: badge.text.length - 1, effectiveRange: nil) as? NSColor
        #expect(color == GraphView.textColor(lane), "lane \(lane)")
    }
    let more = Badge(RefLabel(text: "+2", kind: .more), lane: 3)
    #expect(more.text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .secondaryLabelColor)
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

/// The commit's card has its branches right under the subject with no line between them, the author in ink, and the
/// hash as a grey word with a dotted line under it that brightens under the pointer, on no plate.
@MainActor @Test func aCommitsCardPutsItsRefsUnderTheSubject() throws {
    let commit = GraphCommit(
        hash: "5368625abcdef", parents: ["a"], author: "Nikolay", date: Date().timeIntervalSince1970 - 3000,
        subject: "Sidebar: readings end by cancellation", refs: ["HEAD -> sidebar/machines"], lane: 2, top: [],
        bottom: [])
    let card = CommitCardView(commit, details: nil, pushed: true, picture: nil)
    let stack = try #require(card.subviews.first as? NSStackView)
    let rows = stack.arrangedSubviews
    let title = try #require(rows.firstIndex { ($0 as? NSTextField)?.stringValue == commit.subject })
    let refs = try #require(rows[title + 1] as? NSStackView)
    #expect(refs.arrangedSubviews.first is Badge)
    #expect(!views(card).contains { ($0 as? NSBox)?.boxType == .separator })
    let author = views(card).compactMap { $0 as? NSTextField }.first { $0.stringValue == "Nikolay" }
    #expect(author?.textColor == .labelColor)
    let hash = try #require(views(card).compactMap { $0 as? PointerButton }.first { $0.title == "5368625" })
    #expect(hash.bare && hash.dotted && hash.layer?.backgroundColor == nil)
    func colour() -> NSColor? {
        hash.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
    }
    #expect(colour() == .secondaryLabelColor)
    #expect(
        hash.attributedTitle.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int
            == NSUnderlineStyle.single.union(.patternDot).rawValue)
    let enter = NSEvent.enterExitEvent(
        with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
        eventNumber: 0, trackingNumber: 0, userData: nil)
    if let enter { hash.mouseEntered(with: enter) }
    #expect(colour() == .labelColor)
    hash.title = "Copied"   // the word it says after a click keeps the line and the colour
    #expect(hash.attributedTitle.string == "Copied" && colour() == .labelColor)
}
