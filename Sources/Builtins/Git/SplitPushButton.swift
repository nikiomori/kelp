import AppKit
import DesignKit
import KelpKit

/// A push button with a menu. The menu's arrow sits inside the button's capsule behind a hairline, as in VS Code's
/// Commit, not in a second capsule beside it, because two capsules read as two actions. macOS's NSComboButton would
/// do it, but takes no accent tint.
@MainActor
final class SplitPushButton: NSButton {
    private static let arrowSize = CGSize(width: 26, height: 22)   // the menu half of the button
    private static let dividerHeight: CGFloat = 16   // the line between the two halves
    /// Opens the menu, with its own target and action.
    let arrow = PointerButton(frame: .zero)
    private let divider = NSView()
    private var keyWatch: ActiveWatch?
    let glow = EdgeGlow(radius: Metrics.radiusSM, spread: 4, strength: 0.7)
    private let ring = StatusMark(.row)
    /// What the button's action is doing. A ring turns in the capsule while the action runs; how it ended shows as
    /// light along the button's edge, as on a tab or a pane, and the words on the button say which state it is.
    enum Work { case none, running, done, failed }
    var work = Work.none {
        didSet {
            guard work != oldValue else { return }
            ring.status = work == .running ? .working : nil
            switch work {
            case .none: glow.show(nil, breathing: false)
            case .running: glow.show(nil, breathing: false)   // the ring says it; a glow is for what calls you
            case .done: glow.show(.systemGreen, breathing: false)
            case .failed:
                glow.show(.systemRed, breathing: false)
                shake()
            }
            tint()
        }
    }
    /// Changes the words with a fade, while the capsule keeps its place.
    func say(_ words: String) {
        guard words != title else { return }
        if window != nil { crossfade() }
        title = words
    }
    /// What stands after the words, in their colour: counts with their signs (↓3 ↑37 after Sync Changes).
    var counts: [(symbol: String, count: Int)] = [] {
        didSet {
            guard counts.map(\.count) != oldValue.map(\.count) || counts.map(\.symbol) != oldValue.map(\.symbol)
            else { return }
            if window != nil { crossfade() }
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    /// The accent fill (macOS 26's primary tint), for the panel's main action while it has something to do.
    var primary = false {
        didSet {
            if #available(macOS 26, *) { tintProminence = primary ? .primary : .automatic }
            tint()
        }
    }
    override var isEnabled: Bool {
        didSet {
            arrow.isEnabled = isEnabled
            tint()
        }
    }
    override static var cellClass: AnyClass? {
        get { SplitCell.self }
        set { _ = newValue }
    }

    convenience init(title: String, arrowTip: String) {
        self.init(frame: .zero)
        self.title = title
        bezelStyle = .push
        controlSize = .regular   // a rounded rectangle, as the Message field over it, because large is a capsule
        font = .ui(TextSize.body)   // the system's own font stays at its size whatever Text size says
        arrow.image = .symbol("chevron.down", arrowTip)
        arrow.toolTip = arrowTip
        arrow.symbolConfiguration = .chrome()
        divider.wantsLayer = true
        for part in [arrow, divider, ring] {
            part.translatesAutoresizingMaskIntoConstraints = false
            addSubview(part)
        }
        addSubview(glow)
        NSLayoutConstraint.activate([
            arrow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            arrow.centerYAnchor.constraint(equalTo: centerYAnchor),
            arrow.widthAnchor.constraint(equalToConstant: Self.arrowSize.width),
            arrow.heightAnchor.constraint(equalToConstant: Self.arrowSize.height),
            divider.trailingAnchor.constraint(equalTo: arrow.leadingAnchor, constant: -2),
            divider.centerYAnchor.constraint(equalTo: centerYAnchor),
            divider.widthAnchor.constraint(equalToConstant: Metrics.hairline),
            divider.heightAnchor.constraint(equalToConstant: Self.dividerHeight),
            ring.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Metrics.inset),
            ring.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        tint()
    }

    /// Colours the arrow white on the accent fill, as the title is, and in the label's colour where the capsule is
    /// grey (nothing to do, disabled, another window in front, or before macOS 26).
    private func tint() {
        var filled = false
        if #available(macOS 26, *) { filled = primary && isEnabled && window?.isKeyWindow == true }
        arrow.contentTintColor = filled ? .white : .labelColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            divider.layer?.backgroundColor = (filled ? NSColor.white.withAlphaComponent(0.35) : .separatorColor).cgColor
        }
    }

    /// The glow follows the capsule, not the frame around it.
    override func layout() {
        super.layout()
        glow.frame = alignmentRect(forFrame: frame).offsetBy(dx: -frame.origin.x, dy: -frame.origin.y)
        glow.radius = glow.frame.height / 2
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        tint()
    }
    /// The accent fill goes grey while another window is in front, and the arrow follows it.
    override func viewWillMove(toWindow window: NSWindow?) {
        super.viewWillMove(toWindow: window)
        keyWatch = window?.watchActive { [weak self] in self?.tint() }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        tint()
    }
}

/// Centres the title in the part left of the arrow, not across the whole capsule (where it leaned into the arrow), and
/// counts the arrow's room in the button's width. Words longer than that part end in "…" instead of running over the
/// capsule's edge and the arrow; the counts after them stay.
private final class SplitCell: NSButtonCell {
    static let reserve: CGFloat = 32   // the arrow (26), its gap and the hairline
    /// The button's counts, each a space after what stands before it.
    private func counts(_ color: NSColor) -> NSAttributedString {
        let text = NSMutableAttributedString()
        for (symbol, count) in (controlView as? SplitPushButton)?.counts ?? [] {
            text.append(NSAttributedString(string: " ", attributes: [.font: NSFont.ui(TextSize.body)]))
            text.append(.signed(symbol, count, size: TextSize.body, color: color))
        }
        return text
    }
    /// The counts take the colour the system gave the words (white on the accent fill, grey while switched off).
    override func drawTitle(_ title: NSAttributedString, withFrame frame: NSRect, in view: NSView) -> NSRect {
        let whole = NSMutableAttributedString(attributedString: title)
        let color = title.length > 0 ? title.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor : nil
        let tail = counts(color ?? .labelColor)
        whole.append(tail)
        // The frame is the words' own width: the counts get theirs, half on each side, so the whole stays centred.
        var room = frame.insetBy(dx: -tail.size().width / 2, dy: 0).offsetBy(dx: -Self.reserve / 2, dy: 0)
        let most = view.bounds.width - Self.reserve - 2 * Metrics.gap
        if whole.size().width > most {
            room = NSRect(x: Metrics.gap, y: frame.minY, width: most, height: frame.height)
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.lineBreakMode = tail.length > 0 ? .byTruncatingMiddle : .byTruncatingTail
            style.allowsDefaultTighteningForTruncation = true
            whole.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: whole.length))
        }
        return super.drawTitle(whole, withFrame: room, in: view)
    }
    override var cellSize: NSSize {
        var size = super.cellSize
        size.width += Self.reserve + counts(.labelColor).size().width
        return size
    }
}
