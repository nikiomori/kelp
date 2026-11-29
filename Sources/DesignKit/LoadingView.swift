import AppKit
import SwiftUI

/// What a panel, a tab or a window shows while what it lists is on its way: a small spinner and one secondary line
/// beside it (with a `detail` under them). It stands where `EmptyStateView` stands, lifted as it is, so one gives way
/// to the other without a jump. A list's loading view (`rows`) shows the shape of the rows to come instead, with a
/// light passing over them. It fades in and out, so the list it gives way to seems to come out of it.
@MainActor
public final class LoadingView: NSView {
    private let spinner = NSProgressIndicator.small()
    private let line = NSTextField(labelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let skeleton: SkeletonRows?
    /// What a wait shows stays up at least this long, so an answer right behind it doesn't make it blink. A test
    /// shortens it.
    nonisolated(unsafe) public static var held: TimeInterval = 0.4
    private var shownAt: Date?
    /// Counts the leaves while the view fades away. A show meanwhile keeps it, and only the last leave hides it.
    private var leaving: Int?
    private var leaves = 0
    /// The wait that `wait` started, which shows the view once it is slow.
    private var waiting: Task<Void, Never>?
    /// The longest a wait started by `wait` stays up.
    public static let longest: TimeInterval = 30
    /// How long `wait` says nothing: a second, by the latency rule. A test shortens it, so that its wait is due before
    /// a busy run's other tests take the main thread.
    nonisolated(unsafe) public static var patience: TimeInterval = 1
    /// True while the view is on screen and not on its way out.
    public var showing: Bool { !isHidden && leaving == nil }

    /// `rowHeight` is the list's own rows' (`Metrics.row` or `Metrics.rowTwoLine`), so the shapes give way to rows of
    /// their size and number.
    public init(rows: Bool = false, rowHeight: CGFloat = Metrics.rowTwoLine) {
        skeleton = rows ? SkeletonRows(rowHeight: rowHeight) : nil
        super.init(frame: .zero)
        if let skeleton {
            pin(skeleton)
            setAccessibilityElement(true)
            setAccessibilityRole(.progressIndicator)
            isHidden = true
            return
        }
        line.font = .ui(TextSize.body)
        line.textColor = .secondaryLabelColor
        detail.font = .ui(TextSize.caption)
        detail.textColor = .secondaryLabelColor
        detail.alignment = .center
        detail.preferredMaxLayoutWidth = 360
        let row = NSStackView(views: [spinner, line])
        row.spacing = Metrics.gap
        let stack = NSStackView(views: [row, detail])
        stack.orientation = .vertical
        stack.spacing = Metrics.gap
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let lifted = stack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -Metrics.emptyLift)
        lifted.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor), lifted,
            stack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: Metrics.inset)
        ])
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Shows the view with `text` (what it reads: "Reading the databases…") and, with `detail`, what it waits for. Nil
    /// hides it and stops the spinner.
    public func show(_ text: String?, detail: String? = nil) {
        line.stringValue = text ?? ""
        setAccessibilityLabel(text)
        self.detail.stringValue = detail ?? ""
        self.detail.isHidden = detail?.isEmpty ?? true
        if text == nil { waiting?.cancel() }
        guard (text != nil) != showing else { return }
        if text != nil { appear() } else { leave() }
    }

    /// Starts the wait for a first answer by the latency rule (`whileSlow`): `text` shows once the wait has lasted a
    /// second. `show(nil)` ends it, as the answer does.
    /// Limit: a local read that fails says nothing to its panel, so the wait gives itself up after `longest`. The
    /// daemon would have to push the failure for the panel to say it instead.
    public func wait(_ text: String) {
        waiting?.cancel()
        waiting = Task { [weak self] in
            // Cancelled when the answer comes.
            do { try await Task.sleep(for: .seconds(Self.patience)) } catch { return }
            self?.show(text)
            do { try await Task.sleep(for: .seconds(Self.longest)) } catch { return }
            self?.show(nil)
        }
    }

    /// Waits out the rest of `held` when the wait is on screen. Call it before showing the answer, which then doesn't
    /// come up under a wait that has only just appeared.
    public func settled() async {
        guard !isHidden, leaving == nil else { return }
        await DesignKit.held(since: shownAt)
    }

    /// Says the answer has come. A wait that never showed just ends, and it returns false: show the answer now. One on
    /// screen stays its moment (`settled`), then hides and calls `then`, which shows the answer; it returns true then.
    public func answered(then: @escaping @MainActor () -> Void) -> Bool {
        guard showing else {
            show(nil)
            return false
        }
        guard !settling else { return true }
        settling = true
        Task { [weak self] in
            await self?.settled()
            guard let self else { return }
            settling = false
            show(nil)
            then()
        }
        return true
    }
    private var settling = false

    /// Ends the wait and takes the view away, for a place that puts its answer where the wait stood. A wait on screen
    /// crossfades into what comes next (its own fade would be cut short); one that never showed changes nothing.
    public func dismiss() {
        waiting?.cancel()
        if showing { superview?.crossfade() }
        removeFromSuperview()
    }

    private func appear() {
        leaving = nil
        shownAt = .now
        spinner.startAnimation(nil)
        skeleton?.shimmer(true)
        fadeIn()
    }

    private func leave() {
        shownAt = nil
        leaves += 1
        let ticket = leaves
        let done: @MainActor () -> Void = { [weak self] in
            guard let self, leaving == ticket else { return }
            leaving = nil
            isHidden = true
            spinner.stopAnimation(nil)
            skeleton?.shimmer(false)
        }
        leaving = ticket
        guard !Motion.reduced, window != nil else { return done() }
        NSAnimationContext.runAnimationGroup(
            { ctx in
                ctx.duration = Motion.fast
                animator().alphaValue = 0
            }, completionHandler: { MainActor.assumeIsolated { done() } })   // AppKit ends the group on the main thread
    }

    /// Fills `area` under `top`, as an empty state does.
    public func place(in area: NSView, under top: NSView? = nil) { pin(in: area, under: top) }

    /// Clicks go through to what's under it.
    override public func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The rows a list will show, as shapes: a mark and a line per row, or two in a list of two-line rows (`rowHeight`,
/// grown with Text size), as many as fit, with a light passing over them every `Motion.breathe` (still under Reduce
/// Motion).
@MainActor
final class SkeletonRows: NSView {
    private let bars = CAShapeLayer()
    private let light = CAGradientLayer()
    private let lightMask = CAShapeLayer()
    // How long each row's lines are, as a share of the room they have, uneven as names are.
    private static let widths: [CGFloat] = [0.72, 0.55, 0.84, 0.63, 0.78, 0.5, 0.68, 0.6]
    /// The light's band, wholly left of the rows.
    private static let before: [NSNumber] = [-0.4, -0.2, 0]

    private let rowHeight: CGFloat

    init(rowHeight: CGFloat) {
        self.rowHeight = rowHeight
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(bars)
        light.mask = lightMask
        light.startPoint = CGPoint(x: 0, y: 0.5)
        light.endPoint = CGPoint(x: 1, y: 0.5)
        light.locations = Self.before   // so under Reduce Motion, where it's still, it stays off the rows
        layer?.addSublayer(light)
        followReduceMotion(#selector(motionChanged))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let path = CGMutablePath(), inset = Metrics.inset, room = bounds.width - 2 * inset
        let line = Metrics.gapWide, under = Metrics.gap   // the height of a name's line, and of its second line
        let mark = Metrics.iconSmall, row = TextSize.of(rowHeight)   // the rows they stand for grow too
        let twoLines = rowHeight >= Metrics.rowTwoLine
        var top: CGFloat = Metrics.gap
        for width in Self.widths where top + row <= bounds.height {
            let middle = top + row / 2
            path.addEllipse(in: CGRect(x: inset, y: middle - mark / 2, width: mark, height: mark))
            let x = inset + mark + Metrics.gapWide, text = max(0, room - mark - Metrics.gapWide)
            let first = CGRect(
                x: x, y: twoLines ? middle - line - Metrics.lineGap / 2 : middle - line / 2, width: text * width,
                height: line)
            let second = CGRect(x: x, y: middle + Metrics.lineGap, width: text * width * 0.6, height: under)
            for bar in twoLines ? [first, second] : [first] {
                path.addRoundedRect(in: bar, cornerWidth: bar.height / 2, cornerHeight: bar.height / 2)
            }
            top += row
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)   // otherwise plain sublayers would ease into their new shape
        bars.frame = bounds
        bars.path = path
        light.frame = bounds
        lightMask.frame = bounds
        lightMask.path = path
        CATransaction.commit()
        updateColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            bars.fillColor = NSColor.quaternaryLabelColor.cgColor
            let glint = NSColor.quaternaryLabelColor.cgColor, none = NSColor.clear.cgColor
            light.colors = [none, glint, none]
        }
    }

    private var shimmering = false
    /// Reduce Motion switched on or off while the rows show stops or starts the light.
    @objc private func motionChanged() { shimmer(shimmering) }

    /// The light passes over the rows while they show; nothing moves under Reduce Motion.
    func shimmer(_ on: Bool) {
        shimmering = on
        light.removeAnimation(forKey: "shimmer")
        guard on, !Motion.reduced else { return }
        // A band a third as wide as the rows, moving from wholly left of them to wholly right.
        let sweep = CABasicAnimation(keyPath: "locations")
        sweep.fromValue = Self.before
        sweep.toValue = [1, 1.2, 1.4]
        sweep.duration = Motion.breathe
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        sweep.repeatCount = .infinity
        sweep.beginTime = Motion.beat(Motion.breathe)   // so every list's light moves in step
        light.add(sweep, forKey: "shimmer")
    }
}

/// The same view for SwiftUI: the spinner and its line, as a form's row or, with `.frame(maxHeight: .infinity)`, in
/// the middle of a page.
public struct LoadingLine: View {
    private let text: String, size: CGFloat
    /// `size` is the text's role: body on a page, caption in a card.
    public init(_ text: String, size: CGFloat = TextSize.body) {
        self.text = text
        self.size = size
    }
    public var body: some View {
        HStack(spacing: Metrics.gap) {
            ProgressView().controlSize(size < TextSize.body ? .mini : .small)
            Text(text).font(.ui(size)).foregroundStyle(.secondary)
        }
    }
}

/// A page's first read in SwiftUI: `content` once it is `ready`, and until then nothing for a second, then
/// `LoadingLine` in the page's middle, as `LoadingView.wait` does (the latency rule: own work shows its wait only after
/// a second, so a quick read doesn't flicker). A line that came up stays `LoadingView.held` before the content
/// takes its place.
public struct LoadingPage<Content: View>: View {
    private let text: String, ready: Bool, content: Content
    /// When the line came up; nil while it hasn't (or the content shows).
    @State private var shown: Date?
    public init(_ text: String, until ready: Bool, @ViewBuilder content: () -> Content) {
        self.text = text
        self.ready = ready
        self.content = content()
    }
    public var body: some View {
        if ready, shown.map({ Date.now.timeIntervalSince($0) >= LoadingView.held }) ?? true {
            content.onAppear { shown = nil }
        } else {
            LoadingLine(text).opacity(shown == nil ? 0 : 1)
                .offset(y: -Metrics.emptyLift).frame(maxWidth: .infinity, maxHeight: .infinity)
                .task(id: ready) {
                    guard !ready else {   // the answer came while the line was up: it stays its moment
                        await held(since: shown)
                        guard !Task.isCancelled else { return }
                        withAnimation(.easeOut(duration: Motion.duration(Motion.appear))) { shown = nil }   // fades in
                        return
                    }
                    do { try await Task.sleep(for: .seconds(LoadingView.patience)) } catch { return }
                    withAnimation(Motion.reduced ? nil : .easeOut(duration: Motion.fast)) { shown = .now }
                }
        }
    }
}

extension NSView {
    /// Fills `area` under `top` (its bar), over whatever the area shows.
    func pin(in area: NSView, under top: NSView?) {
        translatesAutoresizingMaskIntoConstraints = false
        area.addSubview(self)
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: top?.bottomAnchor ?? area.topAnchor),
            bottomAnchor.constraint(equalTo: area.bottomAnchor),
            leadingAnchor.constraint(equalTo: area.leadingAnchor),
            trailingAnchor.constraint(equalTo: area.trailingAnchor)
        ])
    }
}

extension NSProgressIndicator {
    /// The system's small spinner, as the interface waits (the turning ring is an agent's mark for working).
    @MainActor public static func small() -> NSProgressIndicator {
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        return spinner
    }

    /// The system's mini spinner, for a wait inside a row: in its mark's slot (a step still being read), beside a
    /// heading or a switch. A page, a sheet or a button waits on the small one.
    @MainActor public static func mini() -> NSProgressIndicator {
        let spinner = small()
        spinner.controlSize = .mini
        return spinner
    }
}
