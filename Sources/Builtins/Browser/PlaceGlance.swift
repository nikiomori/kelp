// A quick look at a link: its page on a card over the one it's on, to close or to keep as a tab.
import AppKit
import DesignKit
import KelpKit
import WebKit

@MainActor
final class PlaceGlance: NSView {
    enum Way { case close, tab, split }
    let page: BrowserTab
    private let ground = FillStack(), card: NSView, under: NSView, name = NSTextField(labelWithString: "")
    private let buttons: [IconButton]
    private let onWay: (Way) -> Void

    init(_ page: BrowserTab, in place: BrowserPlace, onWay: @escaping (Way) -> Void) {
        (self.page, self.onWay) = (page, onWay)
        under = place.pane
        card = place.app.workbench.placeCard()
        let hint = place.app.extensions.hint(String(localized: "Close"), "editor.closeTab")
        buttons = [
            IconButton(.symbol("arrow.up.left.and.arrow.down.right"), tip: String(localized: "Open as a Tab")) {
                onWay(.tab)
            },
            IconButton(.symbol("rectangle.split.2x1"), tip: String(localized: "Open in Split View")) { onWay(.split) },
            IconButton(.symbol("xmark"), tip: hint) { onWay(.close) }
        ]
        super.init(frame: .zero)
        ground.fill = .outside
        name.lineBreakMode = .byTruncatingTail
        name.font = .ui(TextSize.row)
        name.textColor = .secondaryLabelColor
        page.view.translatesAutoresizingMaskIntoConstraints = true
        for part in [ground, card] as [NSView] { addSubview(part) }
        for part in [name, page.view] + buttons { card.addSubview(part) }
        track(owner: self) { [weak page] in
            page.map { ($0.page.title ?? "").isEmpty ? BrowserHistory.bare($0.uri) : $0.page.title ?? "" } ?? ""
        } changed: { [weak self] in
            self?.name.stringValue = $0
        }
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "Quick Look at a Link"))
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        ground.frame = bounds
        ground.layer?.cornerCurve = .continuous
        ground.layer?.cornerRadius = under.layer?.cornerRadius ?? 0   // it lies on the page's own card
        let side = min(Metrics.sheetInset * 2, bounds.width / 10), bar = Metrics.titleBar, button = Metrics.iconButton
        card.frame = bounds.insetBy(dx: side, dy: Metrics.sheetInset)
        let size = card.bounds.size, below = card.isFlipped
        func line(_ height: CGFloat) -> CGFloat {
            let gap = ((bar - height) / 2).rounded()
            return below ? gap : size.height - gap - height
        }
        var end = size.width - Metrics.gapWide
        for view in buttons.reversed() {
            end -= button
            view.frame = NSRect(x: end, y: line(button), width: button, height: button)
            end -= Metrics.iconGap
        }
        let high = ceil(name.fittingSize.height)
        name.frame = NSRect(x: Metrics.pageTop, y: line(high), width: max(end - Metrics.pageTop, 0), height: high)
        page.view.frame = NSRect(x: 0, y: below ? bar : 0, width: size.width, height: max(size.height - bar, 0))
    }

    /// A click beside the card closes it, and so does an Esc that the page has no use for.
    override func mouseDown(with event: NSEvent) {
        if !card.frame.contains(convert(event.locationInWindow, from: nil)) { onWay(.close) }
    }
    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == "\u{1B}" { onWay(.close) } else { super.keyDown(with: event) }
    }
}

extension BrowserPlace {
    /// Opens a link the way its menu said.
    func open(_ address: String, as way: BrowserWeb.Way, from tab: BrowserTab) {
        switch way {
        case .behind: open(address, from: tab, inFront: false)
        case .look: look(at: address)
        case .split:
            guard let id = id(of: tab) ?? tabs.front else { return }
            let other = tabs.open(address, from: id, inFront: false)
            tabs.split(id, with: other)
            tabs.front = other
        }
    }

    /// Shows a link's page over the one in front.
    func look(at address: String) {
        closeGlance()
        let page = BrowserTab(uri: address, app: app, workspace: all.current, home: self)
        let glance = PlaceGlance(page, in: self) { [weak self] in self?.glance(goes: $0) }
        self.glance = glance
        side.cover(with: glance)
        if view.window != nil { page.focus() }
    }

    /// Lets go of the page looked at.
    func closeGlance() {
        guard let gone = glance else { return }
        gone.removeFromSuperview()
        glance = nil
        Task { _ = await gone.page.close() }
    }

    func glance(goes way: PlaceGlance.Way) {
        guard let page = glance?.page, let front = tabs.front, way != .close else {
            closeGlance()
            return focus()
        }
        glance?.removeFromSuperview()
        glance = nil
        keep(page, from: front, beside: way == .split)
    }
}
