// What the main window shows between its lists and its panels: the chats, a web page, or both with a wall between them,
// and where that wall stands.
import AppKit

/// What is in sight of the window's two halves.
package enum Sight: String { case chats, both, web }

/// The wall's rules. Its place is measured from the window's left edge, so the wall stays where it was put while the
/// list of chats becomes a strip beside it, or a panel opens.
@MainActor
struct Wall {
    /// The least a half keeps, its card's gaps included.
    static let leastChats: CGFloat = 330 + 2 * Card.gap, leastWeb: CGFloat = 300 + Card.gap
    /// Pulled under this, a half goes, and the other has the window.
    static let foldsChats: CGFloat = 250, foldsWeb: CGFloat = 230
    /// The least the chats have beside their open list. With less, the list is a strip.
    static let listFrom: CGFloat = 400
    /// The least the middle of the window needs for both halves.
    static let least = leastChats + leastWeb

    /// How wide the window is, the chats' list open and as a strip, and the panels.
    let window: CGFloat, list: CGFloat, strip: CGFloat, panels: CGFloat
    private var end: CGFloat { window - panels }

    /// Where both halves are as wide.
    var middle: CGFloat {
        let half = (end - list) / 2
        return (half >= Self.listFrom ? list + half : strip + (end - strip) / 2).rounded()
    }
    /// What the wall pulled to `x` leaves in sight.
    func sight(at x: CGFloat) -> Sight {
        x < strip + Self.foldsChats ? .web : end - x < Self.foldsWeb ? .chats : .both
    }
    /// Where a wall put at `x` stands: each half keeps its least, the chats first in a window too narrow for both.
    func stands(_ x: CGFloat) -> CGFloat { max(min(x, end - Self.leastWeb), strip + Self.leastChats) }
    /// Whether the chats' list is open beside a wall put at `x`.
    func opensList(_ x: CGFloat) -> Bool { stands(x) - list >= Self.listFrom }
}
