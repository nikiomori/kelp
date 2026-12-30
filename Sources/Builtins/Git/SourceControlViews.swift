import AppKit
import Core
import DesignKit
import KelpKit

struct RowAction {
    let symbol: String, title: String, stays: Bool, run: @MainActor () -> Void
    /// `title` is in English; it shows translated (in the tooltip, accessibility and the context menu). One that
    /// `stays` shows without the pointer too; it goes last, so it keeps its place when the others come.
    init(_ symbol: String, _ title: String, stays: Bool = false, _ run: @escaping @MainActor () -> Void) {
        self.symbol = symbol
        self.title = loc(title)
        self.stays = stays
        self.run = run
    }
}

/// The Graph pane's header. A click folds the pane and a drag sizes it (VS Code's view header and sash in one).
final class GraphBar: NSView {
    /// A section's row, and the line over it.
    static var height: CGFloat { TextSize.of(Metrics.rowSection) + 1 }
    /// `onResize` gets where the bar's top should be, a height in the window.
    var onToggle: (() -> Void)?, onResize: ((CGFloat) -> Void)?, onRefresh: (() -> Void)?
    /// Opens the whole history, on the project's Git page.
    var onOpen: (() -> Void)?
    var expanded = true {
        didSet {
            cell?.expanded = expanded
            window?.invalidateCursorRects(for: self)
        }
    }
    private var cell: SectionCell?
    /// Whether Refresh is at work.
    var busy: Bool {
        get { cell?.busy ?? false }
        set { cell?.busy = newValue }
    }
    /// Under the pointer the header greys in as a list row does (inset, rounded). A click folds it as the other
    /// sections' headers do, with no press of its own.
    private let fill = NSView()

    init() {
        super.init(frame: .zero)
        let sectionCell = SectionCell(
            title: loc(SourceControlController.Section.graph.rawValue), count: nil, expanded: true,
            actions: [
                RowAction("arrow.clockwise", "Refresh") { [weak self] in self?.onRefresh?() },
                RowAction("arrow.up.left.and.arrow.down.right", "Open Git Page", stays: true) { [weak self] in
                    self?.onOpen?()
                }
            ])
        let sep = NSBox()
        sep.boxType = .separator
        fill.wantsLayer = true
        fill.layer?.cornerRadius = Metrics.radiusSM
        for part in [sep, fill, sectionCell] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            addSubview(part)
        }
        NSLayoutConstraint.activate([
            // A control's height round the title, which stands low in the bar (`ListRowView.pill`).
            fill.heightAnchor.constraint(equalToConstant: TextSize.of(Metrics.control)),
            fill.bottomAnchor.constraint(equalTo: bottomAnchor),
            fill.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            fill.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            sep.topAnchor.constraint(equalTo: topAnchor),
            sep.heightAnchor.constraint(equalToConstant: Metrics.hairline),
            sep.leadingAnchor.constraint(equalTo: leadingAnchor),
            sep.trailingAnchor.constraint(equalTo: trailingAnchor),
            sectionCell.topAnchor.constraint(equalTo: sep.bottomAnchor),
            sectionCell.bottomAnchor.constraint(equalTo: bottomAnchor),
            sectionCell.leadingAnchor.constraint(equalTo: leadingAnchor),
            sectionCell.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        // Not clipped: NSBox draws its line half a point over the frame it is given, so clipped at the bar's top the
        // line over Graph showed half as thick as the others.
        cell = sectionCell
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.disclosureTriangle)
        setAccessibilityLabel(loc("Graph"))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func mouseEntered(with event: NSEvent) { setHovering(true) }
    override func mouseExited(with event: NSEvent) { setHovering(false) }
    private func setHovering(_ on: Bool) {
        cell?.setHover(on)
        fill.fadeBackground(to: on ? .fillHover : nil)
    }
    override func resetCursorRects() {
        if expanded {
            addCursorRect(NSRect(x: 0, y: bounds.height - 4, width: bounds.width, height: 4), cursor: .resizeUpDown)
        }
    }
    override func accessibilityPerformPress() -> Bool {
        onToggle?()
        return true
    }
    override func accessibilityValue() -> Any? { expanded }

    /// Where the drag started, and how far under the bar's top the pointer took it. The bar follows the pointer, not
    /// the distance it moved, so after a limit stopped it, it waits under the pointer rather than drifting from it.
    private var start: CGFloat = 0, grab: CGFloat = 0, dragged = false
    override func mouseDown(with event: NSEvent) {
        start = event.locationInWindow.y
        grab = convert(bounds, to: nil).maxY - start
        dragged = false
    }
    override func mouseDragged(with event: NSEvent) {
        let pointerY = event.locationInWindow.y
        dragged = dragged || (expanded && abs(pointerY - start) > 3)
        guard dragged else { return }
        onResize?(pointerY + grab)
    }
    override func mouseUp(with event: NSEvent) {
        guard !dragged else { return }
        onToggle?()
    }
}

/// The commit message, where ⌘↩ commits, as in VS Code.
final class CommitTextView: NSTextView, NSTextViewDelegate {
    /// Its own steps for ⌘Z, which go with it, as `StartPrompt`'s.
    private let steps = UndoManager()
    func undoManager(for view: NSTextView) -> UndoManager? { steps }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        delegate = self
    }
    /// A message put here by Kelp starts anew: a step before it is of words that are gone, and AppKit fails at it.
    override var string: String { didSet { steps.removeAllActions() } }
    var onCommit: (() -> Void)?
    /// Called for ⌥⌘↩, which has the agent write the message.
    var onAgent: (() -> Void)?
    /// Room kept free in the top-right corner, where the agent's logo sits over the field. The first line wraps before
    /// it, and the lines under it run the whole width.
    var corner: CGFloat = 0 { didSet { if corner != oldValue { exclude() } } }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        exclude()
    }
    private func exclude() {
        guard let container = textContainer else { return }
        let rect = NSRect(x: container.size.width - corner, y: 0, width: corner, height: 14)   // the first line
        container.exclusionPaths = corner > 0 ? [NSBezierPath(rect: rect)] : []
    }
    /// How tall the message wants to be, from one line up to `maxLines`.
    func fittingHeight(maxLines: Int) -> CGFloat? {
        guard let lm = layoutManager, let tc = textContainer else { return nil }
        lm.ensureLayout(for: tc)
        let edges = textContainerInset.height * 2, lines = lm.usedRect(for: tc).height + edges
        // The cap from the font's own line, so the last line is whole at a larger Text size too.
        let line = font.map { lm.defaultLineHeight(for: $0) } ?? 17
        return min(max(TextSize.of(30), ceil(lines)), ceil(CGFloat(maxLines) * line + edges))
    }
    var onChange: (() -> Void)?
    private func isCommitKey(_ event: NSEvent) -> Bool {
        (event.keyCode == 36 || event.keyCode == 76) && event.modifierFlags.contains(.command)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, isCommitKey(event) {
            if event.modifierFlags.contains(.option), let onAgent { onAgent() } else { onCommit?() }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    override func keyDown(with event: NSEvent) {
        guard isCommitKey(event) else { return super.keyDown(with: event) }
        if event.modifierFlags.contains(.option), let onAgent { onAgent() } else { onCommit?() }
    }
    override func didChangeText() {
        super.didChangeText()
        onChange?()
    }
}

/// The message field's rounded border. AppKit calls `updateLayer` again on every light / dark change.
class FieldBox: NSView {
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.cornerRadius = Metrics.radiusSM
        layer?.borderWidth = Metrics.hairline
        layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.backgroundColor = NSColor.fillRest.cgColor
    }
}
