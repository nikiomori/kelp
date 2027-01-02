import AppKit
import Core
import DesignKit
import SwiftUI

/// The window's split view. Its dividers aren't drawn, because the panels and the gap round the card are one surface,
/// and each divider can be dragged across that gap too, not only at the panel's edge.
@MainActor
@_spi(Window) public final class ShellSplit: NSSplitViewController {
    /// Runs once a dragged divider is let go.
    package var onDivider: () -> Void = {}

    package init() {
        super.init(nibName: nil, bundle: nil)
        let seamless = Seamless()
        seamless.onDivider = { [weak self] in self?.onDivider() }
        seamless.isVertical = true
        seamless.dividerStyle = .thin
        splitView = seamless
    }
    required init?(coder: NSCoder) { fatalError() }
    public override func splitView(
        _ split: NSSplitView, effectiveRect proposed: NSRect, forDrawnRect drawn: NSRect, ofDividerAt index: Int
    ) -> NSRect {
        var rect = super.splitView(split, effectiveRect: proposed, forDrawnRect: drawn, ofDividerAt: index)
        rect.size.width += Card.gap
        if index > 0 { rect.origin.x -= Card.gap }   // reaches into the gap, which is on the editor area's side
        return rect
    }
    /// Its dividers take no room either: the editor card's own gap is the room between it and a panel, as wide as at
    /// the window's edges (a 1 pt divider made it wider).
    private final class Seamless: NSSplitView {
        var onDivider: () -> Void = {}
        override var dividerColor: NSColor { .clear }
        override var dividerThickness: CGFloat { 0 }
        /// It follows the pointer in here until the divider is let go.
        override func mouseDown(with event: NSEvent) {
            super.mouseDown(with: event)
            onDivider()
        }
    }
}

/// The place that holds a hiding panel (auto-hide, focus mode). It keeps the panel while the panel is away and, when
/// the pointer reaches the window's edge, brings it in over the editor area with rounded corners and a shadow, as Arc's
/// sidebar does. The panel sits `inset` from the window's edges.
@MainActor
@_spi(Window) public final class Floater: NSView {
    private static let radius = Metrics.radiusXL
    package let inset: CGFloat
    /// What holds the panel, with the theme's colour (`tint`) under it.
    package let box = NSView()
    let tint = NSView()
    /// The material under `box`: the window's surface, as the panel has docked, so it is one panel docked or not. A
    /// theme with a colour of its own covers it with that colour (`tint`).
    private let material = NSVisualEffectView()
    private var widthC: NSLayoutConstraint?
    private var leading = true
    private var shown = false
    private var slides = 0
    /// Where the floater's width is kept between launches. The column it took the width from starts collapsed when the
    /// panel hides.
    package let autosave: String
    package var width: CGFloat {
        didSet {
            widthC?.constant = width
            UserDefaults.standard.set(Double(width), forKey: autosave)
        }
    }

    package init(width: CGFloat, inset: CGFloat, autosave: String) {
        let saved = UserDefaults.standard.double(forKey: autosave)
        self.width = saved > 0 ? saved : width
        self.autosave = autosave
        self.inset = inset
        super.init(frame: .zero)
        isHidden = true
        wantsLayer = true
        material.material = .sidebar
        material.blendingMode = .behindWindow
        material.state = .followsWindowActiveState
        material.wantsLayer = true
        material.layer?.borderWidth = Metrics.hairline
        box.wantsLayer = true
        for layered in [material, box] {
            layered.layer?.cornerRadius = Self.radius
            layered.layer?.cornerCurve = .continuous
            layered.layer?.masksToBounds = true
        }
        pin(material)
        pin(box)
        tint.wantsLayer = true
        box.pin(tint)
        show(WindowLook())
    }
    required init?(coder: NSCoder) { fatalError() }

    package func show(_ look: WindowLook) {
        tint.layer?.backgroundColor = look.surface?.cgColor
    }

    /// Attaches the floater to the window's leading or trailing edge, at full height. It is out of sight until it
    /// slides in.
    package func attach(leading: Bool) {
        guard let parent = superview else { return }
        self.leading = leading
        let pinned =
            leading
            ? leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: inset)
            : parent.trailingAnchor.constraint(equalTo: trailingAnchor, constant: inset)
        let sized = widthAnchor.constraint(equalToConstant: width)
        NSLayoutConstraint.activate([
            pinned, sized, topAnchor.constraint(equalTo: parent.topAnchor, constant: inset),
            bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -inset)
        ])
        widthC = sized
    }

    /// Slides the floater in or out. The view stands where it shows and only its layer travels, from past the window's
    /// edge and back, because when its constraint moved it, the window was laid out again for every frame of the way.
    /// It comes in on a spring (`Motion.slideIn`) and goes out in `Motion.fast`. `carrying` travel on it the same way
    /// (the traffic lights on the sidebar, as Arc's do), and are hidden with it.
    package func slide(in on: Bool, animated: Bool = true, carrying: [NSView] = []) {
        guard let layer, widthC != nil, on != shown else { return }
        shown = on
        slides += 1
        let turn = slides   // a slide cut short still ends later, so only the last one hides the panel
        let away = (leading ? -1 : 1) * (width + 2 * inset + 20)   // far enough that the shadow is out of sight too
        let key = "transform.translation.x"
        let now = isHidden ? away : layer.presentation()?.value(forKeyPath: key) as? CGFloat ?? (on ? away : 0)
        let views = [self] + carrying
        views.forEach { $0.layer?.removeAnimation(forKey: "slide") }
        guard animated, !Motion.reduced else {
            views.forEach { $0.isHidden = !on }
            return
        }
        // It comes in on a spring, a little past its place and back; it leaves speeding up.
        let move: CABasicAnimation = on ? Motion.slideIn(key) : CABasicAnimation(keyPath: key)
        move.fromValue = now
        move.toValue = on ? 0 : away
        if !on {   // the floater stays out of sight until it's hidden
            move.duration = Motion.fast
            move.timingFunction = CAMediaTimingFunction(name: .easeIn)
            move.fillMode = .forwards
            move.isRemovedOnCompletion = false
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {   // Core Animation runs the completion block on the main thread
                guard let self, !self.shown, turn == self.slides else { return }
                for view in views {
                    view.isHidden = true
                    view.layer?.removeAnimation(forKey: "slide")
                }
            }
        }
        for view in views {
            view.wantsLayer = true
            view.isHidden = false
            view.alphaValue = 1
            view.layer?.add(move, forKey: "slide")
        }
        CATransaction.commit()
    }
    /// Whether `view` is travelling with a floater now, so nothing else moves or fades it meanwhile.
    package static func carries(_ view: NSView) -> Bool { view.layer?.animation(forKey: "slide") != nil }

    public override var wantsUpdateLayer: Bool { true }
    public override func updateLayer() {
        material.layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.shadowColor = NSColor.shadowColor.cgColor
        layer?.shadowOpacity = 0.3
        layer?.shadowRadius = 14
        layer?.shadowOffset = .zero
    }
    public override func layout() {
        super.layout()
        layer?.shadowPath = CGPath(
            roundedRect: bounds, cornerWidth: Self.radius, cornerHeight: Self.radius, transform: nil)
    }
}

/// The editor area's card: what you work in, rounded, with a hairline round it, on the ground the panels and the window
/// bar share.
@MainActor
package final class Card: NSView {
    package static let gap: CGFloat = 8
    var look = WindowLook() { didSet { needsDisplay = true } }
    /// Without its edge and its corners, where what holds it has them (another card, a window of its own).
    package var isFlat = false { didSet { needsDisplay = true } }
    /// The desktop in dots under the editors, in a `halftone` theme.
    private var halftone: Halftone?
    /// Watches the window move, change screens and come back to the front, for the dots to line up with the desktop
    /// (and take a new picture). The observers are removed with the window or the view.
    private var observers: [NSObjectProtocol] = []
    override package init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
    }
    required package init?(coder: NSCoder) { fatalError() }
    isolated deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    override package var wantsUpdateLayer: Bool { true }
    override package func updateLayer() {
        layer?.backgroundColor = (look.card ?? .windowBackgroundColor).cgColor
        layer?.borderColor = (look.border ?? .separatorColor).cgColor
        layer?.borderWidth = isFlat ? 0 : look.borderWidth
        layer?.cornerRadius = isFlat ? 0 : look.radius
        showHalftone()
    }
    override package func layout() {
        super.layout()
        halftone?.place(in: self, base: look.card ?? .black)
    }
    override package func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard let window else { return }
        let names = [
            (NSWindow.didMoveNotification, window), (NSWindow.didChangeScreenNotification, window),
            (NSApplication.didBecomeActiveNotification, nil)
        ]
        observers = names.map { name, object in
            NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.needsLayout = true }   // queue: .main
            }
        }
    }

    /// Adds the dots under the editors when the theme has them, and takes them away when it hasn't.
    private func showHalftone() {
        guard look.ambient?.kind == .halftone else {
            halftone?.dots.removeFromSuperlayer()
            halftone?.shade.removeFromSuperlayer()
            halftone = nil
            return
        }
        if halftone == nil {
            let made = Halftone()
            layer?.insertSublayer(made.dots, at: 0)
            layer?.insertSublayer(made.shade, above: made.dots)
            halftone = made
        }
        needsLayout = true
    }
}

extension NSButton {
    /// An icon button for the title bar: the 22 pt square of every other bar's icon buttons (`IconButton`), greyed in
    /// under the pointer, with a 14 pt glyph in the label's colour.
    @_spi(Window) public static func titlebar(_ symbol: String, _ label: String, tip: String) -> IconButton {
        let button = IconButton(.symbol(symbol, label, size: Metrics.segmentPoint), tip: tip, target: nil, action: nil)
        button.size = .window
        button.contentTintColor = nil   // the title bar's glyphs aren't the quieter grey of a panel's
        if tip.isEmpty { button.setAccessibilityLabel(label) }   // until the bar gives it its tooltip
        return button
    }
}

extension NSView {
    /// Shows or hides a part of the bar in a fade, on the panel toggles' timing (`MainWindowController.fade`), instead
    /// of in one frame. One still fading out comes back from where its fade got to.
    func fade(in on: Bool) {
        if on {
            if isHidden || alphaValue < 1 { fadeIn(Motion.base) }
        } else if !isHidden, alphaValue > 0 {
            fadeOut { [weak self] in self?.alphaValue != 0 }
        }
    }
}

/// A strip at the window's edge that reports the pointer resting there (focus mode's way back to the panels). The
/// pointer stays `Motion.edgeRest` before it counts, so passing over the edge on the way elsewhere brings nothing.
@MainActor
@_spi(Window) public final class EdgeTrigger: NSView {
    package var onEnter: (() -> Void)?
    /// Whether something else at the edge has the pointer there (the agent's tab).
    package var isTaken: (NSPoint) -> Bool = { _ in false }
    private let rest = Debounce()
    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.chatGift])   // for a chat in the list
    }
    required init?(coder: NSCoder) { fatalError() }
    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(
                rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow], owner: self))
    }
    public override func mouseEntered(with event: NSEvent) {
        isFree = nil   // an exit isn't always told, as when the window loses the keys
        mouseMoved(with: event)
    }
    public override func mouseMoved(with event: NSEvent) {
        let taken = isTaken(event.locationInWindow)
        if taken { rest.cancel() } else if isFree != true { wait() }
        isFree = !taken
    }
    /// Whether the pointer is on the strip with nothing else there. nil: it isn't on it.
    private var isFree: Bool?
    public override func mouseExited(with event: NSEvent) {
        isFree = nil
        rest.cancel()
    }
    public override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        wait()
        return []
    }
    public override func draggingExited(_ sender: (any NSDraggingInfo)?) { rest.cancel() }
    private func wait() { rest.after(Motion.edgeRest) { [weak self] in self?.onEnter?() } }
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }   // clicks go to whatever is under it
}

extension WindowLook {
    /// Where the desktop shows through, the surface stays clear while the window is in the background too.
    var surfaceState: NSVisualEffectView.State {
        solid ? .inactive : seeThrough ? .active : .followsWindowActiveState
    }
}

/// The window's surface, in the sidebar's material. The panels and the gap round the editor area are this view.
/// Files and folders dropped where nothing else takes them (the empty workspace, the window bar, the inspector) are
/// handled as if dropped on the Dock icon.
@MainActor
@_spi(Window) public final class DropRoot: NSVisualEffectView {
    private let app: AppModel
    private let backdrop = Backdrop()
    package init(app: AppModel) {
        self.app = app
        super.init(frame: .zero)
        material = .sidebar
        blendingMode = .behindWindow
        state = .followsWindowActiveState
        pin(backdrop)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError() }
    package func show(_ look: WindowLook) {
        backdrop.show(look)
        state = look.surfaceState
    }
    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.fileURLs.isEmpty ? [] : .copy
    }
    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let files = sender.draggingPasteboard.fileURLs
        app.workbench.open(files: files)
        return !files.isEmpty
    }
}
