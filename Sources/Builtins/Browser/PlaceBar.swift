// The bar over each of the browser's pages: where it is and where it goes, and Add for what stands beside it.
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
    var isAlone = false { didSet { (keep.isHidden, add.isHidden) = (!isAlone, isAlone) } }
    /// Only on pages shown together: puts this one back among the tabs.
    let close = IconButton(.symbol("xmark"), tip: String(localized: "Close Split View"), target: nil, action: nil)
    /// Says that the page is a private one.
    let seal = NSImageView(image: .symbol(PlaceSpaces.privateIcon))
    private let lead = NSView()
    private weak var row: Bar?
    /// Two bars side by side have half the room each: Add is its plus alone.
    var isHalf = false {
        didSet {
            guard isHalf != oldValue else { return }
            add.title = isHalf ? "" : String(localized: "Add")
            add.imagePosition = isHalf ? .imageOnly : .imageLeading
            add.setAccessibilityLabel(String(localized: "Add"))
        }
    }
    /// Set on those of the pages shown together that aren't in front, as a pane without focus has its tabs.
    var isDimmed = false { didSet { row?.alphaValue = isDimmed ? Metrics.tabDim : 1 } }
    private lazy var width = lead.widthAnchor.constraint(equalToConstant: 0)

    /// Room at its start for the window's own buttons, while the side is hidden and the page is under them.
    var room: CGFloat = 0 {
        didSet {
            guard room != oldValue else { return }
            width.constant = room
            lead.isHidden = room == 0
        }
    }

    func bar(_ leading: [NSView], _ address: AddressField, _ trailing: [NSView]) -> Bar {
        for part in [lead, close, get, keep, capture, blocked, float] as [NSView] { part.isHidden = true }
        width.isActive = true
        address.isBezeled = false
        address.drawsBackground = false
        address.focusRingType = .none
        address.font = .ui(TextSize.body)
        seal.contentTintColor = .secondaryLabelColor
        seal.toolTip = String(localized: "Private: forgotten when this space closes")
        seal.setAccessibilityLabel(seal.toolTip)
        let bar = Bar.content(
            [lead] + leading + [seal, address],
            [blocked, capture, float, extensions] + trailing + [get, add, keep, close],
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
