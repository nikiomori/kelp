import AppKit
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit

// The rules of the room beside web pages: one page and the chats have theirs before the panel and the list. More pages
// have the chats get narrower, then the panel and the list give way, then a page folds.

/// A window with a list of 250 points and a panel of 304 (its icons alone are 48).
@MainActor private func wall(_ window: CGFloat, _ columns: Int = 1, _ change: (inout Wall) -> Void = { _ in }) -> Wall {
    var wall = Wall(
        window: window, list: 250,
        panel: .init(whole: 304, folded: 48, isWanted: true), columns: columns)
    change(&wall)
    return wall
}
/// "list, panel, 2 open", or "no list", "icons" and "nothing" for those that gave way.
private func words(_ stand: Wall.Stand) -> String {
    let panel =
        switch stand.panel {
        case .whole: "panel"
        case .folded: "icons"
        case .away: "nothing"
        }
    return "\(stand.list ? "list" : "no list"), \(panel), \(stand.pages) open"
}

@MainActor
@Test(
    arguments: [
        // A large window, and a laptop's.
        (2560, 1, "list, panel, 1 open", 776, 1206), (2056, 1, "list, icons, 1 open", 710, 1024),
        (1600, 1, "no list, icons, 1 open", 504, 1024), (1440, 1, "no list, icons, 1 open", 432, 936),
        (2056, 2, "list, icons, 2 open", 496, 615), (2056, 3, "list, icons, 2 open", 482, 600),
        (2056, 4, "list, icons, 2 open", 466, 586), (1440, 2, "list, icons, 1 open", 477, 597),
        (2560, 4, "list, icons, 3 open", 456, 574), (3200, 4, "list, icons, 4 open", 478, 594),
        // Too narrow even for one: all gives way, and the chats keep what they need to be read.
        (1000, 1, "no list, icons, 1 open", 432, 496), (700, 1, "no list, nothing, 1 open", 432, 244)
    ] as [(CGFloat, Int, String, CGFloat, CGFloat)])
func asManyPagesStandOpenAsFit(window: CGFloat, columns: Int, stands: String, chat: CGFloat, page: CGFloat) {
    let wall = wall(window, columns), stand = wall.stand, middle = wall.middle(stand)
    let widths = wall.widths(in: middle, pages: stand.pages)
    #expect(words(stand) == stands && widths.chat == chat && widths.page == page, "\(words(stand)), \(widths)")
    let strips = CGFloat(columns - stand.pages) * PageRoom.strip, gaps = CGFloat(columns + 2) * Card.gap
    #expect(widths.chat + widths.page * CGFloat(stand.pages) + strips + gaps == middle)
}

/// The panel gives way first, and then the list. One opened by hand stays, while there is room for it at all.
@MainActor
@Test(
    arguments: [
        (2056, 2, .panel, false, "list, icons, 2 open"), (2056, 2, .list, false, "list, icons, 2 open"),
        (2056, 2, .panel, true, "no list, panel, 2 open"), (2056, 1, .panel, true, "no list, panel, 1 open"),
        (1600, 1, .panel, true, "no list, panel, 1 open"), (1600, 1, .list, true, "list, icons, 1 open"),
        // Held, it costs the second page its place, and then the other column needn't give way either.
        (1800, 2, .panel, false, "no list, icons, 2 open"), (1800, 2, .panel, true, "list, panel, 1 open"),
        (1440, 1, .panel, false, "no list, icons, 1 open"), (1440, 1, .list, false, "no list, icons, 1 open"),
        (1200, 1, .panel, false, "no list, icons, 1 open"), (1200, 1, .panel, true, "no list, panel, 1 open"),
        (1200, 1, .list, false, "no list, icons, 1 open"), (1200, 1, .list, true, "list, icons, 1 open"),
        (820, 1, .panel, true, "no list, icons, 1 open")   // not even its least is left beside it
    ] as [(CGFloat, Int, Wall.Edge, Bool, String)])
func theColumnOpenedLastStays(window: CGFloat, columns: Int, last: Wall.Edge, isHeld: Bool, stands: String) {
    let wall = wall(window, columns) { ($0.last, $0.isHeld) = (last, isHeld) }
    #expect(words(wall.stand) == stands, "\(words(wall.stand))")
}

/// What isn't there takes no room, and what the user closed doesn't open.
@MainActor @Test func theRulesTakeEachWindowAsItIs() {
    let closed = wall(2560, 2) { $0.panel.isWanted = false }
    #expect(words(closed.stand) == "list, icons, 2 open")
    let away = wall(2056, 2) { $0.list = 0 }   // put away at the window's edge
    #expect(away.middle(away.stand) == 2056 - 304 && away.stand.pages == 2)
    let row = wall(2010) { $0.panel.folded = 0 }   // the panels' icons are a row over them
    #expect(words(row.stand) == "list, nothing, 1 open")
    let note = wall(2056) { $0.note = 368 }
    #expect(words(note.stand) == "no list, icons, 1 open")
    #expect(note.widths(in: note.middle(note.stand), pages: 1) == (592, 1024))
    let alone = wall(1440, 2) { $0.sight = .web }   // without the chats, their list is away and both pages fit
    #expect(words(alone.stand) == "no list, panel, 2 open")
}

/// Alone in sight, the chats have their list, and in a narrow window the panels step aside.
@MainActor
@Test(
    arguments: [
        (1300, false, "list, panel"), (1190, false, "list, nothing"), (1190, true, "list, panel"),
        (970, true, "list, nothing")
    ] as [(CGFloat, Bool, String)])
func theChatsAloneHaveTheirList(window: CGFloat, isHeld: Bool, stands: String) {
    let wall = wall(window) { ($0.sight, $0.isHeld) = (.chats, isHeld) }
    #expect(words(wall.stand).hasPrefix(stands), "\(words(wall.stand))")
}

/// In every window all the room is used, nobody has less than their least while something else could give way, and a
/// wider window never folds a page.
@MainActor @Test func theRulesHoldInEveryWindow() {
    for columns in 1...4 {
        for last in [Wall.Edge.list, .panel] {
            var before = 0
            for window in stride(from: 1100, to: 3400, by: 11) as StrideTo<CGFloat> {
                let wall = wall(window, columns) { $0.last = last }, stand = wall.stand
                let widths = wall.widths(in: wall.middle(stand), pages: stand.pages)
                #expect(stand.pages >= before, "\(window)")
                before = stand.pages
                guard wall.spare(stand, stand.pages) >= 0 else {
                    #expect(stand.pages == 1 && !stand.list && stand.panel == .folded, "\(window)")
                    continue
                }
                let (chat, page) = columns == 1 ? (Wall.roomy, Wall.desktop) : (Wall.chat, Wall.page)
                #expect(widths.chat >= chat && widths.page >= page, "\(window)")
                if stand.pages < columns {   // not even all that can give way would make room for one more
                    let least = Wall.Stand(list: false, panel: .folded)
                    #expect(wall.spare(least, stand.pages + 1) < 0, "\(window)")
                }
            }
        }
    }
}

/// Pulled too far, a half goes. By hand the chats may be narrower than the rules have them, and the page too.
@MainActor
@Test(
    arguments: [(249, .web, 330), (250, .both, 330), (600, .both, 584), (1162, .both, 1068), (1163, .chats, 1068)]
        as [(CGFloat, Sight, CGFloat)])
func theWallsPlaceSaysWhatIsInSight(x: CGFloat, sight: Sight, chat: CGFloat) {
    let both = wall(1440), stand = both.stand, pulled = both.pulled(to: x)
    #expect(pulled.sight == sight)
    #expect(both.chat(in: both.middle(stand), pages: stand.pages, own: pulled.chat) == chat)
    // The half that went takes its list along, and the wall is measured as if it hadn't. So does a page alone.
    for (gone, isZoomed) in [(Sight.web, false), (.web, true), (.chats, false)] {
        #expect(wall(1440) { ($0.sight, $0.isZoomed) = (gone, isZoomed) }.pulled(to: x) == pulled)
    }
}
