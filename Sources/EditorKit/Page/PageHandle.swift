import AppKit
import DesignKit
import Markdown

/// The ⋮⋮ in a page's margin, beside the block under the pointer: dragged, it moves the block; clicked, it opens the
/// block's menu.
@MainActor
final class PageHandle: PointerControl {
    private static let side: CGFloat = 22, narrow: CGFloat = 12, gap: CGFloat = 8
    private static let dot: CGFloat = 2, step: CGFloat = 4   // the six dots
    private static let slack: CGFloat = 3   // a press that moves less is a click
    private weak var text: EditorTextView?
    /// The first row of the block it's beside.
    private(set) var row: Int?
    /// Its menu is open: it stays where it is.
    private var isHeld = false
    private var drag: PageDrag?, last: NSEvent?

    init(_ text: EditorTextView) {
        self.text = text
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        layer?.cornerRadius = Metrics.radiusSM
        restFill = .fillHover
        isHidden = true
        toolTip = String(localized: "Drag to move, click for more")
        setAccessibilityRole(.menuButton)
        setAccessibilityLabel(String(localized: "Block"))
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.secondaryLabelColor.setFill()
        for column in 0..<2 {
            for row in 0..<3 {
                let x = bounds.midX + (CGFloat(column) - 0.5) * Self.step,
                    y = bounds.midY + CGFloat(row - 1) * Self.step
                NSBezierPath(
                    ovalIn: NSRect(x: x - Self.dot / 2, y: y - Self.dot / 2, width: Self.dot, height: Self.dot)
                ).fill()
            }
        }
    }

    /// Stands beside the block at `point`, or goes when there's none.
    func point(at point: NSPoint) {
        guard !isHeld else { return }
        guard let text, text.isEditable, let at = text.row(at: point) else { return hide() }
        let first = text.writer.block(at).lowerBound, line = text.lineRect(at: text.page.map.rows[first].text.location)
        let column = text.textContainerOrigin.x, isNarrow = column < Self.side + Self.gap
        let size = NSSize(width: isNarrow ? Self.narrow : Self.side, height: Self.side)
        let x = isNarrow ? (column - Self.narrow) / 2 : column - Self.gap - Self.side
        // Beside the first line of what's drawn whole too.
        frame = NSRect(
            origin: NSPoint(x: x, y: line.minY + (min(line.height, text.page.look.sizes.line) - Self.side) / 2),
            size: size)
        row = first
        if superview !== text { text.addSubview(self) }
        if isHidden { fadeIn() }
    }

    func hide() {
        guard !isHeld else { return }
        row = nil
        if !isHidden { isHidden = true }
    }

    // MARK: Drag and click

    override func mouseDown(with event: NSEvent) {
        guard row != nil, let window else { return }
        last = event
        NSEvent.startPeriodicEvents(afterDelay: 0.1, withPeriod: 0.03)   // the page scrolls under a still pointer
        defer { NSEvent.stopPeriodicEvents() }
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .keyDown, .periodic]),
            !take(next, from: event.locationInWindow)
        {}
    }

    /// One event of a press that began at `start` in the window. True: the press is over.
    func take(_ event: NSEvent, from start: NSPoint) -> Bool {
        guard let text else { return true }
        switch event.type {
        case .leftMouseDragged:
            last = event
            let at = event.locationInWindow
            if drag == nil, let row, hypot(at.x - start.x, at.y - start.y) > Self.slack {
                hide()
                drag = PageDrag(text, block: text.writer.block(row, moves: true), from: text.convert(start, from: nil))
            }
            drag?.move(to: text.convert(at, from: nil))
        case .periodic:
            if let drag, let last, text.autoscroll(with: last) {
                drag.move(to: text.convert(last.locationInWindow, from: nil))
            }
        case .leftMouseUp:
            if let drag { drag.drop() } else { clicked() }
            drag = nil
            return true
        case .keyDown where event.keyCode == 53:   // Esc
            drag?.end()
            drag = nil
            return true
        default: break
        }
        return false
    }

    override func clicked() {
        guard let text, let row, row < text.page.map.rows.count else { return }
        let menu = NSMenu()
        text.addBlockItems(to: menu, for: text.writer.block(row))
        isHeld = true
        restFill = .fillSelected
        MenuCard.show(
            menu, below: self,
            onClose: { [weak self] in
                self?.isHeld = false
                self?.restFill = .fillHover
            })
    }
}

/// A block being dragged by its handle: a card with it beside the pointer, itself dimmed, and a line where it lands.
@MainActor
final class PageDrag {
    private static let beside = NSSize(width: 8, height: -16), pad: CGFloat = 10
    private static let largest = NSSize(width: 480, height: 220)   // of a long section, the card shows the start
    private let text: EditorTextView, block: ClosedRange<Int>, start: NSPoint, depth: Int?
    private let landings: [(row: Int, depths: ClosedRange<Int>)]
    private let was: String   // the text the rows are of: an agent can change the file meanwhile
    private let card: NSView

    init(_ text: EditorTextView, block: ClosedRange<Int>, from start: NSPoint) {
        self.text = text
        self.block = block
        self.start = start
        was = text.string
        landings = text.writer.landings(for: block)
        let first = text.page.map.rows[block.lowerBound]
        depth = first.marker != nil && first.quote == 0 ? first.depth : nil
        text.linkCard?.close()
        let whole = text.frame(of: block)
        var part = whole.insetBy(dx: -Self.pad, dy: -Metrics.gapTight)
        part.size = NSSize(width: min(part.width, Self.largest.width), height: min(part.height, Self.largest.height))
        card = FloatingCard(text.picture(of: part.intersection(text.bounds)), radius: Metrics.radiusSM)
        card.frame.size = part.size
        text.addSubview(card)
        text.landing = PageLanding(dimmed: whole)
    }

    func move(to point: NSPoint) {
        card.setFrameOrigin(NSPoint(x: point.x + Self.beside.width, y: point.y + Self.beside.height))
        guard let near = text.nearest(landings, to: point.y) else { return }
        // To the side, an item goes in or out of the lists there.
        let wanted = (depth ?? 0) + Int(((point.x - start.x) / text.page.look.sizes.indent).rounded())
        let depth = depth.map { _ in min(max(wanted, near.depths.lowerBound), near.depths.upperBound) }
        text.landing?.place = (near.row, depth)
    }

    /// Lets go: the block moves to where the line is.
    func drop() {
        let place = text.landing?.place
        end()
        guard let place else { return }
        guard text.string == was else { return NSSound.beep() }
        let caret = text.selectedRange(), own = text.writer.words(block)
        let isInside = caret.location >= own.location && NSMaxRange(caret) <= NSMaxRange(own)
        let selection = isInside ? caret : NSRange(location: own.location, length: 0)
        text.make(text.writer.move(block, before: place.row, depth: place.depth, selection: selection))
        text.window?.makeFirstResponder(text)
    }

    func end() {
        card.removeFromSuperview()
        text.landing = nil
    }
}

/// Where what's dragged over a page would land: a line there, and the block it's taken from dimmed.
struct PageLanding {
    var dimmed: NSRect?
    var place: (row: Int, depth: Int?)?
}

extension EditorTextView {
    /// From the column's left side to the end of a block's longest line, and its lines from top to bottom.
    func frame(of block: ClosedRange<Int>) -> NSRect {
        let rows = page.map.rows, left = textContainerOrigin.x
        var frame = NSRect(x: left, y: extent(rows[block.lowerBound]).top, width: 0, height: 0)
        for index in block {
            let row = rows[index], (_, bottom) = extent(row)
            var widest = left + page.column
            if page.hasCells(row), let grid = gridFrame {
                widest = grid.maxX + PageGrid.line
            } else if !row.isBoxed, !page.isDrawn(row), row.kind != .rule, let lm = layoutManager,
                let tc = textContainer
            {
                let glyphs = lm.glyphRange(forCharacterRange: row.text, actualCharacterRange: nil)
                widest = left + max(page.look.indent(row), lm.boundingRect(forGlyphRange: glyphs, in: tc).maxX)
            } else if let drawn = editor?.object(
                at: NSPoint(x: left + page.look.indent(row) + 1, y: extent(row).top + 1))
            {
                widest = drawn.frame.maxX
            }
            frame.size.width = max(frame.width, widest - left)
            frame.size.height = max(frame.height, bottom - frame.minY)
        }
        if rows[block.lowerBound].isBoxed { frame = frame.insetBy(dx: 0, dy: -PageLook.codePadding) }
        return frame
    }

    /// A part of the page as it looks now.
    func picture(of part: NSRect) -> NSView {
        let view = NSImageView()
        view.imageScaling = .scaleNone
        view.imageAlignment = .alignTopLeft
        view.wantsLayer = true
        view.layer?.cornerRadius = Metrics.radiusSM
        view.layer?.masksToBounds = true
        guard let rep = bitmapImageRepForCachingDisplay(in: part) else { return view }
        cacheDisplay(in: part, to: rep)
        let image = NSImage(size: part.size)
        image.addRepresentation(rep)
        view.image = image
        return view
    }

    /// The landing whose line is nearest to `y`.
    func nearest(
        _ landings: [(row: Int, depths: ClosedRange<Int>)], to y: CGFloat
    ) -> (row: Int, depths: ClosedRange<Int>)? {
        landings.min { abs(landingY($0.row) - y) < abs(landingY($1.row) - y) }
    }

    /// The middle of the room over a row, or under the last one.
    private func landingY(_ index: Int) -> CGFloat {
        let rows = page.map.rows
        func edge(_ row: PageMap.Row, _ side: CGFloat) -> CGFloat { row.isBoxed ? side * PageLook.codePadding : 0 }
        guard index < rows.count else {
            return rows.last.map { extent($0).bottom + edge($0, 1) + Metrics.gapTight } ?? textContainerOrigin.y
        }
        let top = extent(rows[index]).top + edge(rows[index], -1)
        guard index > 0 else { return top - Metrics.gapTight }
        return (extent(rows[index - 1]).bottom + edge(rows[index - 1], 1) + top) / 2
    }

    /// The line where what's dragged lands, and its own place dimmed.
    func drawLanding() {
        guard let landing else { return }
        if let dimmed = landing.dimmed {
            page.look.background.withAlphaComponent(Metrics.paneDim).setFill()
            dimmed.insetBy(dx: -PageLook.quoteBar, dy: 0).fill(using: .sourceOver)
        }
        guard let place = landing.place else { return }
        // From under an item's mark, as far as the text goes.
        let left =
            textContainerOrigin.x
            + (place.depth.map { CGFloat($0) * page.look.sizes.indent - page.look.sizes.box } ?? 0)
        let right = textContainerOrigin.x + page.column
        NSColor.themeAccent.setFill()
        let line = NSRect(x: left, y: (landingY(place.row) - 1).rounded(), width: right - left, height: 2)
        NSBezierPath(roundedRect: line, xRadius: 1, yRadius: 1).fill()
    }
}
