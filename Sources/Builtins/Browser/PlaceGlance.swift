// A quick look at a page on a card. A link's lies over the page it's on, to close or to keep as a tab; an agent's lies
// over the chats, to close or to put beside them.
import AppKit
import DesignKit
import KelpKit
import WebKit

@MainActor
final class PlaceGlance: NSView {
    enum Way { case close, tab, split }
    let page: BrowserTab
    /// The space it was opened in, whose logins it has, and the tab it lies over.
    var under: (space: String, tab: String?)?
    private let ground = FillStack(), card: Card, name = NSTextField(labelWithString: "")
    private let buttons: [IconButton], isOverChats: Bool
    private let onWay: (Way) -> Void

    init(_ page: BrowserTab, overChats: Bool = false, onWay: @escaping (Way) -> Void) {
        (self.page, self.onWay, isOverChats) = (page, onWay, overChats)
        card = page.app.workbench.placeCard()
        let hint = page.app.extensions.hint(String(localized: "Close"), "editor.closeTab")
        let beside = overChats ? String(localized: "With the Chat") : String(localized: "Open in Split View")
        let tab = IconButton(.symbol("arrow.up.left.and.arrow.down.right"), tip: String(localized: "Open as a Tab")) {
            onWay(.tab)
        }
        buttons =
            (overChats ? [] : [tab]) + [
                IconButton(.symbol("rectangle.split.2x1"), tip: beside) { onWay(.split) },
                IconButton(.symbol("xmark"), tip: hint) { onWay(.close) }
            ]
        super.init(frame: .zero)
        ground.fill = .outside
        name.lineBreakMode = .byTruncatingTail
        name.font = .ui(TextSize.row)
        name.textColor = .secondaryLabelColor
        page.view.translatesAutoresizingMaskIntoConstraints = true
        page.placeBar.isFlat = true   // its card is this one
        for part in [ground, card] as [NSView] { addSubview(part) }
        for part in [name, page.view] + buttons { card.addSubview(part) }
        track(owner: self) { [weak page] in
            (page?.shownPage).map { ($0.page.title ?? "").isEmpty ? BrowserHistory.bare($0.uri) : $0.page.title ?? "" }
                ?? ""
        } changed: { [weak self] in
            self?.name.stringValue = $0
        }
        setAccessibilityRole(.group)
        setAccessibilityLabel(
            overChats ? String(localized: "Web Page") : String(localized: "Quick Look at a Link"))
        if overChats { keepFromAgents() }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    /// Over the chats the card has the keys, not the page: a key typed there takes the page from its agent, and so
    /// would the Esc that closes the card.
    override var acceptsFirstResponder: Bool { isOverChats }

    override func layout() {
        super.layout()
        ground.frame = bounds
        ground.layer?.cornerCurve = .continuous
        ground.layer?.cornerRadius = card.layer?.cornerRadius ?? 0   // it lies on the page's card, as round as this one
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
        if way != .behind { small(of: tab).map(keep) }
        switch way {
        case .behind: follow(address, from: tab, inFront: false)
        case .look: look(at: address)
        case .split:
            guard let id = id(of: tab) ?? tabs.front else { return }
            split(id, with: tabs.open(address, from: id, inFront: false))
        }
    }

    /// Shows a link's page over the one in front.
    func look(at address: String) {
        closeGlance()
        let page = BrowserTab(uri: address, app: app, workspace: all.current, home: self)
        let glance = PlaceGlance(page) { [weak self] in self?.glance(goes: $0) }
        glance.under = (space: all.current, tab: tabs.front)
        self.glance = glance
        half.cover(with: glance)
        if view.window != nil { page.focus() }
    }

    /// Lets go of the page looked at. One with something typed in it stays as a tab behind the others, unless the user
    /// agreed to lose that: they only went elsewhere.
    func closeGlance() {
        guard let gone = glance else { return }
        let page = gone.page
        gone.removeFromSuperview()
        glance = nil
        let holds = !page.holds.typed.isEmpty && !page.asked.leaving.agreed
        if holds, let under = gone.under, all.space(under.space) != nil {
            page.placeBar.isFlat = false
            var id = ""
            all.change(under.space) { id = $0.tabs.open(page.uri, from: under.tab, inFront: false) }
            live[id] = page
            return
        }
        page.asked.leaving.agreed = true
        Task { _ = await page.close() }
    }

    func glance(goes way: PlaceGlance.Way) {
        guard let page = glance?.page, let front = tabs.front, way != .close else {
            if let page = glance?.page, !page.holds.typed.isEmpty, !page.asked.leaving.agreed {
                Task {
                    guard await page.mayLeave(), page === glance?.page else { return }
                    page.asked.leaving.agreed = true
                    glance(goes: .close)
                }
                return
            }
            closeGlance()
            return focus()
        }
        glance?.removeFromSuperview()
        glance = nil
        page.placeBar.isFlat = false
        keep(page, from: front, beside: way == .split)
    }
}
