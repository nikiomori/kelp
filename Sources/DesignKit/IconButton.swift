import AppKit

/// A button that is an icon (and maybe a count): a 13 pt medium symbol in secondary grey on a 22 pt square. Under the
/// pointer the square fades to grey; pressed, it darkens; and a click dips it and springs it back (`PointerButton`).
/// This is the one icon button used in bars: a panel's header, a tab's toolbar, the sidebar. It keeps its size at any
/// Text size, as toolbar symbols do in Finder and Xcode: a symbol beside it (Pull's and Push's arrows) doesn't grow.
@MainActor
public final class IconButton: PointerButton {
    /// An icon button showing `image`, named `tip` (its tooltip), that calls `action`.
    public convenience init(_ image: NSImage?, tip: String, action: @escaping () -> Void) {
        self.init(image, tip: tip, target: nil, action: nil)
        onClick = action
    }

    public convenience init(_ image: NSImage?, tip: String, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        self.image = image
        imagePosition = .imageOnly
        toolTip = tip
        setAccessibilityLabel(tip)
        contentTintColor = .secondaryLabelColor
        symbolConfiguration = .chrome()
        font = .uiDigits(TextSize.caption, weight: .medium)
        self.target = target
        self.action = action
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    /// An icon alone sits in the middle of its square; with a count ("↑ 56") the icon leads it. When it led with no
    /// count, the "+" of a sidebar row stood 4 pt left of its hover square's centre.
    override public var title: String { didSet { imagePosition = title.isEmpty ? .imageOnly : .imageLeading } }
    /// VoiceOver says the tip, so a button that changes what it does (Reload → Stop) is heard by its new name.
    override public var toolTip: String? { didSet { setAccessibilityLabel(toolTip) } }

    /// The glyph's colour. In a window that isn't in front a grey one shows a step quieter (`NSColor.inactive`), as
    /// the system's toolbar does; nil, the title bar's label colour, too. It changes at once, with no fade.
    override public var contentTintColor: NSColor? {
        get { super.contentTintColor }
        set {
            tint = newValue
            showTint()
        }
    }
    private var tint: NSColor?
    private var activeWatch: ActiveWatch?
    private func showTint() {
        super.contentTintColor = window?.looksActive == false ? (tint ?? .labelColor).inactive : tint
    }
    override public func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        activeWatch = newWindow?.watchActive { [weak self] in self?.showTint() }
    }
    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        showTint()
    }

    /// Where an icon button stands, which names its symbol's size: a bar's (13), the window bar's (14, as the title
    /// bar's own toggles), or a row's (11).
    public enum Size: Sendable, CaseIterable {
        case bar, window, row
        public var point: CGFloat {
            switch self {
            case .bar: Metrics.iconPoint
            case .window: Metrics.segmentPoint
            case .row: Metrics.iconSmall
            }
        }
    }
    /// The symbol's size, by where the button stands. The square stays 22 pt.
    public var size = Size.bar { didSet { symbolConfiguration = .chrome(size.point) } }

    /// For a button that is a toggle (a loop, a view's option): true while it's on, which rests it on the chosen grey
    /// with its glyph in the label's colour, never the accent. VoiceOver hears a checkbox and its value. Nil, the
    /// default, is a plain button.
    public var isOn: Bool? {
        didSet {
            guard isOn != oldValue else { return }
            onPlate = isOn == true
            contentTintColor = .controlLabel(on: isOn == true)
            setAccessibilityRole(isOn == nil ? .button : .checkBox)
            setAccessibilityValue(isOn.map { $0 ? 1 : 0 })
            crossfade()
        }
    }

    /// True while the button is at work (Refresh while it reads). By the latency rule a spinner stands where the symbol
    /// was only once the work has taken a second (at once with `busyAtOnce`), and stays at least `LoadingView.held`;
    /// then the symbol comes back. Quick work changes nothing on screen.
    public var busy = false {
        didSet {
            guard busy != oldValue else { return }
            starting?.cancel()
            ending?.cancel()
            if busy {
                guard spinningSince == nil else { return }   // still up from just before: it stays
                if busyAtOnce { return spin(true) }
                starting = whileSlow { [weak self] in self?.spin(true) }
            } else if let since = spinningSince {
                ending = Task { [weak self] in
                    await held(since: since)
                    guard !Task.isCancelled else { return }
                    self?.spin(false)
                }
            }
        }
    }
    /// The spinner shows as soon as the button is busy: for a server's wait, which won't answer within the second, or
    /// for a caller that has waited the second already.
    public var busyAtOnce = false
    private var starting: Task<Void, Never>?, ending: Task<Void, Never>?
    /// When the spinner came up, while it shows.
    private(set) var spinningSince: Date?

    private func spin(_ on: Bool) {
        crossfade()
        if on {
            spinningSince = .now
            idle = image
            // A blank of the symbol's size keeps its place, so the button stays where its glyph lined up.
            image = idle.map { NSImage(size: $0.size) }
            spinner.isHidden = false
            spinner.startAnimation(nil)
        } else {
            spinningSince = nil
            image = idle
            spinner.stopAnimation(nil)
            spinner.isHidden = true
        }
    }
    private var idle: NSImage?
    private lazy var spinner: Spinner = {
        let spinner = Spinner.small()
        spinner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        return spinner
    }()

    /// One click target, with what stands in it: a state's mark on the icon's corner would take the click.
    override public func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override public var plateSize: NSSize {
        let size = super.plateSize
        return NSSize(
            width: max(Metrics.iconButton, size.width + (title.isEmpty ? 0 : Metrics.gap)), height: Metrics.iconButton)
    }
}
