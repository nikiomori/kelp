import AppKit
import Core
import DesignKit
import Testing

@testable import KelpKit

// A tab's title in the ink its chat's name has in the sidebar: chosen or not, the line under it says where you are.

/// A tab with `status`, chosen or behind, in a dark window: its title's colour and whether it's bold.
@MainActor private func title(_ status: AgentStatus?, unread: Bool, selected: Bool) -> (NSColor?, NSColor, Bool) {
    let window = NSWindow(
        contentRect: .init(x: 0, y: 0, width: 300, height: 40), styleMask: [], backing: .buffered, defer: true)
    window.appearance = NSAppearance(named: .darkAqua)
    let tab = TabButton()
    window.contentView?.addSubview(tab)
    tab.set(
        TabStrip.Item(
            id: "a", title: "One", toolTip: nil, badge: status.map { TabBadge(status: $0, unread: unread) }),
        selected: selected, groupFocused: true)
    let bold = tab.title.font == .ui(TextSize.row, weight: .semibold)
    return (tab.title.textColor, tab.shade(.dim), bold)
}

enum TitleInk: Sendable { case full, dim, orange }

/// Behind or chosen, a tab's title is its row's name: ink when idle, bold ink when done and not seen, a step down when
/// paused (but on the tab you're on), orange when it asks.
@MainActor
@Test(
    arguments: [
        (AgentStatus?.none, false, false, TitleInk.full, false),
        (.idle, false, false, .full, false),
        (.done, true, false, .full, true),
        (.paused, false, false, .dim, false),
        (.paused, false, true, .full, false),
        (.waiting, false, false, .orange, false)
    ] as [(AgentStatus?, Bool, Bool, TitleInk, Bool)])
func aTabsTitleIsItsRowsName(status: AgentStatus?, unread: Bool, selected: Bool, ink: TitleInk, bold: Bool) {
    let (color, dim, isBold) = title(status, unread: unread, selected: selected)
    let want: NSColor = ink == .full ? .labelColor : ink == .dim ? dim : .textOrange
    #expect(color == want && isBold == bold)
}

/// A chat that has answered while its work runs has a blue title that stands still, heavier until it's read, chosen or
/// behind. The command it waited for counts among those running beside it.
@MainActor
@Test(arguments: [(true, false), (true, true), (false, false)])
func anAnswerWhileWorkRunsIsABlueTitle(unread: Bool, selected: Bool) {
    var session = Session(cwd: "/", command: "claude", agent: "claude", status: .working, unread: unread)
    session.answered = true
    (session.background, session.awaiting) = (["npm test"], "npm test")
    #expect(session.aside == ["npm test"] && session.backgroundTip == "Running in the background:\nnpm test")
    let tab = TabButton()
    tab.set(
        TabStrip.Item(id: "a", title: "One", toolTip: nil, badge: .of(session, meter: nil)), selected: selected,
        groupFocused: true)
    #expect(tab.title.textColor == SidebarInk.answered && tab.title.layer?.mask == nil)
    #expect((tab.title.font == .ui(TextSize.row, weight: .semibold)) == unread)
}

/// Under the pointer and at work a title keeps its ink; out of the light it's a step down, the chosen tab's too; a
/// paused agent's is a step down but on the tab you're on.
@Test(
    arguments: [
        // paused, working, selected, out of the light, hover → dim
        (false, false, false, false, false, false),
        (false, false, false, true, false, true),
        (false, false, true, true, false, true),
        (false, true, false, true, false, false),
        (false, false, false, true, true, false),
        (true, false, false, false, false, true),
        (true, false, true, false, false, false),
        (true, false, true, true, false, true),
        (true, false, false, false, true, false)
    ])
@MainActor func aTitleIsDimWhereItsRowIs(row: (Bool, Bool, Bool, Bool, Bool, Bool)) {
    #expect(
        TabButton.dimTitle(paused: row.0, working: row.1, selected: row.2, outOfLight: row.3, hover: row.4) == row.5)
}

/// What needs you is one orange in the dark: macOS draws its own lighter on the sidebar's material than on a page, so a
/// chat's name had two. On light it is the system's.
@Test func whatNeedsYouIsOneOrangeInTheDark() throws {
    func drawn(_ color: NSColor, _ name: NSAppearance.Name) throws -> [Int] {
        let appearance = try #require(NSAppearance(named: name))
        var parts: [Int] = []
        appearance.performAsCurrentDrawingAppearance {
            if let c = color.usingColorSpace(.sRGB) {
                parts = [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
            }
        }
        return parts
    }
    for name in [NSAppearance.Name.darkAqua, .vibrantDark] {
        #expect(try drawn(.textOrange, name) == [255, 169, 20] && drawn(.needsYou, name) == [255, 169, 20])
    }
    #expect(try drawn(.needsYou, .aqua) == drawn(.systemOrange, .aqua))
}
