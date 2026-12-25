// The bar over each of the browser's pages, in the window's first row: where the page is and where it goes, Add for
// what stands beside it, and what leaves it alone in sight.
import AppKit
import DesignKit
import KelpKit

/// What a page's bar has in the browser and not beside the agents.
@MainActor
final class PlaceBar {
    let add = TextButton(String(localized: "Add"), symbol: "plus") {}
    /// Only once the page tried to open a window by itself. A click opens it.
    let blocked = IconButton(
        .symbol("rectangle.on.rectangle.slash"),
        tip: String(localized: "This page tried to open a window: click to open it"), target: nil, action: nil)
    /// Only while the page uses the camera or the microphone.
    let capture = IconButton(.symbol("video.fill"), tip: "", target: nil, action: nil)
    /// Only while a video plays in the page: puts it in a window over the others, or back.
    let float = IconButton(
        .symbol("pip.enter"), tip: String(localized: "Picture in Picture"), target: nil, action: nil)
    /// The buttons of the extensions that run.
    let extensions: NSStackView = {
        let row = NSStackView()
        row.spacing = Metrics.gapTight
        row.isHidden = true
        return row
    }()
    /// Only on an extension's page in a store.
    let get = TextButton(String(localized: "Add to Kelp"), symbol: "puzzlepiece.extension") {}
    /// Only in a small window of its own, where nothing stands beside the page: makes it a tab.
    let keep = TextButton(String(localized: "Open as a Tab"), symbol: "arrow.up.left.and.arrow.down.right") {}
    var isAlone = false { didSet { (keep.isHidden, add.isHidden, isFlat) = (!isAlone, isAlone, isAlone) } }
    /// Only on pages shown together: puts this one back among the tabs.
    let close = IconButton(.symbol("xmark"), tip: String(localized: "Close Split View"), target: nil, action: nil)
    /// Says that the page is a private one.
    let seal = NSImageView(image: .symbol(PlaceSpaces.privateIcon))
    /// Leaves the page alone in sight, or brings the chats back beside it. On the last bar of the first row.
    private var sight: TextButton?
    private let lead = NSView(), trail = NSView()
    private weak var row: Bar?
    /// What the page stands on under the bar. Flat, it is as what holds it: another card, or a window of its own.
    private(set) var card: Card?
    var isFlat = false { didSet { card?.isFlat = isFlat } }
    /// Under this width the buttons are their icons alone, for the address to keep its room.
    private static let narrow: CGFloat = 520
    private var isNarrow = false {
        didSet {
            guard isNarrow != oldValue else { return }
            for button in [add, sight] { button?.isGlyph = isNarrow }
        }
    }
    /// Set while the keys are for another page, or for the chats, as a pane without focus has its tabs.
    var isDimmed = false { didSet { row?.alphaValue = isDimmed ? Metrics.tabDim : 1 } }
    private lazy var widths = [lead, trail].map { $0.widthAnchor.constraint(equalToConstant: 0) }

    /// Room at its start and its end for the window's own buttons, which the first row goes under.
    var room: (start: CGFloat, end: CGFloat) = (0, 0) {
        didSet {
            guard room != oldValue else { return }
            (widths[0].constant, widths[1].constant) = (room.start, room.end)
            (lead.isHidden, trail.isHidden) = (room.start == 0, room.end == 0)
        }
    }

    /// Fits the bar to its page's place in `whole`, whose first row the window's buttons stand over at both ends.
    func fit(_ place: NSRect, in whole: NSRect, clear: (start: CGFloat, end: CGFloat)) {
        let isTop = place.minY <= whole.minY, isLast = isTop && place.maxX >= whole.maxX - 1
        // Its own inset is a part of that room.
        room = (
            isTop && place.minX <= whole.minX ? max(clear.start - Metrics.inset, 0) : 0,
            isLast ? max(clear.end - Metrics.gapWide, 0) : 0
        )
        if let sight, sight.isHidden == isLast { sight.isHidden = !isLast }
        isNarrow = place.width < Self.narrow
    }

    /// The bar, and the page on its card under it.
    func stack(_ bar: Bar, over page: NSView, on card: Card) -> NSView {
        card.pin(page)
        self.card = card
        return stacked(bar, card)
    }

    func bar(_ leading: [NSView], _ address: AddressField, _ trailing: [NSView], sight: TextButton) -> Bar {
        self.sight = sight
        for part in [lead, trail, close, get, keep, capture, blocked, float, sight] as [NSView] { part.isHidden = true }
        NSLayoutConstraint.activate(widths)
        address.isBezeled = false
        address.drawsBackground = false
        address.focusRingType = .none
        address.font = .ui(TextSize.body)
        seal.contentTintColor = .secondaryLabelColor
        seal.toolTip = String(localized: "Private: forgotten when this space closes")
        seal.setAccessibilityLabel(seal.toolTip)
        let bar = Bar.title(
            [lead] + leading + [seal, address],
            [blocked, capture, float, extensions] + trailing + [get, add, keep, close, sight, trail],
            stretching: address)
        row = bar
        return bar
    }

    /// The site, which says where the user is, and then the page's own name for itself. An http page keeps its scheme:
    /// it isn't secure. A page that is no site's shows its address.
    static func words(_ address: String, title: String?) -> NSAttributedString {
        guard let site = SiteIcons.site(address) else {
            return NSAttributedString(string: BrowserHistory.shown(address))
        }
        let scheme = address.lowercased().hasPrefix("http:") ? "http://" : "https://", font = NSFont.ui(TextSize.body)
        let line = NSMutableParagraphStyle()
        line.lineBreakMode = .byTruncatingTail
        let words = NSMutableAttributedString(
            string: BrowserHistory.shown(scheme + site), attributes: [.foregroundColor: NSColor.labelColor])
        if let title = title.flatMap({ BrowserHistory.name($0, on: site) }) {
            words.append(
                NSAttributedString(string: "  /  " + title, attributes: [.foregroundColor: NSColor.secondaryLabelColor])
            )
        }
        words.addAttributes([.font: font, .paragraphStyle: line], range: NSRange(location: 0, length: words.length))
        return words
    }
}
