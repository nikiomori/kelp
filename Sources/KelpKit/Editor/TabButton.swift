import AppKit
import Core
import DesignKit

/// One tab in a strip. It is an NSControl, not a plain view, because under a transparent title bar the window server
/// moves the window on a drag over anything but controls, whatever `mouseDownCanMoveWindow` says, so a dragged tab
/// would take the window with it.
@MainActor
final class TabButton: NSControl, NSDraggingSource {
    weak var strip: TabStrip?
    private(set) var item: TabStrip.Item?
    private(set) var selected = false
    var groupFocused = false { didSet { if groupFocused != oldValue { updateLook() } } }
    var stripDimmed = false { didSet { if stripDimmed != oldValue { updateLook() } } }
    /// The row of the tab's parts, which fades in a dimmed strip, the line under the title with it.
    weak var content: NSView?
    /// The tab's icon, with the state that wants you in its corner, as the agent's row in the sidebar has it.
    private let face = AgentFace()
    let title = TabTitle(labelWithString: "")
    private let close = PointerButton(frame: .zero), editedDot = NSImageView()
    /// The close button's tooltip. The strip sets it, with Close Tab's key as it stands.
    var closeTip: String? {
        get { close.toolTip }
        set { close.toolTip = newValue }
    }
    private var mark: StatusMark { face.mark }
    /// The line under the title: solid on the tab you type in, dotted under another pane's front tab, as the sidebar
    /// draws under that chat's name.
    let line = CAShapeLayer()
    var lineShown: Line = .none
    enum Line { case none, solid, dotted }
    private let meter = ContextMeter()
    /// How full the context is, shown next to the pie once the pie is red. Before that the pie and its tooltip say
    /// it, and the strip stays quiet.
    private let full = NSTextField(labelWithString: "")
    /// What runs beside the tab's agent, whatever it's doing (a dev server), with the names in the tooltip.
    private let chip = Chip()
    /// The item's mark after the title (`TabStrip.Item.trailing`).
    private let trailing = NSImageView()
    /// The speaker of a web page that makes sound or is muted. A click mutes the tab, or unmutes it.
    let speaker = PointerButton(frame: .zero)
    let workMark = PointerButton(frame: .zero)   // the item's `mark` (TabButton+Mark)
    /// Where a file dragged over the tab lands: the tab, in the drop's look. Made once a file comes.
    lazy var dropHint = DropHint()
    private(set) var hover = false {
        didSet {
            if hover != oldValue {
                slot.crossfade()   // the close button takes the icon's place in a fade, as a row's "+" comes in
                strip?.onPoint?(hover ? item?.id : nil)   // the light may move to its chat
            }
            updateLook()
        }
    }
    private let slot = NSView()
    private var shownSlot: Bool?
    private let row = NSStackView()
    /// The title keeps about twelve letters however many tabs there are (six when compact); the tabs that don't fit
    /// scroll and are in the ▾ menu.
    private lazy var titleMin = title.widthAnchor.constraint(greaterThanOrEqualToConstant: 0)
    private lazy var tall = heightAnchor.constraint(equalToConstant: TabButton.height(compact: false))
    /// Settings › Appearance › Tab height: Compact. Set again after the text size changed, it sizes the tab for it.
    var low = false { didSet { tall.constant = TabButton.height(compact: low) } }
    /// A tab is 28 pt high, or 24 compact, for normal text, and grows with the text size.
    static func height(compact: Bool) -> CGFloat { TextSize.of(compact ? 24 : 28) }
    // Their widths are set in `applyWidth`, for the strip's width setting.
    private lazy var widest = widthAnchor.constraint(lessThanOrEqualToConstant: 0)
    private lazy var narrowest = widthAnchor.constraint(greaterThanOrEqualToConstant: 0)
    private lazy var comfortable = widthAnchor.constraint(greaterThanOrEqualToConstant: 0)
    /// Settings › Appearance › Tab width, compact: tabs of 60–160 pt with tighter insets that keep six letters; the
    /// marks and meter stay.
    var compact = false {
        didSet {
            guard compact != oldValue else { return }
            applyWidth()
            updateLook()
        }
    }

    /// Like Safari and Xcode, the close button takes the icon's place on hover. Like the sidebar's rows, the tab has no
    /// plate: its title's colour says its state and a line under it says where you are.
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Metrics.radiusSM
        face.logo.symbolConfiguration = .chrome(Metrics.iconSmall)
        face.logo.imageScaling = .scaleProportionallyDown
        title.font = .ui(TextSize.row)
        title.lineBreakMode = .byTruncatingTail
        title.onWords = { [weak self] in
            self?.placeLine()
            self?.title.refitShimmer()
        }
        close.image = .symbol("xmark", String(localized: "Close Tab"))
        close.toolTip = String(localized: "Close Tab")
        close.isBordered = false
        close.symbolConfiguration = .chrome(Metrics.iconTiny)
        close.wantsLayer = true
        close.contentTintColor = .secondaryLabelColor
        close.imagePosition = .imageOnly
        close.radius = nil   // a round 16 pt fill (the slot's size) under the pointer
        close.target = self
        close.action = #selector(closeClicked)
        // Unsaved changes: a dot where the close button goes (as in TextEdit's tabs); hovering shows the close button.
        editedDot.image = .symbol("circle.fill", String(localized: "Edited"))
        editedDot.symbolConfiguration = .chrome(Metrics.iconTiny)
        editedDot.contentTintColor = .labelColor
        // One slot at the start shows the tab's icon with a state in its corner, or the edited dot, and on hover the
        // close button.
        NSLayoutConstraint.activate([
            face.widthAnchor.constraint(equalToConstant: AgentFace.side),
            face.heightAnchor.constraint(equalToConstant: AgentFace.side)
        ])
        for part in [face, close, editedDot] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            slot.addSubview(part)
            NSLayoutConstraint.activate([
                part.centerXAnchor.constraint(equalTo: slot.centerXAnchor),
                part.centerYAnchor.constraint(equalTo: slot.centerYAnchor)
            ])
        }
        NSLayoutConstraint.activate([
            close.widthAnchor.constraint(equalToConstant: Metrics.iconSlot),
            close.heightAnchor.constraint(equalToConstant: Metrics.iconSlot)
        ])
        full.font = .uiDigits(TextSize.micro, weight: .medium)
        trailing.symbolConfiguration = .chrome(Metrics.iconSmall)   // as big as the tab's icon, to be seen
        trailing.setAccessibilityElement(false)
        prepareSpeaker()
        prepareMark()
        for part in [slot, title, workMark, trailing, speaker, chip, meter, full] as [NSView] {
            row.addArrangedSubview(part)
        }
        applyWidth()
        pin(row)
        content = row
        row.wantsLayer = true
        line.fillColor = nil
        line.lineWidth = SidebarCell.underlineWidth
        row.layer?.addSublayer(line)
        registerForDraggedTypes([.fileURL])   // a file held over the tab brings it forward (TabStrip+Drops)
        NSLayoutConstraint.activate([
            tall, widest, narrowest,
            slot.widthAnchor.constraint(equalToConstant: Metrics.iconSlot),
            slot.heightAnchor.constraint(equalToConstant: Metrics.iconSlot)
        ])
        // The title's priority is below the strip's `fit` (245), so a squeezed tab truncates its title with "…" (the
        // row never clips it). The comfortable width sits lower still, so a short title gives up its spare room before
        // a long one loses letters.
        title.setContentCompressionResistancePriority(.init(240), for: .horizontal)
        comfortable.priority = .init(239)
        comfortable.isActive = true
        titleMin.priority = .init(999)   // over `fit`, so a tab at its minimum widens the strip, which scrolls
        titleMin.isActive = true
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
        // VoiceOver hears a tab like NSTabView's (radio button, tab subrole). The close button only exists on hover, so
        // it is an action.
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        setAccessibilitySubrole(.init(rawValue: "AXTabButton"))   // kAXTabButtonSubrole
        title.setAccessibilityElement(false)
        face.setAccessibilityElement(false)
        showActions()
    }
    required init?(coder: NSCoder) { fatalError() }

    private static let muted = NSImage.symbol("bell.slash", String(localized: "Notifications muted"))

    /// Shows item `it`, and returns true when the tab's width may have changed (then the strip measures again).
    @discardableResult func set(_ it: TabStrip.Item, selected: Bool, groupFocused: Bool) -> Bool {
        let before = sizeKey
        item = it
        self.selected = selected
        self.groupFocused = groupFocused
        title.lineBreakMode = it.folder != nil ? .byTruncatingMiddle : .byTruncatingTail
        if it.card != nil, it.folder == nil {   // a chat's title, a sentence: squeezed, it keeps whole words
            title.showWords(it.title)
        } else {
            title.showWords(nil)
            title.stringValue = it.title + (it.folder.map { " — " + $0 } ?? "")
        }
        face.image = it.icon
        mark.status = corner
        mark.unread = true
        mark.progress = it.badge?.progress
        mark.waitsForCommand = it.badge?.waitsFor ?? false
        mark.guessed = it.badge?.guessed ?? false
        mark.limited = it.badge?.limited ?? false
        mark.compacting = it.badge?.compacting ?? false
        face.cut()
        meter.usage = it.badge?.meter
        let level = ContextMeter.level(it.badge?.meter)
        full.isHidden = level < 3
        full.stringValue = it.badge?.meter.map { "\(Int(Double($0.used) / Double(max($0.window, 1)) * 100))%" } ?? ""
        full.textColor = .textRed
        let after = it.muted ? Self.muted : it.trailing
        trailing.image = after
        trailing.isHidden = after == nil
        // The user's own is blue whatever the accent (Graphite is grey); a muted agent's bell grey, as on its row.
        trailing.contentTintColor = it.muted ? .secondaryLabelColor : .systemBlue
        showMark(it.mark)
        row.setCustomSpacing(it.mark == nil ? NSStackView.useDefaultSpacing : Metrics.lineGap, after: title)
        showSpeaker(it.sound)
        chip.isHidden = (it.badge?.background ?? 0) == 0
        chip.show("terminal", count: it.badge?.background ?? 0)
        chip.toolTip = it.card == nil ? it.badge?.backgroundTip : nil   // the card lists them
        chip.setAccessibilityLabel(it.badge?.backgroundTip)
        toolTip = it.card == nil ? it.toolTip ?? it.title : nil   // not both at once
        // VoiceOver hears the agent's state too ("Claude Code, Needs your input"), because on screen the state replaces
        // the icon, and that a file has unsaved changes ("notes.md, Edited"), which on screen is only a dot.
        let said = [
            it.title, it.mark?.tip, after?.accessibilityDescription, it.sound?.icon?.accessibilityDescription,
            it.badge?.status?.words,
            it.edited ? String(localized: "Edited") : nil
        ]
        setAccessibilityLabel(said.compactMap { $0 }.joined(separator: ", "))
        setAccessibilityValue(selected)
        updateLook()
        return sizeKey != before
    }

    /// What the tab's width comes from: its title and weight, and which of chip, meter and percentage show.
    private var sizeKey: SizeKey {
        SizeKey(
            title: title.whole ?? title.stringValue, font: title.font,
            chip: chip.isHidden ? 0 : item?.badge?.background ?? 0,
            meter: meter.isHidden, full: full.isHidden ? "" : full.stringValue, trailing: !trailing.isHidden,
            speaker: !speaker.isHidden, work: workMark.isHidden ? 0 : workMark.fittingSize.width)
    }
    private struct SizeKey: Equatable {
        let title: String, font: NSFont?, chip: Int, meter: Bool, full: String, trailing: Bool, speaker: Bool,
            work: CGFloat
    }

    /// The state the icon's corner shows, as the sidebar's row has it (`SidebarCell.corner`): asking, failed, or
    /// finished and not looked at. Working is the title's shimmer, and paused its grey.
    private var corner: AgentStatus? {
        guard let status = item?.badge?.status else { return nil }
        return status == .waiting || status == .error || (status == .done && item?.badge?.unread == true) ? status : nil
    }

    /// Whether the tab has something for you, so it stays bright when its pane fades.
    private var news: Bool { corner != nil }

    /// The title's colour when the agent asks, or failed and wasn't looked at. The pane glows at its edge too
    /// (GroupView's ring), so the pane that calls for you stands out across the window.
    private var callText: NSColor? {
        switch item?.badge?.status {
        case .waiting?: .textOrange
        case .error? where item?.badge?.unread == true: .textRed
        default: nil
        }
    }

    func updateLook() {
        let edited = item?.edited == true
        // The icon and the edited dot take each other's place in a fade, as the close button does.
        if let was = shownSlot, was != edited, window != nil { slot.crossfade() }
        shownSlot = edited
        close.isHidden = !hover
        editedDot.isHidden = hover || !edited
        face.isHidden = hover || edited
        let call = callText, status = item?.badge?.status
        // In a window that isn't in front the greys go a step quieter, as the system's toolbar does; the state's
        // colours (the call, the mark) stay.
        let front = window?.looksActive ?? true
        let quiet = { (grey: NSColor) in front ? grey : grey.inactive }
        let working = status == .working && call == nil
        // The title is in the ink its chat's name has in the sidebar, chosen or not: the line under it says where
        // you are.
        let dim = Self.dimTitle(
            paused: status == .paused, working: working, selected: selected, outOfLight: outOfLight, hover: hover)
        let ink = call ?? quiet(dim ? shade(.dim) : .labelColor)
        let color = working ? title.lit(ink) : ink   // a step brighter, for the light that crosses it
        title.textColor = color
        // A tab finished and not looked at is marked by the weight of its title alone, as unread mail is.
        title.font = .ui(TextSize.row, weight: doneUnread ? .semibold : .regular)
        title.fitWords(animated: false)
        if let item, item.folder != nil, let font = title.font {   // the folder after the name, dimmed
            title.attributedStringValue = item.shownTitle(font: font, color: color, dim: quiet(.secondaryLabelColor))
        }
        title.shimmer(working)
        titleMin.constant = Self.minTitle(
            title.whole ?? title.stringValue, font: TabTitle.widest, letters: compact ? 6 : 12)
        // A run's tab has its icon in the run's colour (from the Run menu), since the tab has no capsule to light.
        face.logo.contentTintColor = item?.run ?? quiet(selected || lit ? .labelColor : .secondaryLabelColor)
        speaker.contentTintColor = quiet(selected && item?.sound == .playing ? .labelColor : .secondaryLabelColor)
        face.alphaValue = status == .paused ? SidebarCell.pausedLogo : 1
        showGlow()   // else no plate, under the pointer either: the title brightens
        // What calls for you, is lit or works stays bright when its pane fades.
        fadeContent(to: stripDimmed && !hover && !news && !lit && !working && item?.glow == nil ? Metrics.tabDim : 1)
        showLine(selected ? (groupFocused ? .solid : .dotted) : .none)
    }

    private func fadeContent(to alpha: CGFloat) {
        guard let content, content.alphaValue != alpha else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.duration(Motion.fast)
            content.animator().alphaValue = alpha
        }
    }

    private var doneUnread: Bool { item?.badge?.status == .done && item?.badge?.unread == true }

    private func applyWidth() {
        widest.constant = compact ? 160 : 300
        narrowest.constant = compact ? 60 : 76
        comfortable.constant = compact ? 60 : 110
        row.spacing = compact ? 4 : 6
        row.edgeInsets = NSEdgeInsets(top: 0, left: compact ? 6 : 8, bottom: 0, right: compact ? 8 : 10)
    }

    /// How narrow the tab gets at the regular width. Automatic turns the strip compact once tabs this narrow no longer
    /// fit.
    var regularMinimum: CGFloat {
        let others = [workMark, speaker, chip, meter, full].filter { !$0.isHidden }.reduce(0) {
            $0 + $1.fittingSize.width + 6
        }
        let text = Self.minTitle(title.whole ?? title.stringValue, font: TabTitle.widest, letters: 12)
        return max(76, 8 + 16 + 6 + text + others + 10)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateLook()
    }
    /// The tab follows its window to the front and behind (`updateLook`) at once, the plate too: a state, not a motion.
    private func followWindow() {
        updateLook()
        layer?.removeAnimation(forKey: "backgroundColor")   // `fadeBackground`'s
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        activeWatch = newWindow?.watchActive { [weak self] in self?.followWindow() }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        followWindow()
    }
    private var activeWatch: ActiveWatch?
    /// The whole tab takes the click, label and icon included: in the title bar they would move the window instead.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return [close, speaker, workMark].contains { hit.isDescendant(of: $0) } ? hit : self
    }
    override var mouseDownCanMoveWindow: Bool { false }
    /// A capsule on macOS 26+, like the system's own controls there (search fields, buttons, Safari's tabs).
    override func layout() {
        super.layout()
        if #available(macOS 26, *) { layer?.cornerRadius = bounds.height / 2 }
        placeLine()
        placeGlow()
        title.refitShimmer()   // the light was laid over the title's old size
    }
    override func mouseEntered(with event: NSEvent) {
        // A peeking sidebar or inspector lies over the tabs in the same window, and the tab's tracking area still
        // fires. The tab's card would then hang off that panel's row, and its Continue would type into this tab's
        // agent.
        guard window?.contentView?.hitTest(event.locationInWindow)?.isDescendant(of: self) == true else { return }
        hover = true
        if let key = item?.card { strip?.hoverCard?.hover(key, rect: bounds, in: self) }
    }
    override func mouseExited(with event: NSEvent) {
        hover = false
        if item?.card != nil { strip?.hoverCard?.hover(nil, rect: .zero, in: self) }
    }
    /// Updates the hover after the tab moved under, or out from under, a pointer that stayed still, because AppKit only
    /// notices when the pointer next moves.
    func followPointer() {
        guard window != nil else { return }
        hover = pointerInside
    }
    // Held, a tab dips as every control does; let go, it springs back. A drag lifts it first (`mouseDragged`).
    override func mouseDown(with event: NSEvent) {
        strip?.hoverCard?.close()
        pressDown()
        if let id = item?.id { strip?.onSelect?(id) }
    }
    override func mouseUp(with event: NSEvent) { pressUp() }
    override func accessibilityPerformPress() -> Bool {
        if let id = item?.id { strip?.onSelect?(id) }
        return true
    }
    override func otherMouseUp(with event: NSEvent) { closeTapped() }
    override func menu(for event: NSEvent) -> NSMenu? {
        strip?.hoverCard?.close()
        return item.flatMap { strip?.onMenu?($0.id) }
    }
    @objc func closeTapped() { if let id = item?.id { strip?.onClose?(id) } }
    /// A click on ✕ closes the tab; with ⌥ held it closes the pane's other tabs instead, as in Safari.
    @objc private func closeClicked() { clickClose(with: NSApp.currentEvent?.modifierFlags ?? []) }
    func clickClose(with flags: NSEvent.ModifierFlags) {
        guard flags.contains(.option), let id = item?.id else { return closeTapped() }
        strip?.onCloseOthers?(id)
    }

    override func mouseDragged(with event: NSEvent) {
        pressUp()   // the session that follows takes the mouse-up
        guard let id = item?.id else { return }
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(id, forType: .kelpTab)
        let dragItem = NSDraggingItem(pasteboardWriter: pasteboardItem)
        dragItem.setDraggingFrame(bounds, contents: snapshot())
        beginDraggingSession(with: [dragItem], event: event, source: self)
    }
    nonisolated func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
        -> NSDragOperation
    { .move }
}
