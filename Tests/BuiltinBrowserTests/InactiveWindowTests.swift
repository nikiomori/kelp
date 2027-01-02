import AppKit
import Core
import DesignKit
import Testing

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

// A window that isn't in front: its chrome (tabs, the bars' icon buttons) goes a step quieter, its state colours stay.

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
        (false, nil, .labelColor, .secondaryLabelColor, .none),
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
    #expect(words.textColor == title && tab.layer?.backgroundColor == nil && tab.line.look == line)
    window.front(false)
    #expect(words.textColor == behind && tab.line.look == line)
    #expect(glyph.contentTintColor == (selected ? .secondaryLabelColor : .tertiaryLabelColor))
    #expect(tab.layer?.backgroundColor == nil)
    window.front(true)
    #expect(words.textColor == title && tab.layer?.backgroundColor == nil)
}

/// The line under a tab in the browser's list follows its window too: faint behind another one, back in front, and from
/// dark to light. The row itself isn't shown again then, for nothing it says has changed.
@MainActor
@Test func aBrowserTabsLineFollowsItsWindow() throws {
    let window = SaidWindow()
    window.appearance = NSAppearance(named: .darkAqua)
    window.front(true)
    let row = PlaceTab()
    row.frame = NSRect(x: 0, y: 0, width: 200, height: 28)
    window.contentView?.addSubview(row)
    let page = PlaceTabs.Page(id: "a", address: "https://a.example/", title: "One", seen: .now)
    row.show(page, sight: .solid, icon: .symbol("safari"), live: nil, mark: nil)
    func line() throws -> CGColor {
        row.layoutSubtreeIfNeeded()
        return try #require(row.line.strokeColor)
    }
    let inFront = try line()
    window.front(false)
    #expect(try line().alpha < inFront.alpha)
    window.front(true)
    #expect(try line() == inFront)
    window.appearance = NSAppearance(named: .aqua)
    #expect(try line() != inFront)
}

/// A working agent's tab behind another window: its title keeps the ink its light crosses, as its sidebar row does,
/// since the light's rest already leaves under half of it.
@MainActor
@Test func aWorkingTabsTitleKeepsItsInkBehind() throws {
    let window = SaidWindow()
    window.appearance = NSAppearance(named: .darkAqua)
    window.front(true)
    let tab = TabButton()
    tab.set(
        TabStrip.Item(id: "a", title: "One", toolTip: nil, badge: TabBadge(status: .working)),
        selected: false, groupFocused: true)
    window.contentView?.addSubview(tab)
    let inFront = try #require(tab.title.textColor)
    window.front(false)
    #expect(tab.title.textColor == inFront)
}
