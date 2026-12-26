import AppKit

/// A borderless button that answers the pointer as Kelp's controls do. Under the pointer a grey fill fades in
/// (`fillHover`); held, it darkens (`fillSelected`) and dips at once, and let go it springs back. It is for chips,
/// badges, words and glyphs that act (the branch chip, "+12 −3", Fetch, a tab's ✕); an icon alone is `IconButton`,
/// which is one of these.
@MainActor
open class PointerButton: NSButton {
    private var hovering = false {
        didSet {
            guard hovering != oldValue else { return }
            showFill()
            onHover?(hovering)
        }
    }
    private var pressed = false {
        didSet {
            guard pressed != oldValue else { return }
            showFill()
            if pressed { pressDown() } else { pressUp() }
        }
    }
    /// Called when the pointer came onto the button (true) or left (false), for a badge that says more under the
    /// pointer.
    public var onHover: ((Bool) -> Void)?
    /// What a click does, in place of a target and action.
    public var onClick: (() -> Void)? {
        didSet {
            target = self
            action = #selector(runClick)
        }
    }
    /// The fill's corner radius; nil makes a capsule (half the height).
    public var radius: CGFloat? = Metrics.radiusSM { didSet { needsLayout = true } }
    /// Room left and right of the title or image, inside the fill.
    public var padding: CGFloat = 0 { didSet { invalidateIntrinsicContentSize() } }
    /// Whether a row or bar lines the button up by what it draws, not by its frame (`alignmentRectInsets`). The bars
    /// and the sidebar's row ends turn it on. Limit: off elsewhere, because a width given to the button by hand, or a
    /// capsule hugging it, would then grow past what was drawn for it.
    public var linesUpDrawn = false { didSet { if linesUpDrawn != oldValue { invalidateIntrinsicContentSize() } } }
    /// The fill the button rests on (nil for none); hover and press go a step past it. With one, the plate is what
    /// lines up (`alignmentRectInsets`).
    public var restFill: NSColor? {
        didSet {
            guard restFill != oldValue else { return }   // a row sets it at each update
            showFill()
            if (restFill == nil) != (oldValue == nil) { invalidateIntrinsicContentSize() }
        }
    }
    /// Makes the button a link, with no fill; under the pointer its words are underlined, as links are. A link is
    /// made with `PointerButton.link`.
    public var underlinesOnHover = false { didSet { showFill() } }
    /// What holding the button down for `Motion.hold` does in place of a click (Back lists its places). A click still
    /// clicks, and let go off the button, it does nothing.
    public var onHold: (() -> Void)?
    /// Whether a press waits for `holdTimer` to make it a hold.
    private var holding = false
    private(set) lazy var holdTimer = Debounce()

    /// For a quiet glyph that brightens under the pointer (the sidebar row's "+"): its tint at rest and under the
    /// pointer. Nil keeps `contentTintColor`.
    public var tints: (rest: NSColor, hover: NSColor)? { didSet { showFill() } }
    /// A button with no plate at all, as the sidebar's rows have none: under the pointer only its tint changes
    /// (`tints`), and held it dips.
    public var bare = false { didSet { showFill() } }
    /// Draws the words with a dotted line under them, in the button's tint: a grey word that does something on a
    /// click (a commit's hash, which copies). With `tints` and `bare` it brightens under the pointer, no plate.
    public var dotted = false { didSet { showFill() } }
    override public var title: String { didSet { if dotted { showFill() } } }

    override public init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        title = ""
        wantsLayer = true
        layer?.cornerCurve = .continuous
        trackPointer(.activeInActiveApp)
    }
    required public init?(coder: NSCoder) { fatalError() }

    /// A borderless button with `title` (or none) and `image` (or none), calling `action`.
    public convenience init(title: String = "", image: NSImage? = nil, action: @escaping () -> Void) {
        self.init(frame: .zero)
        self.title = title
        self.image = image
        imagePosition = image == nil ? .noImage : title.isEmpty ? .imageOnly : .imageLeading
        onClick = action
        // A class's own initializer doesn't run its observers, so onClick's didSet won't wire the target here.
        target = self
        self.action = #selector(runClick)
    }

    @objc private func runClick() { onClick?() }

    /// With `linesUpDrawn`, the frame is the plate the pointer greys in and the alignment rect is what shows at rest,
    /// so a row or a bar lines up what you see, as a label lines up by its words. A button on a plate shows the plate.
    /// One without shows its glyph or words alone, a few points inside the frame (a 22 pt square's symbol 4.5 pt), and
    /// lined up by the frame the marks at the end of a sidebar row ended 2–5 pt apart. Top and bottom are the frame's,
    /// because AppKit's own insets made the button taller than its constraints (a 22 pt square drew its hover fill
    /// 22 × 26).
    override open var alignmentRectInsets: NSEdgeInsets {
        let side = sides
        return NSEdgeInsets(top: 0, left: side.left, bottom: 0, right: side.right)
    }

    /// The size of the frame: what the button shows, with `padding` left and right of it.
    open var plateSize: NSSize {
        // The cell's size, which NSButton's own intrinsic size is less the alignment insets it asks for.
        let size = cell?.cellSize ?? .zero
        return NSSize(width: size.width + 2 * padding, height: size.height)
    }

    /// The alignment rect's size, so a frame sized by it is `plateSize`.
    override open var intrinsicContentSize: NSSize {
        let plate = plateSize, side = sides
        return NSSize(width: plate.width - side.left - side.right, height: plate.height)
    }

    /// How far the drawn glyph or words are inside the frame's left and right, measured at `plateSize`. None on a
    /// plate, or with nothing drawn.
    private var sides: (left: CGFloat, right: CGFloat) {
        guard linesUpDrawn, restFill == nil, let cell = cell as? NSButtonCell else { return (0, 0) }
        let plate = NSRect(origin: .zero, size: plateSize)
        var drawn = NSRect.null
        if imagePosition != .noImage, image != nil { drawn = cell.imageRect(forBounds: plate) }
        let words = imagePosition == .imageOnly ? 0 : attributedTitle.size().width
        if words > 0 {
            let room = cell.titleRect(forBounds: plate)
            let x =
                switch alignment {
                case .right: room.maxX - words
                case .left, .natural, .justified: room.minX
                default: room.midX - words / 2
                }
            drawn = drawn.union(NSRect(x: x, y: room.minY, width: words, height: max(1, room.height)))
        }
        guard !drawn.isNull, drawn.width > 0 else { return (0, 0) }
        return (max(0, drawn.minX), max(0, plate.width - drawn.maxX))
    }

    override open func layout() {
        super.layout()
        layer?.cornerRadius = radius ?? bounds.height / 2
    }

    override open func mouseEntered(with event: NSEvent) { hovering = true }
    override open func mouseExited(with event: NSEvent) { hovering = false }
    override open func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hovering = false
        pressed = false
    }
    /// Hidden, it hears no exit: it would come back grey under a pointer long gone.
    override open func viewDidHide() {
        super.viewDidHide()
        hovering = false
        pressed = false
    }
    override open var isEnabled: Bool { didSet { showFill() } }

    /// With `onHold`, the press is the button's own and not AppKit's loop, which would keep the click from waiting.
    override open func mouseDown(with event: NSEvent) {
        guard onHold != nil, isEnabled else { return super.mouseDown(with: event) }
        highlight(true)
        holding = true
        holdTimer.after(Motion.hold) { [weak self] in
            guard let self, holding else { return }
            holding = false
            onHold?()   // a menu it opens takes the mouse until it closes
            highlight(false)
        }
    }
    override open func mouseUp(with event: NSEvent) {
        guard onHold != nil else { return super.mouseUp(with: event) }
        guard holding else { return }   // held: the hold had it
        holding = false
        holdTimer.cancel()
        highlight(false)
        if bounds.contains(convert(event.locationInWindow, from: nil)) { _ = sendAction(action, to: target) }
    }

    /// AppKit says when the button is held down (and let go, or dragged off): it darkens and dips, and springs back.
    override open func highlight(_ flag: Bool) {
        super.highlight(flag)
        pressed = flag
    }

    override open func sendAction(_ action: Selector?, to target: Any?) -> Bool {
        if layer?.animation(forKey: "press") == nil { pressBounce() }   // a press with no hold: a key, VoiceOver
        defer { hovering = pointerInside }   // a menu it opened kept the exit from it
        return super.sendAction(action, to: target)
    }

    private func showFill() {
        guard !underlinesOnHover else {
            let words = NSMutableAttributedString(
                string: title,
                attributes: [.font: font ?? .ui(TextSize.body), .foregroundColor: contentTintColor ?? .emphasis])
            if hovering && isEnabled {
                words.addAttribute(
                    .underlineStyle, value: NSUnderlineStyle.single.rawValue,
                    range: NSRange(location: 0, length: words.length))
            }
            attributedTitle = words
            return
        }
        if let tints { contentTintColor = hovering || pressed ? tints.hover : tints.rest }
        if dotted {
            attributedTitle = NSAttributedString(
                string: title,
                attributes: [
                    .font: font ?? .ui(TextSize.body), .foregroundColor: contentTintColor ?? .labelColor,
                    .underlineStyle: NSUnderlineStyle.single.union(.patternDot).rawValue
                ])
        }
        guard !bare else { return fadeBackground(to: nil) }
        let rest = restFill ?? (onPlate ? .fillSelected : nil)
        fadeBackground(
            to: .controlFill(rest: rest, hovering: hovering, pressed: pressed, enabled: isEnabled), held: pressed)
    }
    /// Whether the button rests on the chosen grey, as one that's on does (`IconButton.isOn`). Unlike `restFill`, it
    /// doesn't change what lines up, so turning it on doesn't move the button.
    var onPlate = false { didSet { if onPlate != oldValue { showFill() } } }

    // With Full Keyboard Access, the ring follows the plate's corners, a capsule's too.
    override open var focusRingMaskBounds: NSRect { bounds }
    override open func drawFocusRingMask() { drawPlateFocusRingMask() }
    override open func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        showFill()
    }
}

extension PointerButton {
    /// A link (a port, the table a key points at): words in the accent colour (`emphasis`: the text colour under
    /// Graphite, whose grey read as a disabled label) with no plate, underlined under the pointer. Every link is drawn
    /// this way; SwiftUI's is `.buttonStyle(.kelpLink)`.
    public static func link(_ title: String, font: NSFont, action: @escaping () -> Void) -> PointerButton {
        let button = PointerButton(title: title, action: action)
        button.font = font
        button.underlinesOnHover = true
        return button
    }

    /// The small button that takes the place of a row's icon under the pointer: a chat's ✕, or the fold of a project,
    /// a group or a server. It is round, as on a tab, starts hidden, and its row gives it the slot's 16 pt.
    public static func slot(action: @escaping () -> Void) -> PointerButton {
        let button = PointerButton(title: "", action: action)
        button.imagePosition = .imageOnly
        button.radius = nil   // a round fill under the pointer, 16 pt like the slot
        button.contentTintColor = .secondaryLabelColor
        button.symbolConfiguration = .chrome(Metrics.iconTiny)
        button.isHidden = true
        return button
    }
}

/// A custom clickable view (a pill, a capsule, a row drawn by hand) that answers the pointer like `PointerButton`.
/// `showPointer(hovering:pressed:)` fades a grey fill by default (override it for a look of its own), and a click, down
/// and up inside, springs the view and calls `clicked()` (`onClick`), as a button fires on mouse-up.
@MainActor
open class PointerControl: NSControl {
    private var area: NSTrackingArea?
    public private(set) var hovering = false { didSet { if hovering != oldValue { refreshPointer() } } }
    public private(set) var pressed = false {
        didSet {
            guard pressed != oldValue else { return }
            refreshPointer()
            if pressed { pressDown() } else { pressUp() }
        }
    }
    /// The fill the control rests on (nil for none); hover and press go a step past it.
    public var restFill: NSColor? { didSet { refreshPointer() } }

    override public init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        area = trackPointer(.activeInActiveApp)
    }
    required public init?(coder: NSCoder) { fatalError() }

    /// What a click does, unless `clicked()` is overridden.
    public var onClick: (() -> Void)?
    /// Called when the pointer comes onto the control or leaves it.
    public var onHover: ((Bool) -> Void)?
    /// Set for a control that answers the pointer even while Kelp is behind other apps (the Dock strip's).
    public var tracksAlways = false {
        didSet {
            if let area { removeTrackingArea(area) }
            area = trackPointer(tracksAlways ? .activeAlways : .activeInActiveApp)
        }
    }

    /// What a click does: by default, it calls `onClick`.
    open func clicked() { onClick?() }

    /// How the control shows the pointer: by default, a fill that fades, none while it's disabled.
    open func showPointer(hovering: Bool, pressed: Bool) {
        fadeBackground(
            to: .controlFill(rest: restFill, hovering: hovering, pressed: pressed, enabled: isEnabled), held: pressed)
    }
    public func refreshPointer() { showPointer(hovering: hovering, pressed: pressed) }

    override open func mouseEntered(with event: NSEvent) {
        hovering = true
        onHover?(true)
    }
    override open func mouseExited(with event: NSEvent) {
        hovering = false
        onHover?(false)
    }
    override open func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hovering = false
        letGo()
    }
    /// Hidden, it hears no exit: it would come back grey under a pointer long gone.
    override open func viewDidHide() {
        super.viewDidHide()
        hovering = false
        letGo()
    }
    /// Ends a press without a click: the control is dragged somewhere now.
    public func letGo() { (holding, pressed) = (false, false) }
    override open var isEnabled: Bool { didSet { refreshPointer() } }
    override open func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshPointer()
    }
    override open var mouseDownCanMoveWindow: Bool { false }

    /// When held, the control darkens and dips; let go inside, it springs back and acts; dragged off, it lightens and
    /// springs back, and let go there nothing happens.
    override open func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        holding = true
        pressed = true
    }
    override open func mouseDragged(with event: NSEvent) {
        if holding { pressed = bounds.contains(convert(event.locationInWindow, from: nil)) }
    }
    override open func mouseUp(with event: NSEvent) {
        guard holding else { return }
        holding = false
        pressed = false
        if bounds.contains(convert(event.locationInWindow, from: nil)) { clicked() }
    }
    /// The pointer went down on the control and hasn't come up yet, on it or off it.
    private var holding = false

    override open func accessibilityPerformPress() -> Bool {
        clicked()
        return true
    }

    // With Full Keyboard Access, Tab reaches the control, its ring follows its corners, and Space or Return presses it.
    override open var acceptsFirstResponder: Bool { isEnabled && NSApp.isFullKeyboardAccessEnabled }
    override open var focusRingMaskBounds: NSRect { bounds }
    override open func drawFocusRingMask() { drawPlateFocusRingMask() }
    override open func keyDown(with event: NSEvent) {
        guard isEnabled, event.modifierFlags.isDisjoint(with: [.command, .option, .control]),
            [" ", "\r", "\u{3}"].contains(event.charactersIgnoringModifiers)
        else { return super.keyDown(with: event) }
        pressBounce()
        clicked()
    }
}

extension NSView {
    /// Whether the pointer is over the view now, for a hover that a menu or a hide kept the exit from.
    public var pointerInside: Bool {
        guard let window, !isHiddenOrHasHiddenAncestor else { return false }
        return bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    /// Calls `recheck` each time the enclosing scroll view scrolls, for a hover that a scroll under a still pointer
    /// kept the exit from; nil outside a scroll view. The caller removes the observer it gets.
    public func watchScroll(_ recheck: @escaping @MainActor () -> Void) -> NSObjectProtocol? {
        guard let clip = enclosingScrollView?.contentView else { return nil }
        return NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: clip, queue: .main
        ) { _ in
            MainActor.assumeIsolated { recheck() }   // queue: .main
        }
    }
}

extension NSColor {
    /// The fills a control on `rest` shows under the pointer and held: a step past it, so a pill already grey darkens
    /// under the pointer instead of staying as it was, and one on the chosen grey (an option that's on) goes to
    /// `fillPressed`. A main button on the accent darkens it.
    static func pointerFills(past rest: NSColor?) -> (hover: NSColor, press: NSColor) {
        if rest == nil || rest === NSColor.fillRest { return (.fillHover, .fillSelected) }
        if rest === NSColor.fillSelected { return (.fillPressed, .fillPressed) }
        if rest === NSColor.themeAccent { return (.accentHover, .accentPressed) }
        return (.fillSelected, .fillSelected)
    }
}
