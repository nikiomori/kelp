import AppKit
import Core
import DesignKit
import KelpKit

/// The Tasks tab's Board: the chosen list in the Agents Overview's stages, with Ideas and Plan before them. Each
/// task is the list's row on a card; its column is worked out (`TaskViews.board`), never dragged to. A double click
/// shows the line on its page, a right click its menu.
@MainActor
final class TaskBoard {
    let scroll = NSScrollView()
    private let model: TasksModel
    private let board = FlippedView()
    /// The narrowest a column gets before the board scrolls sideways.
    private static let narrowest: CGFloat = 160
    /// The columns, laid out once, and the cards by task: a change moves, adds or drops only the cards it touches, so
    /// a card under the pointer or held down stays the one it was.
    private var columns: [BoardColumn] = []
    private var cards: [String: TaskCard] = [:]

    init(model: TasksModel) {
        self.model = model
        board.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = board
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        // The board is the tab's width (wider only when the columns need it: then it scrolls sideways), and as tall as
        // its longest column or the tab. Its wish for the tab's width is weaker than every pane's and the window's
        // keeping its size: the board takes the room it's given, and never widens the tab or the window.
        let wide = CGFloat(TaskColumn.allCases.count) * (Self.narrowest + Metrics.gapWide) + 2 * Metrics.pageInset
        let fitsTab = board.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
        fitsTab.priority = .fittingSizeCompression
        NSLayoutConstraint.activate([
            fitsTab, board.widthAnchor.constraint(greaterThanOrEqualToConstant: wide),
            board.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor)
        ])
        scroll.setAccessibilityLabel(String(localized: "Board"))
    }

    /// Shows the columns side by side, of one width, each hanging from the top.
    func show(_ shown: [(column: TaskColumn, rows: [TaskRow])]) {
        if columns.count != shown.count { lay(shown.count) }
        var old = cards
        cards = [:]
        for (column, (kind, rows)) in zip(columns, shown) {
            let cards = rows.map { row in
                let card = old.removeValue(forKey: row.id) ?? TaskCard()
                self.show(row, on: card)
                self.cards[row.id] = card
                return card
            }
            column.show(kind.title, cards)
        }
    }

    /// Lays `count` empty columns side by side.
    private func lay(_ count: Int) {
        board.subviews.forEach { $0.removeFromSuperview() }
        cards = [:]
        columns = (0..<count).map { _ in BoardColumn() }
        var previous: NSView?
        for view in columns.map(\.stack) {
            board.addSubview(view)
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: board.topAnchor, constant: Metrics.pageTop),
                previous.map { view.leadingAnchor.constraint(equalTo: $0.trailingAnchor, constant: Metrics.gapWide) }
                    ?? view.leadingAnchor.constraint(equalTo: board.leadingAnchor, constant: Metrics.pageInset),
                board.bottomAnchor.constraint(greaterThanOrEqualTo: view.bottomAnchor, constant: Metrics.pageTop)
            ])
            if let previous { view.widthAnchor.constraint(equalTo: previous.widthAnchor).isActive = true }
            previous = view
        }
        previous?.trailingAnchor.constraint(equalTo: board.trailingAnchor, constant: -Metrics.pageInset).isActive = true
    }

    private func show(_ row: TaskRow, on card: TaskCard) {
        let app = model.app
        card.cell.show(app, row, place: [model.projectName(row.repo), row.place].joined(separator: " › "))
        card.asks = row.work == .asks
        card.onOpen = { TaskActions.open(app, row) }
        card.menuFor = {
            let menu = NSMenu()
            TaskActions.fill(menu, app, row)
            return menu
        }
    }
}

/// A column of the board: its heading with the count, then its cards, or a dash while it has none (an empty column
/// stays, so the others don't move).
@MainActor
private final class BoardColumn {
    let stack = NSStackView()
    private let none = NSTextField.label("—", font: .ui(TextSize.caption), color: .tertiaryLabelColor)
    private var heading: SectionHeading?
    private var said: (String, Int)?
    /// As tall as its cards, so they hang from the top (a taller stack would keep them at its foot).
    private lazy var height = stack.heightAnchor.constraint(equalToConstant: 0)

    init() {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Metrics.gap
        stack.translatesAutoresizingMaskIntoConstraints = false
        height.isActive = true
    }

    func show(_ title: String, _ cards: [NSView]) {
        if said.map({ $0 != (title, cards.count) }) ?? true {
            heading = SectionHeading(title, count: cards.count)
            said = (title, cards.count)
        }
        let views = [heading].compactMap { $0 } + (cards.isEmpty ? [none] : cards)
        guard stack.arrangedSubviews != views else { return }
        for view in stack.arrangedSubviews where !views.contains(view) { view.removeFromSuperview() }
        for (index, view) in views.enumerated() where stack.arrangedSubviews.firstIndex(of: view) != index {
            let new = view.superview !== stack
            if !new { stack.removeArrangedSubview(view) }   // it moves within the column, still in its window
            stack.insertArrangedSubview(view, at: index)
            if new { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        }
        height.isActive = false   // measured without the height it had
        height.constant = stack.fittingSize.height
        height.isActive = true
    }
}

/// A card's ground: the list's rest fill with the card's corners, lighter under the pointer, dipping when clicked. When
/// its agent asks, an orange glow around it, as the Agents Overview's card has.
@MainActor
private final class TaskCard: NSView {
    let cell = TaskCell()
    var onOpen: () -> Void = {}
    var menuFor: () -> NSMenu? = { nil }
    var asks = false {
        didSet {
            guard asks != oldValue else { return }
            if asks { layer?.addSublayer(glow) } else { glow.removeFromSuperlayer() }
            needsLayout = true
        }
    }
    private var area: NSTrackingArea?
    private var hovering = false {
        didSet { if hovering != oldValue { showFill() } }
    }
    /// The glow: a shadow of the card's shape, masked to outside the card, so the card itself keeps its own fill.
    private let glow = CALayer()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerRadius = Metrics.radiusMD
        layer?.cornerCurve = .continuous
        fadeBackground(to: .fillRest, held: true)   // a board drawn again doesn't fade its cards in
        pin(cell)
        heightAnchor.constraint(equalToConstant: TextSize.of(Metrics.rowTwoLine)).isActive = true
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func showFill() { fadeBackground(to: hovering ? .fillHover : .fillRest) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        area = retracked(area, .activeInKeyWindow)
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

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
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.frame = bounds
        glow.shadowPath = shape
        glow.shadowOffset = .zero
        glow.shadowRadius = Metrics.gap
        glow.shadowOpacity = 1
        glow.mask = mask
        CATransaction.commit()
        showGlow()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        showFill()
        if asks { showGlow() }
    }
    private func showGlow() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            glow.shadowColor = NSColor.systemOrange.cgColor
        }
    }

    // Held, it dips as every control does; let go, it springs back.
    override func mouseDown(with event: NSEvent) {
        pressDown()
        if event.clickCount == 2 { onOpen() } else { super.mouseDown(with: event) }
    }
    override func mouseUp(with event: NSEvent) {
        pressUp()
        super.mouseUp(with: event)
    }
    override func menu(for event: NSEvent) -> NSMenu? { menuFor() }
}
