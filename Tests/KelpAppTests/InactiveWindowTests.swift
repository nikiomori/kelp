import AppKit
import Core
import DesignKit
import Testing

@testable import KelpKit

// A window that isn't in front: its chrome (tabs, the bars' icon buttons) goes a step quieter, its state colours stay.

@MainActor private func resolved(_ color: NSColor?, in view: NSView) -> CGColor? {
    var out: CGColor?
    view.effectiveAppearance.performAsCurrentDrawingAppearance { out = color?.cgColor }
    return out
}

@MainActor private func all<Part: NSView>(_ type: Part.Type, in view: NSView) -> [Part] {
    ((view as? Part).map { [$0] } ?? []) + view.subviews.flatMap { all(type, in: $0) }
}

/// A window that is key and main as the test says. Never shown.
private final class SaidWindow: NSWindow {
    var key = false, main = false
    override var isKeyWindow: Bool { key }
    override var isMainWindow: Bool { main }
    override var canBecomeMain: Bool { styleMask.contains(.titled) }   // as on screen: a hidden window can't be main
    convenience init(_ style: NSWindow.StyleMask = [.titled]) {
        self.init(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 40), styleMask: style, backing: .buffered, defer: true)
    }
    /// Puts the window in front (or behind) and says so, as AppKit does.
    func front(_ on: Bool) {
        key = on
        main = on
        NotificationCenter.default.post(
            name: on ? NSWindow.didBecomeKeyNotification : NSWindow.didResignKeyNotification, object: self)
    }
}

/// The chrome looks active while its window is key or main, as the traffic lights do: Quick Open or a sheet taking the
/// keys changes nothing. A panel, which is never main, always looks active.
@MainActor
@Test(
    arguments: [
        (false, false, [NSWindow.StyleMask.titled], false), (true, false, [.titled], true),
        (false, true, [.titled], true), (true, true, [.titled], true), (false, false, [.borderless], true)
    ] as [(Bool, Bool, NSWindow.StyleMask, Bool)])
func aWindowLooksActiveWhileKeyOrMain(key: Bool, main: Bool, style: NSWindow.StyleMask, active: Bool) {
    let window = SaidWindow(style)
    window.key = key
    window.main = main
    #expect(window.looksActive == active)
}

/// Behind another window a grey of the chrome goes a step quieter; a colour that says something stays.
@MainActor
@Test(
    arguments: [
        (NSColor.labelColor, NSColor.secondaryLabelColor), (.secondaryLabelColor, .tertiaryLabelColor),
        (.tertiaryLabelColor, .tertiaryLabelColor), (.fillSelected, .fillRest), (.systemOrange, .systemOrange),
        (.textOrange, .textOrange), (.textRed, .textRed), (.emphasis, .emphasis)
    ] as [(NSColor, NSColor)])
func aGreyGoesAStepQuieterBehind(front: NSColor, behind: NSColor) {
    #expect(front.inactive == behind)
}

/// The bars' icon buttons: behind, a panel's grey glyph and the title bar's label-coloured one go a step quieter, the
/// orange cup stays orange, and in front each is as it was set. A tint set while behind shows behind's way at once.
@MainActor
@Test(
    arguments: [
        (NSColor?.some(.secondaryLabelColor), NSColor?.some(.tertiaryLabelColor)), (nil, .secondaryLabelColor),
        (.labelColor, .secondaryLabelColor), (.systemOrange, .systemOrange)
    ] as [(NSColor?, NSColor?)])
func anIconButtonsGlyphQuietsBehind(tint: NSColor?, behind: NSColor?) {
    let window = SaidWindow()
    window.front(true)
    let button = IconButton(.symbol("gear", "Settings"), tip: "Settings") {}
    button.contentTintColor = tint
    window.contentView?.addSubview(button)
    #expect(button.contentTintColor == tint)
    window.front(false)
    #expect(button.contentTintColor == behind)
    window.front(true)
    #expect(button.contentTintColor == tint)
    window.front(false)
    button.contentTintColor = .secondaryLabelColor
    button.contentTintColor = tint
    #expect(button.contentTintColor == behind)
}

/// A tab behind another window: its title and its icon go a step quieter at once, and the line under the chosen tab
/// stays; an asking agent's orange title stays.
@MainActor
@Test(
    arguments: [
        (true, AgentStatus?.none, NSColor.labelColor, NSColor.secondaryLabelColor, TabButton.Line.solid),
        (false, nil, .secondaryLabelColor, .tertiaryLabelColor, .none),
        (false, .waiting, .textOrange, .textOrange, .none)
    ] as [(Bool, AgentStatus?, NSColor, NSColor, TabButton.Line)])
func aTabQuietsBehindButItsCallStays(
    selected: Bool, status: AgentStatus?, title: NSColor, behind: NSColor, line: TabButton.Line
) throws {
    Motion.pinned = false
    defer { Motion.pinned = nil }
    let window = SaidWindow()
    window.front(true)
    let tab = TabButton()
    let icon = NSImage.symbol("terminal", "Terminal")
    tab.set(
        TabStrip.Item(id: "a", title: "One", icon: icon, toolTip: nil, badge: status.map { TabBadge(status: $0) }),
        selected: selected, groupFocused: true)
    window.contentView?.addSubview(tab)
    let words = try #require(all(NSTextField.self, in: tab).first { $0.stringValue == "One" })
    let glyph = try #require(all(NSImageView.self, in: tab).first { $0.image === icon })
    // No plate, in front or behind: the title's colour and the line under it say the state.
    #expect(words.textColor == title && tab.layer?.backgroundColor == nil && tab.lineShown == line)
    window.front(false)
    #expect(words.textColor == behind && tab.lineShown == line)
    #expect(glyph.contentTintColor == (selected ? .secondaryLabelColor : .tertiaryLabelColor))
    #expect(tab.layer?.backgroundColor == nil)
    window.front(true)
    #expect(words.textColor == title && tab.layer?.backgroundColor == nil)
}
