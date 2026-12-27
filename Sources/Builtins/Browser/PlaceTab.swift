// The rows of the browser's list: a tab, as a line or a tile. A folder's: PlaceFolder.swift.
import AppKit
import DesignKit
import KelpKit

extension PlaceTabs.Page {
    /// What it's called in the list: the user's name for it, or its page's without the site's.
    var called: String {
        let site = SiteIcons.site(address)
        if let name { return name }
        return title.isEmpty ? site ?? String(localized: "New Tab") : BrowserHistory.name(title, on: site) ?? title
    }
}

/// A row that can be dragged. It is a control, so a drag on it moves the row and not the window.
@MainActor
class PlaceRow: PointerControl {
    var onDrag: ((NSEvent, _ ended: Bool) -> Void)?
    var items: () -> NSMenu? = { nil }
    /// Where it is held, in the window.
    private(set) var pressedAt: NSPoint?
    private var dragging = false

    var onClose: () -> Void = {}
    /// What its button does, which is there under the pointer: "−" lets go of what is open, "✕" closes the row itself.
    var ending: BrowserPlace.Ending? {
        didSet {
            close.image = .symbol(ending == .sleep ? "minus" : "xmark", size: Metrics.iconTiny)
            needsLayout = true
        }
    }
    let close = IconButton(nil, tip: "", target: nil, action: nil)
    /// Set while the row's name is typed over.
    fileprivate(set) var naming: NameEditor?
    /// `done` gets nil when the name stays: what it's called may have changed since.
    func edit(_ label: NSTextField, _ done: @escaping (String?) -> Void) {
        guard naming == nil else { return }
        naming = NameEditor(label) { [weak self] name in
            self?.naming = nil
            done(name)
        }
    }
    /// Whether the last click on any row's button put its page to sleep: that row can go, and another stand there.
    private static var slept = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        close.onClick = { [weak self] in self?.end(NSApp.currentEvent) }
        onHover = { [weak self] _ in self?.needsLayout = true }
        addSubview(close)
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    /// The second click of a double one doesn't close what the first put to sleep.
    func end(_ event: NSEvent?) {
        let again = event.map { [.leftMouseUp, .otherMouseUp].contains($0.type) && $0.clickCount > 1 } == true
        if again, Self.slept { return }
        Self.slept = ending == .sleep
        if ending != nil { onClose() }
    }
    /// Puts the button at the row's end, and returns where what stands before it ends.
    func layClose() -> CGFloat {
        let slot = Metrics.iconSlot, end = bounds.width - Metrics.gap
        close.isHidden = ending == nil || !hovering
        close.frame = NSRect(x: end - slot, y: (bounds.height - slot) / 2, width: slot, height: slot)
        return close.isHidden ? end : end - slot - Metrics.iconGap
    }
    override func otherMouseUp(with event: NSEvent) {
        if event.buttonNumber == 2 { end(event) } else { super.otherMouseUp(with: event) }
    }

    /// The row takes the mouse itself, but on its buttons. The window sends a whole drag to what it began on, and when
    /// that's hidden (a tile has no name, a page that loads no icon) nothing hears where it ends.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if let name = naming?.hit(point, in: self) { return name }
        let hit = super.hitTest(point)
        return hit == nil || hit is NSButton ? hit : self
    }

    override func mouseDown(with event: NSEvent) {
        (pressedAt, dragging) = (event.locationInWindow, false)   // a chat takes a drag without a mouse-up here
        super.mouseDown(with: event)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let from = pressedAt, let onDrag else { return super.mouseDragged(with: event) }
        let now = event.locationInWindow
        if !dragging {
            guard hypot(now.x - from.x, now.y - from.y) >= Metrics.gapTight else { return }
            dragging = true
            letGo()
        }
        onDrag(event, false)
    }
    /// Let go after a drag, it isn't a click.
    override func mouseUp(with event: NSEvent) {
        defer { (dragging, pressedAt) = (false, nil) }
        if dragging { onDrag?(event, true) } else { super.mouseUp(with: event) }
    }
    override func menu(for event: NSEvent) -> NSMenu? { items() }
}

/// One tab.
@MainActor
final class PlaceTab: PlaceRow {
    /// A tab comes forward as the mouse goes down, as in other browsers. With ⌘ or ⇧ it is picked, with ⌥ put beside
    /// the page in sight, and letting go isn't a click.
    var onPress: ((NSEvent.ModifierFlags) -> Void)?
    private var picks = false
    var onSound: () -> Void = {}, onBack: () -> Void = {}
    /// Whether it stands on a plate with the tabs shown beside it, and is rounded to fit.
    var paired = false { didSet { layer?.cornerRadius = paired ? Metrics.radiusSM : Metrics.radiusMD } }
    /// Whether it stands for its folded page beside the open ones: a strip with the icon at its top and the name
    /// running down from it.
    var isUpright = false { didSet { setAccessibilityRole(.button) } }
    /// Too narrow for its name, one of three or four on a plate shows only its icon, as a tile does.
    var bare: Bool { !isUpright && (tile || paired && bounds.width < Metrics.iconSlot * 5) }
    private let icon = NSImageView(), label = LitLabel(labelWithString: "")
    /// The logo of the agent that has its page.
    let agent = NSImageView(), bell = NSImageView()
    /// Back to the page a pinned tab was pinned at, once it went on from there.
    let back = IconButton(
        .symbol("arrow.uturn.backward", size: Metrics.iconTiny), tip: String(localized: "Back to the Pinned Page"),
        target: nil, action: nil)
    private let speaker = IconButton(nil, tip: "", target: nil, action: nil)
    private let spinner = NSProgressIndicator()
    private var tile = false, away = false, isPlaying = false, isLit = false, hold: PageHold?

    init() {
        super.init(frame: .zero)
        layer?.cornerRadius = Metrics.radiusMD
        for image in [icon, agent, bell] { image.imageScaling = .scaleProportionallyDown }
        label.lineBreakMode = .byTruncatingTail
        back.onClick = { [weak self] in self?.onBack() }
        speaker.onClick = { [weak self] in self?.onSound() }
        speaker.isHidden = true
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        bell.isHidden = true
        for part in [icon, agent, bell, spinner, label, speaker, back] as [NSView] { addSubview(part) }
        setAccessibilityRole(.radioButton)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The row that opens a tab.
    func showNew() {
        icon.image = .symbol("plus")
        label.stringValue = String(localized: "New Tab")
        label.font = .ui(TextSize.row)
        toolTip = String(localized: "New Tab (⌘T)")
        setAccessibilityRole(.button)
        setAccessibilityLabel(label.stringValue)
    }

    /// Whether it is one of several picked tabs.
    var picked = false
    /// `live` is its page while that's loaded, `mark` how the pull request it stands for is doing.
    func show(
        _ page: PlaceTabs.Page, selected: Bool, icon image: NSImage, live: BrowserTab?, mark: LiveFolders.Mark?
    ) {
        let name = page.called
        let sound = live?.sound, loading = live?.loading == true
        tile = page.tile
        away = page.isAway
        close.toolTip =
            ending == .sleep
            ? String(localized: "Put to Sleep (⌘W)")
            : page.stays ? String(localized: "Close Tab") : String(localized: "Close Tab (⌘W)")
        icon.image = image
        icon.contentTintColor = mark?.color
        icon.isHidden = loading
        if loading { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        if naming == nil { label.stringValue = name }
        label.font = .ui(TextSize.row)
        isLit = selected || picked
        paint()
        label.isHidden = bare
        restFill = selected ? .fillSelected : picked && !paired ? .fillHover : tile && !paired ? .fillRest : nil
        isPlaying = sound != nil
        speaker.image = sound?.icon
        speaker.toolTip = sound?.action
        let address = page.address == PlaceTabs.blank ? nil : page.address
        toolTip = [name, page.name.map { _ in page.title }, mark?.words, address].compactMap { $0 }.joined(
            separator: "\n")
        setAccessibilityLabel([name, mark?.words].compactMap { $0 }.joined(separator: ", "))
        setAccessibilityValue(selected || picked ? 1 : 0)
        needsLayout = true
    }

    /// Who has the tab's page, by their logo: the name has the light of a working chat's while they act there, and is
    /// orange while they ask.
    func show(agent logo: NSImage?, named who: String?, hold: PageHold?) {
        agent.image = logo
        agent.isHidden = logo == nil
        self.hold = hold
        label.working = hold == .acting
        paint()
        if hold == .asks, tile, !isUpright { restFill = .fillTint(.needsYou) }
        guard let who else { return }
        toolTip = [who, toolTip].compactMap { $0 }.joined(separator: "\n")
        setAccessibilityLabel([accessibilityLabel(), who].compactMap { $0 }.joined(separator: ", "))
    }

    private func paint() {
        label.ink = hold == .asks ? .textOrange : isLit || isUpright && hovering ? .labelColor : .secondaryLabelColor
    }
    override func showPointer(hovering: Bool, pressed: Bool) {
        super.showPointer(hovering: hovering, pressed: pressed)
        if isUpright { paint() }
    }

    /// Types over its name where it stands; an empty one is its page's again.
    func rename(_ done: @escaping (String?) -> Void) { edit(label, done) }

    override func layout() {
        super.layout()
        if isUpright { return layUpright() }
        let slot = Metrics.iconSlot, inset = Metrics.gapWide, middle = (bounds.height - slot) / 2, bare = bare
        label.isHidden = bare
        speaker.isHidden = !isPlaying || bare
        icon.frame = NSRect(x: bare ? (bounds.width - slot) / 2 : inset, y: middle, width: slot, height: slot)
        spinner.frame = icon.frame
        var end = layClose()
        if bare { close.isHidden = true }
        back.isHidden = !away || bare || paired || !hovering
        for button in [back, speaker] where !button.isHidden {
            button.frame = NSRect(x: end - slot, y: middle, width: slot, height: slot)
            end -= slot + Metrics.iconGap
        }
        if bare {
            layCorner()
        } else {
            for mark in [agent, bell] where !mark.isHidden {
                mark.frame = NSRect(x: end - slot, y: middle, width: slot, height: slot)
                end -= slot + Metrics.iconGap
            }
        }
        let start = inset + slot + Metrics.gapWide, high = label.intrinsicContentSize.height
        label.frame = NSRect(
            x: start, y: (bounds.height - high) / 2, width: max(end - start - Metrics.gapTight, 0), height: high)
    }
    /// The logo of the agent on its icon's corner, as on a tile, and the bell on the other.
    private func layCorner() {
        let small = Metrics.iconSmall
        for (mark, x) in [(agent, icon.frame.maxX), (bell, icon.frame.minX)] {
            mark.frame = NSRect(x: x - small / 2, y: icon.frame.maxY - small / 2, width: small, height: small)
        }
    }
    private func layUpright() {
        let slot = Metrics.iconSlot, gap = Metrics.gapWide, left = (bounds.width - slot) / 2
        var top = bounds.maxY - gap
        speaker.isHidden = !isPlaying
        (close.isHidden, back.isHidden) = (true, true)
        for part in [icon, speaker] as [NSView] where !part.isHidden || part === icon {
            part.frame = NSRect(x: left, y: top - slot, width: slot, height: slot)
            top -= slot + gap
        }
        spinner.frame = icon.frame
        layCorner()
        let high = label.intrinsicContentSize.height, long = max(top - gap, 0)
        label.frameCenterRotation = 0
        label.frame = NSRect(x: (bounds.width - long) / 2, y: gap + (long - high) / 2, width: long, height: high)
        label.frameCenterRotation = -90
    }

    /// A tile has no room for the way back to its page: a double click is that.
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        picks = onPress != nil && !event.modifierFlags.isDisjoint(with: [.command, .shift, .option])
        if tile, away, event.clickCount == 2, !picks { onBack() } else { onPress?(event.modifierFlags) }
    }
    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        picks = false
    }
    override func clicked() { if !picks { super.clicked() } }
}

/// Where the first tile goes: there once a tab is dragged to the top and there is none.
@MainActor
final class PlaceEmptyTile: NSView {
    private let plate = FillStack(), label = NSTextField(labelWithString: String(localized: "Pin as Icon"))

    init() {
        super.init(frame: .zero)
        plate.fill = .fillRest
        plate.layer?.cornerRadius = Metrics.radiusMD
        plate.layer?.cornerCurve = .continuous
        label.font = .ui(TextSize.row)
        label.textColor = .secondaryLabelColor
        pin(plate)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// The spaces as icons in a row, the one that shows lit, and a plus for one more.
@MainActor
final class PlaceSpaceRow: NSView {
    var onPick: (String) -> Void = { _ in }
    /// The plus's menu.
    var adds: () -> NSMenu? = { nil }
    var items: (String) -> NSMenu? = { _ in nil }
    /// The menu of the tabs that closed.
    var closed: () -> NSMenu? = { nil }
    private(set) var buttons: [IconButton] = []
    private let clock = IconButton(
        .symbol("clock.arrow.circlepath"), tip: String(localized: "Closed Tabs"), target: nil, action: nil)

    var downloads: (NSView) -> Void = { _ in }
    private let arrow = IconButton(
        .symbol("arrow.down.circle"), tip: String(localized: "Downloads"), target: nil, action: nil)

    var extensions: (NSView) -> NSMenu? = { _ in nil }
    let puzzle = IconButton(
        .symbol("puzzlepiece.extension"), tip: String(localized: "Extensions"), target: nil, action: nil)

    override func layout() {
        super.layout()
        let side = Metrics.iconButton
        var end = bounds.width
        for button in [clock, puzzle, arrow] where !button.isHidden {
            end -= side
            button.frame = NSRect(x: end, y: 0, width: side, height: side)
            end -= Metrics.gapTight
        }
    }

    /// The extensions' button is there while one runs, lit while one has something to say.
    func show(extensions on: Bool, news: Bool) {
        puzzle.isHidden = !on
        puzzle.image = .symbol(news ? "puzzlepiece.extension.fill" : "puzzlepiece.extension")
        puzzle.onClick = { [weak self] in
            guard let self else { return }
            extensions(puzzle)?.popUp(
                positioning: nil, at: NSPoint(x: 0, y: puzzle.bounds.maxY + Metrics.gap), in: puzzle)
        }
        if puzzle.superview == nil { addSubview(puzzle) }
        needsLayout = true
    }

    /// The downloads' button is there once there are some, lit while one comes.
    func show(downloads glance: Downloads.Glance) {
        arrow.isHidden = glance == .none
        arrow.image = .symbol(glance == .coming ? "arrow.down.circle.dotted" : "arrow.down.circle")
        arrow.contentTintColor = glance == .coming ? .themeAccent : nil
        arrow.onClick = { [weak self] in
            if let self { downloads(arrow) }
        }
        if arrow.superview == nil { addSubview(arrow) }
        needsLayout = true
    }

    /// Each space as its id, name, symbol, and "1" when it shows.
    func show(_ spaces: [[String]]) {
        buttons.forEach { $0.removeFromSuperview() }
        clock.onClick = { [weak self] in
            guard let self else { return }
            closed()?.popUp(positioning: nil, at: NSPoint(x: 0, y: clock.bounds.maxY + Metrics.gap), in: clock)
        }
        addSubview(clock)
        buttons = spaces.map { space in
            let button = IconButton(.symbol(space[2]), tip: space[1], target: nil, action: nil)
            button.isOn = space[3] == "1"
            button.onClick = { [weak self] in self?.onPick(space[0]) }
            button.menu = items(space[0])
            return button
        }
        let plus = IconButton(
            .symbol("plus"), tip: String(localized: "New Space or Folder"), target: nil, action: nil)
        plus.onClick = { [weak self, weak plus] in
            guard let self, let plus else { return }
            adds()?.popUp(positioning: nil, at: NSPoint(x: 0, y: plus.bounds.maxY + Metrics.gap), in: plus)
        }
        buttons.append(plus)
        for (index, button) in buttons.enumerated() {
            let side = Metrics.iconButton
            button.frame = NSRect(x: CGFloat(index) * (side + Metrics.gapTight), y: 0, width: side, height: side)
            addSubview(button)
        }
    }
}
