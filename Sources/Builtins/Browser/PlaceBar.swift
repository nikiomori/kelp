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
    /// Only in a small window of its own, where nothing stands beside the page, and over a chat's page (`row`): makes
    /// it a tab of the user's.
    let keep = TextButton(String(localized: "Open as a Tab"), symbol: "arrow.up.left.and.arrow.down.right") {}
    var isAlone = false { didSet { (keep.isHidden, add.isHidden, isFlat) = (!isAlone, isAlone, isAlone) } }
    private var isZoomed = false
    /// Only on pages shown together: puts this one back among the tabs.
    let close = IconButton(.symbol("xmark"), tip: String(localized: "Close Split View"), target: nil, action: nil)
    /// The address, in the middle of its page.
    let plate = PlaceAddress()
    private let sides = [NSView(), NSView()]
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
            for button in [add, keep, sight] { button?.isGlyph = isNarrow }
            whose?.isHidden = isNarrow
        }
    }
    /// Over a chat's page: the chat's name, and the tools that make way for the address where there is least room.
    private var whose: NSTextField?, spare: [NSView] = []
    /// That row has more in it, so its buttons are icons sooner. The name takes only what is over from `nameless` on.
    private static let narrowRow: CGFloat = 660, nameless: CGFloat = 600, widestName: CGFloat = 200
    private var nameWidth: NSLayoutConstraint?
    private static let least: CGFloat = 420
    private var isLeast = false { didSet { if isLeast != oldValue { spare.forEach { $0.isHidden = isLeast } } } }
    /// The page whose toolbar the row over a chat's page is made of.
    weak var lender: BrowserTab?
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

    /// `alone`: the page has the window to itself for a time. `inRow`: others stand beside it.
    func stands(alone: Bool, inRow: Bool) { (isZoomed, close.isHidden) = (alone, !inRow) }
    static func zoomName(_ isZoomed: Bool) -> String {
        isZoomed ? String(localized: "Everything Back") : String(localized: "Alone in the Window")
    }

    /// Fits the bar to its page's place in `whole`, whose first row the window's buttons stand over at both ends.
    /// `isLast`: no open page stands after it in that row.
    func fit(_ place: NSRect, in whole: NSRect, clear: (start: CGFloat, end: CGFloat), isLast: Bool) {
        let isTop = place.minY <= whole.minY
        let start = clear.start - (place.minX - whole.minX), end = clear.end - (whole.maxX - place.maxX)
        // Its own inset is a part of that room.
        room = (isTop ? max(start - Metrics.inset, 0) : 0, isTop ? max(end - Metrics.gapWide, 0) : 0)
        // A chat's page (`whose`) has no other button to bring the chats back.
        let hidesSight = !isLast || isZoomed && whose == nil
        if let sight, sight.isHidden != hidesSight { sight.isHidden = hidesSight }
        let free = place.width - room.start - room.end
        nameWidth?.constant = min(max(free - Self.nameless, 0), Self.widestName)
        (isNarrow, isLeast) = (free < (whose == nil ? Self.narrow : Self.narrowRow), free < Self.least)
    }

    /// The bar, and the page on its card under it.
    func stack(_ bar: NSView, over page: NSView, on card: Card) -> NSView {
        card.pin(page)
        self.card = card
        return stacked(bar, card)
    }

    /// `inPlate` stands at the end of the address's plate.
    func bar(
        _ leading: [NSView], _ address: AddressField, inPlate: [NSView], _ trailing: [NSView], sight: TextButton
    ) -> Bar {
        self.sight = sight
        for part in [lead, trail, close, get, keep, capture, blocked, float, sight] as [NSView] {
            part.isHidden = true
        }
        NSLayoutConstraint.activate(widths)
        plate.hold(address, after: [seal], tools: inPlate)
        seal.contentTintColor = .secondaryLabelColor
        seal.toolTip = String(localized: "Private: forgotten when this space closes")
        seal.setAccessibilityLabel(seal.toolTip)
        let bar = Bar.title([])
        row = bar
        set([lead] + leading, [blocked, capture, float, extensions] + trailing + [get, add, keep, close, sight, trail])
        return bar
    }
    /// Puts the plate between what is before it and after it, in the middle of the bar while they leave it room there.
    private func set(_ leading: [NSView], _ trailing: [NSView]) {
        guard let row else { return }
        sides[1].setContentHuggingPriority(.init(1), for: .horizontal)
        row.set(leading + [sides[0], plate, sides[1]], trailing, stretching: sides[0])
        plate.centre(in: row)
    }

    /// The row over a chat's page: the parts of the page's own toolbar (`fill`), whose page it is, and Keep.
    func row(of whose: NSTextField, sight: TextButton) -> Bar {
        (self.sight, self.whose) = (sight, whose)
        room = (0, 0)
        for part in [lead, trail, sight] as [NSView] { part.isHidden = true }
        NSLayoutConstraint.activate(widths)
        whose.font = .ui(TextSize.body)
        whose.textColor = .secondaryLabelColor
        whose.lineBreakMode = .byTruncatingTail
        nameWidth = whose.widthAnchor.constraint(lessThanOrEqualToConstant: Self.widestName)
        nameWidth?.isActive = true
        whose.isHidden = isNarrow
        keep.title = String(localized: "Keep in My Tabs")
        keep.image = .symbol("pin", size: Metrics.iconSmall)
        keep.toolTip = String(localized: "Keep in My Tabs: opens the page in a tab of yours, with your logins")
        for button in [keep, sight] { button.isGlyph = isNarrow }
        let bar = Bar.title([])
        row = bar
        return bar
    }
    /// Puts the toolbar of `page`, the one on show, in the row.
    func fill(from page: BrowserTab) {
        guard row != nil, let whose, let sight, lender !== page else { return }
        giveBack()
        guard let parts = page.toolbar.lend() else { return }
        lender = page
        let tools = parts.tools.filter { !parts.paneOnly.contains($0) }
        plate.hold(parts.address)
        page.plate = plate
        set([lead] + parts.leading, [whose] + tools + [keep, sight, trail])
        spare = [page.meter.button, page.designButton]
        spare.forEach { $0.isHidden = isLeast }
        page.showPage()
        page.showAgentBar()
    }
    private func giveBack() {
        spare.forEach { $0.isHidden = false }
        spare = []
        guard let lender else { return }
        plate.giveBack()
        lender.plate = nil
        lender.toolbar.takeBack()
        lender.showPage()
        lender.showAgentBar()
        self.lender = nil
    }
    /// The page is back beside its chat, without this row.
    func leave() {
        giveBack()
        (card, row, sight, whose, nameWidth) = (nil, nil, nil, nil, nil)
    }

    /// The site, which says where the user is, and then the page's own name for itself. An http page says in its place
    /// that it isn't secure. A page that is no site's shows its address.
    static func words(_ address: String, title: String?) -> NSAttributedString {
        guard let site = SiteIcons.site(address) else {
            return NSAttributedString(string: BrowserHistory.shown(address))
        }
        let isOpen = PageWay.of(URL(string: address), trusted: false, allSecure: true) == .open
        let font = NSFont.ui(TextSize.body)
        let line = NSMutableParagraphStyle()
        line.lineBreakMode = .byTruncatingTail
        let words = NSMutableAttributedString(
            string: BrowserHistory.shown("https://" + site), attributes: [.foregroundColor: NSColor.labelColor])
        if isOpen {
            words.append(
                NSAttributedString(
                    string: "  " + String(localized: "Not Secure"), attributes: [.foregroundColor: NSColor.systemRed]))
        } else if let title = title.flatMap({ BrowserHistory.name($0, on: site) }) {
            words.append(
                NSAttributedString(string: "  " + title, attributes: [.foregroundColor: NSColor.secondaryLabelColor])
            )
        }
        words.addAttributes([.font: font, .paragraphStyle: line], range: NSRange(location: 0, length: words.length))
        return words
    }
}
