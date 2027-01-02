// What the main window shows between its lists and its panels: the chats, web pages, or both with a wall between them;
// and who gives way when there isn't room for all of it.
import AppKit

/// What is in sight of the window's two halves.
package enum Sight: String { case chats, both, web }

/// The rules of the room beside web pages. A page beside the chats comes first: it gets the width that sites have their
/// desktop layout at, and the chats as much as their text needs. The panel stays only while there is room for it as
/// well, and so does the list of chats, which goes after the panel. One opened by hand stays.
/// Of more pages as many stand open as have a width to read at, and the others are strips. The chats get narrower for
/// them, down to a width to read and write at, and before a page folds the panel does, and then the list.
@MainActor
@_spi(Window) public struct Wall {
    @_spi(Window) public enum Edge: Sendable { case list, panel }
    /// The panels' column: how wide it is whole, and what is left of it folded (their icons, or nothing). `isWanted`:
    /// the user has it whole.
    @_spi(Window) public struct Column {
        package var whole: CGFloat = 0, folded: CGFloat = 0, isWanted = false
        package init(whole: CGFloat = 0, folded: CGFloat = 0, isWanted: Bool = false) {
            (self.whole, self.folded, self.isWanted) = (whole, folded, isWanted)
        }
    }
    /// What comes of the rules: whether the list is whole, how the panel is, and how many columns of pages stand open.
    @_spi(Window) public struct Stand: Equatable {
        @_spi(Window) public enum Panel: Sendable { case whole, folded, away }
        package var list = true, panel = Panel.whole, pages = 1
    }

    /// The least the chats and a page have by the rules, a gap beside each counted in: 440 and 560. And the least the
    /// chats keep when the wall is pulled by hand (a page: `PageRoom.least`).
    static let chat = 440 - Card.gap, page = 560 - Card.gap, leastChat: CGFloat = 330
    /// What one page beside the chats gets first, what the chats have beside it while a side column stays, and the most
    /// their text needs.
    static let desktop: CGFloat = 1024, roomy: CGFloat = 640, widestChat: CGFloat = 776
    /// Pulled under this, a half goes, and the other has the window.
    static let foldsChats: CGFloat = 250, foldsWeb: CGFloat = 230
    /// The least the middle of the window needs for both halves, and for the chats alone beside the panels: their tabs
    /// need that much.
    static let least = leastChat + PageRoom.least + 3 * Card.gap, leastAlone: CGFloat = 640
    /// The least the chats alone have beside a panel the user opened.
    package static let leastMiddle: CGFloat = 420
    /// The least it has all the same, in a narrower window or once the user opened a column by hand.
    package static let tightest = least - foldsWeb / 2

    package let window: CGFloat
    /// How wide the chats' list is, nothing while it isn't there.
    package var list: CGFloat = 0
    package var panel = Column(), sight = Sight.both
    /// Whether one page has the window to itself: the side columns fold for it, unless they are opened again.
    package var isZoomed = false
    /// How many columns of pages there are, and what a note beside them takes.
    package var columns = 1, note: CGFloat = 0
    /// The side column the user opened last, and whether it stays for that.
    package var last = Edge.panel, isHeld = false

    package init(
        window: CGFloat, list: CGFloat = 0, panel: Column = Column(), sight: Sight = .both, isZoomed: Bool = false,
        columns: Int = 1, note: CGFloat = 0, last: Edge = .panel, isHeld: Bool = false
    ) {
        (self.window, self.list, self.panel, self.sight) = (window, list, panel, sight)
        (self.isZoomed, self.columns, self.note, self.last, self.isHeld) = (isZoomed, columns, note, last, isHeld)
    }

    /// How wide the middle of the window is then.
    package func middle(_ stand: Stand) -> CGFloat {
        let panels = stand.panel == .whole ? panel.whole : stand.panel == .folded ? panel.folded : 0
        return window - (stand.list ? list : 0) - panels
    }
    /// What the chats and the open pages have to share in a middle so wide.
    private func free(in middle: CGFloat, _ open: Int) -> CGFloat {
        middle - note - Card.gap * CGFloat((sight == .both ? 3 : 2) + columns - 1)
            - PageRoom.strip * CGFloat(columns - open)
    }
    /// Whether it is one page beside the chats, which has its room before the side columns.
    private var isPair: Bool { sight == .both && columns == 1 }
    /// How much more that is than so many open pages need, and the chats beside them.
    @_spi(Window) public func spare(_ stand: Stand, _ open: Int) -> CGFloat {
        let free = free(in: middle(stand), open)
        if isPair { return free - Self.roomy - Self.desktop }
        return free - (sight == .both ? Self.chat : 0) - Self.page * CGFloat(open)
    }

    package var stand: Stand {
        if sight == .chats { return alone }
        let one = !isHeld || last == .list   // the panel goes first: its icons stay
        let all = [(true, true), (one, !one), (false, false)].map { list, panel in
            Stand(
                list: list && self.list > 0 && (sight == .both || isHeld && last == .list),
                panel: panel && self.panel.isWanted ? .whole : .folded)
        }
        // In a window too narrow for it, one opened by hand gives way all the same (`MainWindowController.open`).
        let tightest = sight == .both ? Self.tightest : PageRoom.least + 2 * Card.gap
        let held = all.filter { (last == .list ? $0.list : $0.panel == .whole) && middle($0) >= tightest }
        let states = isHeld && !held.isEmpty ? held : isZoomed ? [all[2]] : all
        let fits = states.map { state in (1...columns).last { spare(state, $0) >= 0 } ?? 0 }, most = fits.max() ?? 0
        // Where not even one page has its width, all that can give way does.
        var best = states[most == 0 ? states.count - 1 : fits.firstIndex(of: most) ?? 0]
        best.pages = max(most, 1)
        if best.panel == .folded, panel.folded == 0 || middle(best) < Self.least { best.panel = .away }
        return best
    }
    /// Alone in sight, the chats have their list whole. In a narrow window the panels step aside, icons and all.
    private var alone: Stand {
        let all = Stand(panel: panel.isWanted ? .whole : .folded), stays = isHeld && last == .panel
        return middle(all) < (stays ? Self.leastMiddle : Self.leastAlone) ? Stand(panel: .away) : all
    }

    /// How wide the chats and each open page are in a middle so wide. The pages have whole points, all as many: one
    /// that stays open while others open and fold keeps its width.
    func widths(in middle: CGFloat, pages open: Int) -> (chat: CGFloat, page: CGFloat) {
        let free = free(in: middle, open), pages = CGFloat(open)
        guard sight == .both else { return (0, free / pages) }
        let chat =
            columns == 1
            ? max(min(Self.widestChat, free - Self.desktop), Self.chat)
            : Self.chat + max(free - Self.chat - Self.page * pages, 0) / (pages + 1)
        let page = ((free - chat) / pages).rounded(.down)
        return (free - page * pages, page)
    }
    /// The chats' width with the wall where the user put it (`own`), as far as the page beside it keeps its least. In a
    /// middle too narrow for both, the chats keep theirs first.
    @_spi(Window) public func chat(in middle: CGFloat, pages open: Int, own: CGFloat? = nil) -> CGFloat {
        let (chat, page) = widths(in: middle, pages: open)
        return max(min(own ?? chat, chat + page - PageRoom.least), Self.leastChat)
    }

    /// What the wall pulled to `x`, from the window's left edge, leaves in sight, and how wide the chats are then.
    package func pulled(to x: CGFloat) -> (sight: Sight, chat: CGFloat) {
        var both = self
        // A half that goes takes a column with it, and the wall would swing between the two. A page alone does as well.
        (both.sight, both.isZoomed) = (.both, false)
        let stand = both.stand, start = stand.list ? list : 0, end = start + both.middle(stand) - note
        let sight = x - start < Self.foldsChats ? Sight.web : end - x < Self.foldsWeb ? .chats : .both
        return (sight, (x - start - 2 * Card.gap).rounded())
    }
}
