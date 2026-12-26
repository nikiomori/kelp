// The pages' half of the window: the page in front with the note beside it, and over it a link's page. The tabs are a
// panel of the inspector (`PlaceSidebar`).
import AppKit
import DesignKit
import KelpKit

@MainActor
final class PlaceHalf: NSView {
    private unowned let place: BrowserPlace

    init(_ place: BrowserPlace) {
        self.place = place
        super.init(frame: .zero)
        for part in [place.pane, place.beside.box, place.beside.grip] as [NSView] { addSubview(part) }
        keepFromAgents()   // an agent's own page too: `kelp browser screenshot` shows it that
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "Web Page"))
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        place.beside.lay(in: bounds, clear: place.clear)
        // Over the page's card, not over the bar that says which page it is.
        let page = place.pane.frame, bar = Metrics.titleBar
        place.glance?.frame = NSRect(x: page.minX, y: bar, width: page.width, height: max(page.height - bar, 0))
    }

    /// Lays a link's page over the one in front.
    func cover(with view: NSView) {
        addSubview(view)
        needsLayout = true
        view.fadeIn(Motion.fast)
    }

    /// The pages come in sight: what was left unused since goes.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { place.closeUnused() }
    }
}
