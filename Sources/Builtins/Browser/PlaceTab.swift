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
    /// Whether its page is the one in front.
    var isFront = false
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
    /// Under the name of a tab in sight, as a chat's row has it. A tile, with no name, has the chosen plate instead.
    let line = NameLine()
    private var sight = NameLine.Look.none

    /// All that the row shows, as the list showed it last (`PlaceSidebar.show`).
    struct Look: Equatable {
        let page: PlaceTabs.Page, paired: Bool, isFront: Bool, ending: BrowserPlace.Ending?, picked: Bool
        let sight: NameLine.Look, icon: NSImage, mark: LiveFolders.Mark?
        let sound: TabSound?, loads: Bool, watch: PageWatch.State
        let agent: NSImage?, who: String?, hold: PageHold?
        /// Whether pointing at it shows its page, and whether its name is being typed over.
        let hasCard: Bool, isNamed: Bool
        let font: NSFont
    }
    var look: Look?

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
        layer?.addSublayer(line)
        setAccessibilityRole(.radioButton)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The row that opens a tab, and is the empty one's own while there is one: `sight` is that tab's.
    func showNew(sight: NameLine.Look = .none) {
        icon.image = .symbol("plus")
        label.stringValue = String(localized: "New Tab")
        label.font = .ui(TextSize.row)
        toolTip = String(localized: "New Tab (⌘T)")
        (self.sight, isLit) = (sight, sight != .none)
        paint()
        setAccessibilityRole(.button)
        setAccessibilityLabel(label.stringValue)
        setAccessibilityValue(isLit ? 1 : 0)
        needsLayout = true
    }

    /// Whether it is one of several picked tabs.
    var picked = false
    /// `sight` is solid for the tab the keys are in, dotted for one only in sight. `live` is its page while that's
    /// loaded, `mark` how the pull request it stands for is doing.
    func show(
        _ page: PlaceTabs.Page, sight: NameLine.Look, icon image: NSImage, live: BrowserTab?, mark: LiveFolders.Mark?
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
        let selected = sight != .none
        (self.sight, isLit) = (sight, selected || picked)
        paint()
        label.isHidden = bare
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
    /// The name is laid out by hand, so the line follows each layout. With no name to underline, the page in front has
    /// a plate under its icon.
    private func showLine() {
        if hold != .asks || !tile || isUpright {
            let rest: NSColor? = picked && !paired ? .fillHover : tile && !paired ? .fillRest : nil
            restFill = isFront && bare ? .fillSelected : rest
        }
        line.show(bare || isUpright || naming != nil ? .none : sight, under: label, in: self)
    }
    /// The line has the colour of its window as it was then: in front or behind another, light or dark.
    private func windowChanged() { if line.look != .none { needsLayout = true } }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        windowChanged()
    }
    private var activeWatch: ActiveWatch?
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        activeWatch = newWindow?.watchActive { [weak self] in self?.windowChanged() }
    }

    /// Types over its name where it stands; an empty one is its page's again.
    func rename(_ done: @escaping (String?) -> Void) {
        edit(label) { [weak self] name in
            self?.needsLayout = true   // its line comes back, though the row says what it said
            done(name)
        }
    }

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
        showLine()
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
