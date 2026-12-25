// What a strip behind an edge shows once it is out: a line of news, the projects over a card, and who is at work.
import AppKit
import Core
import DesignKit
import KelpKit

/// A project's icon on its tile, on a fill that keeps the tile's shape when the icon has a clear background.
private final class StripTile: NSImageView {
    init(_ item: StripItem, app: AppModel) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Metrics.radiusXS
        layer?.masksToBounds = true
        imageScaling = .scaleProportionallyUpOrDown
        if let repo = item.repo { ProjectIcon.show(repo, in: self, app: app) }
        fill()
        widthAnchor.constraint(equalToConstant: Metrics.iconMenu).isActive = true
        heightAnchor.constraint(equalToConstant: Metrics.iconMenu).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }

    /// A layer's colour keeps the appearance it was set in, so it is set again when the Mac goes light or dark.
    private func fill() {
        effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = NSColor.fillHover.cgColor }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        fill()
    }
}

@MainActor
private func label(_ text: String, _ color: NSColor, font: NSFont = .ui(TextSize.row)) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.font = font
    label.textColor = color
    label.lineBreakMode = .byTruncatingTail
    return label
}

@MainActor
private func count(_ text: String) -> NSTextField {
    let count = label(text, .secondaryLabelColor, font: .uiDigits(TextSize.caption))
    count.setContentCompressionResistancePriority(.required, for: .horizontal)
    return count
}

@MainActor
private func mark(_ item: StripItem, app: AppModel) -> StatusMark {
    let mark = StatusMark(.row)
    mark.status = StripModel.status(item.cell)
    if let lead = app.session(item.session) { mark.follow(lead) }
    return mark
}

/// One piece of news in a line: the project and what its agent wants, did or failed at. Clicks and drags go through to
/// the strip under it.
final class StripLine: NSView {
    private static let wordsWidest: CGFloat = 280   // the most the words run before they truncate

    init(_ item: StripItem, more: Int, app: AppModel) {
        super.init(frame: .zero)
        let words = label(StripModel.brief(item.words ?? ""), item.cell.wordsColor)
        words.widthAnchor.constraint(lessThanOrEqualToConstant: Self.wordsWidest).isActive = true
        let row = NSStackView(
            views: [StripTile(item, app: app), label(item.name, .labelColor), words]
                + (more > 0 ? [count("+\(more)")] : []))
        row.spacing = Metrics.gapWide
        let side = (StripButton.stripHeight - Metrics.iconMenu) / 2
        pin(row, inset: NSEdgeInsets(top: 0, left: side, bottom: 0, right: StripSide.inset))
        heightAnchor.constraint(equalToConstant: StripButton.stripHeight).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A control of the strip's: it answers the pointer and takes the first click while Kelp is behind other apps.
class StripControl: PointerControl {
    var onMenu: (() -> NSMenu)?

    init(_ item: StripItem, _ parts: [NSView], height: CGFloat, radius: CGFloat, sides: (CGFloat, CGFloat)) {
        super.init(frame: .zero)
        tracksAlways = true
        layer?.cornerRadius = radius
        let row = NSStackView(views: parts)
        row.spacing = Metrics.gapWide
        pin(row, inset: NSEdgeInsets(top: 0, left: sides.0, bottom: 0, right: sides.1))
        heightAnchor.constraint(equalToConstant: height).isActive = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(item.name), \(StripModel.status(item.cell).words)")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func menu(for event: NSEvent) -> NSMenu? { onMenu?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
}

/// The projects along the top of a card, each with its agent's mark. The one the card is about stands on a plate with
/// its name, and a click on another shows its agent.
final class StripHeads: NSView {
    /// How many projects fit over a card. Past them, a number says how many more there are.
    static let most = 5
    private let row = NSStackView()
    private let menuFor: (StripItem) -> NSMenu, pick: (StripItem) -> Void

    init(menu: @escaping (StripItem) -> NSMenu, pick: @escaping (StripItem) -> Void) {
        (menuFor, self.pick) = (menu, pick)
        super.init(frame: .zero)
        row.spacing = Metrics.lineGap
        // A pill's own room at its ends stands out of the card's column, so its icon is over the text under it.
        pin(row, inset: NSEdgeInsets(top: 0, left: -Metrics.gapTight, bottom: 0, right: 0))
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Returns the projects shown over the card about `shown`, in their usual order, and how many are left out. When
    /// there are too many, the quietest go.
    static func fitting(_ items: [StripItem], shown: String) -> (heads: [StripItem], rest: Int) {
        let loud = items.sorted { ($0.workspace != shown ? 1 : 0, $0.cell) < ($1.workspace != shown ? 1 : 0, $1.cell) }
        let kept = Set(loud.prefix(most).map(\.workspace))
        return (items.filter { kept.contains($0.workspace) }, items.count - kept.count)
    }

    /// `position` says which of the waiting questions the card shows, and out of how many.
    func update(_ items: [StripItem], shown: String, position: (Int, Int)?, app: AppModel) {
        let (heads, rest) = Self.fitting(items, shown: shown)
        let pills = heads.map { item in
            let on = item.workspace == shown
            let parts =
                [StripTile(item, app: app)] + (on ? [label(item.name, .labelColor)] : []) + [mark(item, app: app)]
            let pill = StripControl(
                item, parts, height: Metrics.rowSection, radius: Metrics.rowSection / 2,
                sides: (Metrics.gapTight, Metrics.gapWide))
            pill.restFill = on ? .fillHover : nil
            pill.onClick = on ? nil : { [pick] in pick(item) }
            pill.onMenu = { [menuFor] in menuFor(item) }
            pill.toolTip = on ? nil : item.name
            return pill
        }
        let which = position.map { [count(String(localized: "\($0.0) of \($0.1)"))] } ?? []
        row.setViews(pills + (rest > 0 ? [count("+\(rest)")] : []) + [NSView()] + which, in: .leading)
    }
}

/// Who is at work: a row for each project, with what its agent does.
final class StripList: NSView {
    init(
        _ items: [StripItem], app: AppModel, menu: @escaping (StripItem) -> NSMenu, pick: @escaping (StripItem) -> Void
    ) {
        super.init(frame: .zero)
        let rows = items.map { item in
            let does =
                item.cell == .working ? app.session(item.session)?.displayTitle : item.words.map(StripModel.brief)
            let words = label(does ?? "", item.cell.wordsColor), more = item.agents.count - 1
            words.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let row = StripControl(
                item,
                [StripTile(item, app: app), label(item.name, .labelColor), words]
                    + (more > 0 ? [count("+\(more)")] : [])
                    + [NSView(), mark(item, app: app)],
                height: Metrics.rowSection, radius: Metrics.radiusSM, sides: (Metrics.gap, Metrics.gap))
            row.onClick = { pick(item) }
            row.onMenu = { menu(item) }
            return row
        }
        let stack = NSStackView.column(rows, spacing: 0)
        for row in rows { row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        let side = Metrics.gapWide
        pin(stack, inset: NSEdgeInsets(top: side, left: Metrics.gap, bottom: side, right: side))
        widthAnchor.constraint(equalToConstant: StripSide.listWidth).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
}
