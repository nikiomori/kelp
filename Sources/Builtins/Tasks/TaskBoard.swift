import AppKit
import Core
import DesignKit
import KelpKit

/// The Tasks tab's Board: the chosen list in the Agents Overview's stages, with Ideas and Plan before them. Each
/// task is the list's row on a card; its column is worked out (`TaskViews.board`), never dragged to. A double click
/// shows the line on its page, a right click its menu.
@MainActor
final class TaskBoard {
    let scroll: NSScrollView
    private let model: TasksModel
    private let board = FlippedView()
    private var columns: [BoardColumn] = []
    /// The narrowest a column gets before the board scrolls sideways.
    private static let narrowest: CGFloat = 160

    init(model: TasksModel) {
        self.model = model
        let scroll = BoardScroll()
        self.scroll = scroll
        scroll.documentView = board
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.setAccessibilityLabel(String(localized: "Board"))
        scroll.onMove = { [weak self] in
            if let self, !self.scroll.isHidden { lay() }
        }
    }

    /// Shows the columns side by side, of one width, each hanging from the top.
    func show(_ shown: [(column: TaskColumn, rows: [TaskRow])]) {
        if columns.count != shown.count {
            columns = shown.map { _ in BoardColumn { [weak self] in self?.show($0, on: $1) } }
            board.subviews = columns
        }
        for (column, (kind, rows)) in zip(columns, shown) { column.show(kind.title, rows) }
        lay(again: true)
    }

    /// Lays the columns in the tab's width (in more when they need it: then the board scrolls sideways) and has each
    /// show its cards in sight, those it shows already too when `again`. By hand: held by constraints, and with every
    /// card made at once, a board of five hundred tasks stopped the window for seconds.
    private func lay(again: Bool = false) {
        let room = scroll.contentView.bounds.size, count = CGFloat(columns.count)
        let wide = max(room.width, count * (Self.narrowest + Metrics.gapWide) + 2 * Metrics.pageInset)
        let width = (wide - 2 * Metrics.pageInset - (count - 1) * Metrics.gapWide) / count
        for (at, column) in columns.enumerated() {
            let x = Metrics.pageInset + CGFloat(at) * (width + Metrics.gapWide)
            column.frame = board.backingAlignedRect(
                NSRect(x: x, y: Metrics.pageTop, width: width, height: column.tall), options: .alignAllEdgesNearest)
        }
        let tallest = (columns.map(\.frame.maxY).max() ?? 0) + Metrics.pageTop
        board.setFrameSize(NSSize(width: wide, height: max(room.height, tallest)))
        let sight = scroll.documentVisibleRect
        for column in columns { column.fill(column.convert(sight, from: board), again: again) }
    }

    private func show(_ row: TaskRow, on card: TaskCard) {
        card.id = row.id
        let app = model.app
        let files = row.grown(in: app.latest(TasksEvent.self, row.repo)?.pages ?? [])?.files?.count ?? 0
        let place = [model.projectName(row.repo), row.place].joined(separator: " › ")
        card.task.show(app, row, place: files == 0 ? place : place + " · " + String(localized: "\(files) files"))
        card.asks = row.work == .asks
        card.onOpen = { TaskActions.open(app, row) }
        card.menuFor = {
            let menu = NSMenu()
            TaskActions.fill(menu, app, row)
            return menu
        }
    }
}

/// A scroll view that says when it scrolled or changed its size.
private final class BoardScroll: NSScrollView {
    var onMove: () -> Void = {}
    override func tile() {
        super.tile()
        onMove()
    }
    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        onMove()
    }
}

/// A column of the board: its heading with the count, then its cards, or a dash while it has none (an empty column
/// stays, so the others don't move).
@MainActor
private final class BoardColumn: NSView {
    private let show: (TaskRow, TaskCard) -> Void
    private let none = NSTextField.label("—", font: .ui(TextSize.caption), color: .tertiaryLabelColor)
    private var heading = SectionHeading(""), said: (String, Int)?
    private var rows: [TaskRow] = [], cards: [TaskCard] = []
    /// Where the cards start, and from one card's top to the next one's.
    private var top: CGFloat = 0
    private let card = TextSize.of(Metrics.rowTwoLine)
    private var step: CGFloat { card + Metrics.gap }
    override var isFlipped: Bool { true }

    init(show: @escaping (TaskRow, TaskCard) -> Void) {
        self.show = show
        super.init(frame: .zero)
        none.sizeToFit()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ title: String, _ rows: [TaskRow]) {
        self.rows = rows
        guard said.map({ $0 != (title, rows.count) }) ?? true else { return }
        said = (title, rows.count)
        heading = SectionHeading(title, count: rows.count)
        top = heading.fittingSize.height + Metrics.gap
    }

    /// As tall as its cards, or its dash.
    var tall: CGFloat { top + (rows.isEmpty ? none.frame.height : CGFloat(rows.count) * step - Metrics.gap) }

    /// Shows a card for each task in `sight` (in the column) and for one past each end of it. A task that stays keeps
    /// its card, and one that comes takes the card of one that went.
    func fill(_ sight: NSRect, again: Bool) {
        heading.frame = NSRect(x: 0, y: 0, width: bounds.width, height: top - Metrics.gap)
        none.setFrameOrigin(NSPoint(x: 0, y: top))
        let shown = shownRows(sight)
        var free = cards
        let kept = shown.map { at in free.firstIndex { $0.id == rows[at].id }.map { free.remove(at: $0) } }
        free.forEach { $0.isHidden = true }   // forgets the pointer
        cards = zip(shown, kept).map { at, kept in
            let card = kept ?? free.popLast() ?? TaskCard()
            card.isHidden = false
            card.frame = NSRect(x: 0, y: top + CGFloat(at) * step, width: bounds.width, height: self.card)
            if again || kept == nil { show(rows[at], card) }
            return card
        }
        let views = [heading, rows.isEmpty ? none : nil].compactMap { $0 } + cards
        if subviews != views { subviews = views }
    }

    /// The rows in `sight`, and those whose card is held down or has the keyboard. All of them under VoiceOver, which
    /// reads only the cards there are.
    private func shownRows(_ sight: NSRect) -> [Int] {
        if NSWorkspace.shared.isVoiceOverEnabled { return Array(rows.indices) }
        let near = sight.insetBy(dx: 0, dy: -step)
        let from = Int(((near.minY - top) / step).rounded(.down)), to = Int(((near.maxY - top) / step).rounded(.up))
        let seen = rows.indices.clamped(to: from..<max(from, to))
        let focus = window?.firstResponder as? NSView
        let held = cards.filter { $0.pressed || focus?.isDescendant(of: $0) == true }.map(\.id)
        return held.isEmpty ? Array(seen) : rows.indices.filter { seen.contains($0) || held.contains(rows[$0].id) }
    }
}

/// A task's card: a choice card (`ChoiceCard`), on the rest grey, a step darker under the pointer, darker still and
/// dipping while held, with the focus ring on its corners. A double click opens it, as Space, Return or VoiceOver's
/// press do. When its agent asks, an orange glow around it, as the Agents Overview's card has.
@MainActor
private final class TaskCard: ChoiceCard {
    let task = TaskCell()
    /// The task it shows (`TaskRow.id`).
    var id = ""
    var onOpen: () -> Void = {}
    var menuFor: () -> NSMenu? = { nil }
    var asks = false {
        didSet {
            guard asks != oldValue else { return }
            if asks { layer?.addSublayer(glow) } else { glow.removeFromSuperlayer() }
            needsLayout = true
        }
    }
    /// The glow: a shadow of the card's shape, masked to outside the card, so the card itself keeps its own fill.
    private let glow = CALayer()

    init() {
        super.init(frame: .zero)
        setAccessibilityElement(false)   // VoiceOver reaches the cell's checkbox and words, as on a list's row
        pin(task)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// A single click only lights the card; a double click opens it (`mouseDown`), and so do the keys and VoiceOver.
    override func clicked() { if !clicking { onOpen() } }
    private var clicking = false
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount == 2 { onOpen() }
    }
    override func mouseUp(with event: NSEvent) {
        clicking = true
        super.mouseUp(with: event)
        clicking = false
    }

    override func layout() {
        super.layout()
        guard asks else { return }
        let shape = CGPath(
            roundedRect: bounds, cornerWidth: Metrics.radiusMD, cornerHeight: Metrics.radiusMD, transform: nil)
        // The mask covers the glow's reach around the card, with the card's own shape cut out of it.
        let reach = 4 * Metrics.gap
        let mask = CAShapeLayer()
        mask.frame = bounds.insetBy(dx: -reach, dy: -reach)
        let outside = CGMutablePath()
        outside.addRect(mask.bounds)
        outside.addPath(shape, transform: CGAffineTransform(translationX: reach, y: reach))
        mask.path = outside
        mask.fillRule = .evenOdd
        CATransaction.still {
            glow.frame = bounds
            glow.shadowPath = shape
            glow.shadowOffset = .zero
            glow.shadowRadius = Metrics.gap
            glow.shadowOpacity = 1
            glow.mask = mask
        }
        showGlow()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if asks { showGlow() }
    }
    private func showGlow() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            glow.shadowColor = NSColor.needsYou.cgColor
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? { menuFor() }

    /// Tab goes to the card past the board's edge, and the ones after it are made as it comes into sight. The window
    /// works out where Tab goes only once, so it's asked again, for those.
    override func becomeFirstResponder() -> Bool {
        scrollToVisible(bounds)
        window?.recalculateKeyViewLoop()
        return super.becomeFirstResponder()
    }
}
