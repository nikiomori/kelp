import AppKit
import Core
import DesignKit

/// A group's tab strip: icon, title, agent status, close on hover; drag to reorder, move to another group, or split.
/// The top panes' strips make the window's second row, under the window bar, level with the sidebar's search and the
/// inspector's panel icons.
@MainActor
@_spi(Window) public final class TabStrip: NSView {
    /// Room around the tabs, so they don't run into the strip's edges or the pane dividers: 40 pt, or 32 compact, for
    /// normal text, growing with the text size. The band of the sidebar and the inspector in the same row is as tall.
    static func height(compact: Bool) -> CGFloat { TextSize.of(compact ? 32 : 40) }
    @MainActor package static func height(_ settings: SettingsStore) -> CGFloat {
        height(compact: settings[SettingKeys.tabHeight] == "compact")
    }
    /// Settings › Appearance › Tab height: Compact, 24 pt tabs in a 32 pt strip.
    var low = false { didSet { if low != oldValue { resize() } } }
    private lazy var tall = heightAnchor.constraint(equalToConstant: 0)
    private lazy var addHeights = [add, newAgent].map { $0.heightAnchor.constraint(equalToConstant: 0) }
    private lazy var sideWidths = [add, newAgent].map { $0.widthAnchor.constraint(equalToConstant: 0) }
    /// Sizes the strip, its tabs and the buttons beside them for the tab height and the text size as they stand. "+"
    /// and the new agent are a tab's height less their capsule's 2 pt edges, and as wide as that at the regular height.
    private func resize() {
        tall.constant = Self.height(compact: low)
        let side = TabButton.height(compact: false) - 4
        addHeights.forEach { $0.constant = TabButton.height(compact: low) - 4 }
        sideWidths.forEach { $0.constant = side }
        buttons.forEach { $0.low = low }
        measured = nil
        needsLayout = true
    }

    var onSelect: ((String) -> Void)?
    var onClose: ((String) -> Void)?
    /// Closes the other tabs of this strip's pane (⌥-click on a tab's ✕).
    var onCloseOthers: ((String) -> Void)?
    /// Mutes or unmutes a web page's tab (a click on its speaker).
    var onSound: ((String) -> Void)?
    var onMenu: ((String) -> NSMenu?)?
    var onDropTab: ((String, Int) -> Void)?   // tab id, index in this strip
    /// Whether the tab, by id, comes forward while what is dragged is held over it, and the tab that waits for that.
    var springs: ((String, NSPasteboard) -> Bool)?
    var springing: String?
    /// A file dropped on one of the tabs, and whether that tab is in front (`GroupView.drop`).
    var onDropFile: ((NSDraggingInfo, Bool) -> Bool)?
    var addMenu: (() -> NSMenu)?
    /// A row of a chat's pages (`PagesRow`) has neither "+" nor the new agent, and takes no tabs.
    var addsTabs = true {
        didSet {
            (adds.isHidden, add.isHidden, measured) = (!addsTabs, !addsTabs, nil)
            if !addsTabs { unregisterDraggedTypes() }
        }
    }
    var onNewAgent: (() -> Void)?
    var onZoom: (() -> Void)?
    /// Puts a command's key after a tooltip's words ("Close Tab (⌘W)"). The editor area sets it, because the strip has
    /// no app to ask for the keys, and until then the tooltips name none.
    var hint: ((String, String) -> String)? { didSet { showTips() } }
    /// Shows `Item.card` under a tab the pointer rests on.
    var hoverCard: (any RowCard)?
    /// The area has more than one pane, so this one can fill it: the zoom button shows at the strip's end.
    var canZoom = false {
        didSet {
            guard canZoom != oldValue else { return }
            zoom.isHidden = !canZoom
            measured = nil
        }
    }
    /// The chosen tab's own control (`SwitchingTab`), before the zoom button.
    var control: TabControl? {
        didSet {
            // It may have left with its tab for another strip. A tab with none, a file's say, has nothing to put back.
            let isHere = control.map { $0.wide.superview === trailing } ?? true
            guard control?.wide !== oldValue?.wide || !isHere else { return }
            for view in [oldValue?.wide, oldValue?.narrow] where view?.superview === trailing {
                view?.removeFromSuperview()
            }
            if let control {
                trailing.insertArrangedSubview(control.wide, at: 1)
                trailing.insertArrangedSubview(control.narrow, at: 2)
                fadeSides()
                fitControl()
            }
            measured = nil
            needsLayout = true
        }
    }
    private let trailing = NSStackView()
    /// The strip of a chat you aren't in: what stands beside its tabs is fainter, but for the zoom button.
    var isOther = false {
        didSet {
            guard isOther != oldValue else { return }
            NSAnimationContext.runAnimationGroup {
                $0.duration = Motion.duration(Motion.fast)
                fadeSides(animated: window != nil)
            }
        }
    }
    private func fadeSides(animated: Bool = false) {
        for side in [adds, control?.wide, control?.narrow].compactMap({ $0 }) {
            (animated ? side.animator() : side).alphaValue = isOther ? InkShade.beside.rawValue : 1
        }
    }
    /// Under this width the control is its small form, which leaves the tabs their room.
    private static let narrow: CGFloat = 400
    private func fitControl() {
        if control?.fit(small: bounds.width < Self.narrow) == true { measured = nil }
    }
    /// The agent there is to start, whether or not its button has room now.
    private var hasNewAgent = false, agentGivesWay = false
    /// The names of the tabs come before the settings beside them, which go one after the other (`settingsGone`).
    private func fitSettings() {
        let setting = control.flatMap { $0.wide.isHidden || $0.setting?.isHidden != false ? nil : $0.setting }
        let widths = setting?.widths ?? (words: 0, glyph: 0), agent = hasNewAgent ? sideWidths[1].constant : 0
        let saves = (setting: widths.words - widths.glyph, agent: agent)
        let now = measured ?? measure(), isShort = setting?.isGlyph == true
        let all = now.others - chevronRoom + (isShort ? saves.setting : 0) + (agentGivesWay ? agent : 0)
        let gone = Self.settingsGone(buttons.map(\.need), room: bounds.width - 8 - all - gaps, saves: saves)
        guard isShort != (gone > 0 && setting != nil) || agentGivesWay != (gone > 1) else { return }
        setting?.isGlyph = gone > 0
        agentGivesWay = gone > 1
        newAgent.isHidden = !hasNewAgent || agentGivesWay
        measured = nil
    }
    /// What the chevron takes of the trailing row while it shows.
    private var chevronRoom: CGFloat {
        let alone = trailing.arrangedSubviews.allSatisfy { $0 === overflow || $0.isHidden }   // no gap beside it
        return overflow.isHidden ? 0 : overflow.fittingSize.width + (alone ? 0 : trailing.spacing)
    }
    /// This group fills the editor area (⇧⌘↩); the same button turns round and brings the other panes back.
    var zoomed = false { didSet { if zoomed != oldValue { showZoom() } } }
    let zoom = IconButton(nil, tip: "", target: nil, action: nil)
    /// The tabs of the chat in the light (`ChatTabs`): they keep their ink while the pointer rests on that chat
    /// (`pointing`).
    var lit: Set<String> = [] {
        didSet {
            for button in buttons where button.item.map({ lit.contains($0.id) != oldValue.contains($0.id) }) == true {
                button.showLit()
            }
        }
    }
    /// Whether the light is where the pointer rests: the tabs out of it are then a step down from the ink.
    var pointing = false { didSet { if pointing != oldValue { buttons.filter { !$0.lit }.forEach { $0.showLit() } } } }
    /// Called with the tab the pointer is on, and nil when it leaves the tabs.
    var onPoint: ((String?) -> Void)?
    var focused = false { didSet { if focused != oldValue { buttons.forEach { $0.groupFocused = focused } } } }
    let stack = NSStackView()
    private let scroll = StripScroll()
    private lazy var edgeMask: CAGradientLayer = {
        let gradient = CAGradientLayer()
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        return gradient
    }()
    private let overflow = IconButton(
        .symbol("chevron.down", String(localized: "All Tabs")), tip: String(localized: "All tabs in this group"),
        target: nil, action: nil)
    private let add = CapsuleSegment()
    /// The default agent, one click away beside "+" (no list to pick from); the two share one capsule.
    let newAgent = CapsuleSegment()
    /// In the agent's icon corner while the pointer is on the button and ⌘ is held: a click starts it in a new group.
    private let newGroup = NewGroupBadge(size: Metrics.iconTiny)
    private let adds = CapsuleStack()
    private var items: [Item] = []
    private var selectedId: String?
    var buttons: [TabButton] = []
    /// Called when the tabs are set. The pane's edge (`HoldOutline`) follows who has the chosen tab's page.
    var onArranged: (() -> Void)?
    let insertion = NSView()
    /// "+" follows the last tab (set in layout); with the strip full, it stays at the right end.
    private var addLead: NSLayoutConstraint?
    private var laidOutWidth: CGFloat = 0
    /// How wide the tabs and the buttons beside them want to be. It is kept because the answer is the same at any width
    /// of the strip, and asking takes a layout pass for each step of a panel sliding by.
    private(set) var measured: (tabs: CGFloat, others: CGFloat, regular: CGFloat)?
    /// Settings › Appearance › Tab width: "regular", "compact", or "auto": regular while the tabs fit at their
    /// narrowest, compact once they would scroll.
    var tabWidth = "auto" {
        didSet {
            guard tabWidth != oldValue else { return }
            measured = nil
            needsLayout = true
        }
    }
    private var compact = false
    private(set) var revealing = false
    /// The capsule at the strip's end that brings back the chosen tab once it scrolled out of view (`locateChosen`).
    let locator = EdgeLocator()
    /// How far past the chosen tab the strip shows when it scrolls to it.
    private static let room: CGFloat = 24

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.tabGroup)
        setAccessibilityLabel(String(localized: "Tabs"))
        stack.orientation = .horizontal
        stack.spacing = Metrics.iconGap
        stack.distribution = .fill
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 6)
        insertion.wantsLayer = true   // coloured as it shows (`showInsertion`)
        insertion.isHidden = true
        // Too many tabs to fit: the strip scrolls (trackpad / wheel) and the chevron lists them all, like Safari.
        overflow.symbolConfiguration = .chrome(Metrics.iconTiny)
        overflow.target = self
        overflow.action = #selector(overflowTapped)
        overflow.isHidden = true
        zoom.size = .row
        zoom.target = self
        zoom.action = #selector(zoomTapped)
        zoom.isHidden = true
        // The one way to add a tab, in each pane (like Safari's "+"); the empty workspace offers the same choices.
        add.image = .symbol("plus", String(localized: "New Tab"))
        add.tints = (.secondaryLabelColor, .labelColor)
        add.symbolConfiguration = .chrome()
        showTips()
        add.target = self
        add.action = #selector(addTapped)
        newAgent.imageScaling = .scaleNone
        newAgent.target = self
        newAgent.action = #selector(newAgentTapped)
        newAgent.isHidden = true
        newAgent.onHover = { [weak self] in self?.newGroup.pointed = $0 }
        adds.setViews([newAgent, add], in: .leading)
        adds.spacing = 0
        adds.detachesHiddenViews = true
        adds.edgeInsets = NSEdgeInsets(top: 2, left: 2, bottom: 2, right: 2)
        trailing.setViews([overflow, zoom], in: .leading)
        trailing.spacing = Metrics.iconGap
        trailing.detachesHiddenViews = true
        scroll.documentView = stack
        scroll.wantsLayer = true
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(stripScrolled), name: NSView.boundsDidChangeNotification,
            object: scroll.contentView)
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.horizontalScrollElasticity = .allowed
        scroll.verticalScrollElasticity = .none
        scroll.automaticallyAdjustsContentInsets = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        for part in [scroll, adds, trailing] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            addSubview(part)
        }
        addSubview(insertion)
        // The priority is below the split view's holding priority (250), like `fit`. Measured before the overflow
        // button showed, "+" asked for 18 pt more than the strip had and the window widened to give them; now "+"
        // gives way instead.
        let lead = adds.leadingAnchor.constraint(equalTo: leadingAnchor)
        lead.priority = .init(249)
        addLead = lead
        resize()   // the heights and widths get their points before they take effect
        NSLayoutConstraint.activate([
            tall,
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            trailing.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.trailingAnchor.constraint(equalTo: adds.leadingAnchor), lead,
            adds.trailingAnchor.constraint(lessThanOrEqualTo: trailing.leadingAnchor, constant: -2),
            stack.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentView.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            trailing.centerYAnchor.constraint(equalTo: centerYAnchor),
            adds.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        NSLayoutConstraint.activate(addHeights + sideWidths)
        // Like Safari: tabs narrow (titles truncate, down to their minimum) before the strip has to scroll.
        // Below the split view's holding priority (250): a full strip must never move the divider.
        let fit = stack.widthAnchor.constraint(lessThanOrEqualTo: scroll.widthAnchor)
        fit.priority = .init(245)
        fit.isActive = true
        // The stack's own hugging would beat `fit` and keep every title whole. Its clipping resistance stays above
        // `fit`, so tabs at their minimum widen the stack (and the strip scrolls) instead of running past its end,
        // clipped.
        stack.setHuggingPriority(.init(200), for: .horizontal)
        stack.setClippingResistancePriority(.init(246), for: .horizontal)
        registerForDraggedTypes([.kelpTab])
        locator.place(over: scroll)
        locator.onClick = { [weak self] in self?.revealChosen() }
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(_ items: [Item], selected: String?) {
        guard items != self.items || selected != selectedId else { return }   // any session's change comes here, for every pane
        let reveal = selected != selectedId || items.map(\.id) != self.items.map(\.id)
        // A button stays with its tab: closing, opening or moving one moves only that, and the rest slide.
        let kept = Dictionary(zip(self.items.map(\.id), buttons)) { first, _ in first }
        let next = items.map { kept[$0.id] ?? newButton() }
        let moved = next != buttons
        // When the old and new tabs have nothing in common, they are another workspace's tabs, which simply show.
        let places =
            moved && window != nil && items.contains { kept[$0.id] != nil }
            ? Dictionary(uniqueKeysWithValues: buttons.map { (ObjectIdentifier($0), $0.placeInWindow) }) : [:]
        for button in buttons where !next.contains(button) {
            // A closed tab is gone before the others close over it, in `Motion.fast`, two thirds of their
            // `Motion.base`.
            if !places.isEmpty { button.leaveGhost(in: self, duration: Motion.fast) }
            button.removeFromSuperview()
        }
        for (index, button) in next.enumerated()
        where stack.arrangedSubviews.indices.contains(index) ? stack.arrangedSubviews[index] !== button : true {
            stack.insertArrangedSubview(button, at: index)
        }
        buttons = next
        // Only the tabs that changed are updated, and only a change of size measures the strip again.
        var resized = moved
        for (button, item) in zip(buttons, items) {
            let chosen = item.id == selected
            guard button.item != item || button.selected != chosen else { continue }
            if button.set(item, selected: chosen, groupFocused: focused) { resized = true }
        }
        self.items = items
        selectedId = selected
        if resized {
            measured = nil
            needsLayout = true
        }
        if !places.isEmpty { settle(from: places) }
        if reveal { revealSoon() }
        onArranged?()
    }

    /// Who has the page in the chosen tab, nil when no agent does: its pane's edge shows it (`HoldOutline`).
    var chosenHold: PageHold? { items.first { $0.id == selectedId }?.hold }

    /// Called when the chrome's text changed: the tabs take the new font, and the strip the sizes that text asks for.
    func restyle() {
        buttons.forEach { $0.updateLook() }
        resize()
    }

    /// Reveals the selected tab on the next turn of the run loop, once, however often it's asked.
    private func revealSoon() {
        guard !revealing else { return }
        revealing = true
        DispatchQueue.main.async { [weak self] in
            self?.revealing = false
            self?.revealSelected()
        }
    }

    private func newButton() -> TabButton {
        let button = TabButton()
        button.strip = self
        button.closeTip =
            tip(String(localized: "Close Tab"), "editor.closeTab") + "\n"
            + String(localized: "⌥-click: close the others")
        button.compact = compact
        button.low = low
        return button
    }

    /// The tabs travel from where they stood, and a new tab fades in at its place. The next tab can come to rest under
    /// a pointer that closed the last one, so its ✕ is there for the next click, as in a browser.
    private func settle(from places: [ObjectIdentifier: NSPoint]) {
        layoutSubtreeIfNeeded()
        for button in buttons {
            if let place = places[ObjectIdentifier(button)] {
                button.slide(from: place, duration: Motion.base)
            } else if !Motion.reduced {
                button.alphaValue = 0
                NSAnimationContext.runAnimationGroup {
                    $0.duration = Motion.base
                    $0.timingFunction = CAMediaTimingFunction(name: .easeOut)   // as its neighbours slide
                    button.animator().alphaValue = 1
                }
            }
            button.followPointer()
        }
    }

    public override func layout() {
        // In the strip, not the button, which cut it off. No gap is cut in the button: its hover fill would break.
        newGroup.pin(to: newAgent, side: Metrics.appIcon, in: self, cut: false)
        fitControl()
        fitSettings()
        // "+" right after the tabs while they fit (as in Safari), else at the end of the room they have.
        // This runs before super.layout(), because when set after it the constant only took effect on the next pass,
        // so a tab whose title grew (a page finishing loading) stayed clipped until something else laid the strip out.
        var sizes = measured ?? measure()
        var room = bounds.width - 6 - sizes.others - 2
        // The chevron's room counts as the tabs' room, so showing the chevron mustn't turn the tabs back to regular.
        let chevron = chevronRoom
        let squeezed = sizes.regular > room + chevron
        let compact = tabWidth == "compact" || tabWidth == "auto" && squeezed
        if compact != self.compact {
            self.compact = compact
            buttons.forEach { $0.compact = compact }
            sizes = measure()
            room = bounds.width - 6 - sizes.others - 2
        }
        // Told from the tabs at their narrowest and the room without the chevron, not from their widths beside it: an
        // answer the chevron's coming or going changes lays the strip out forever. No tabs have nothing to list.
        let fits = buttons.isEmpty || Self.narrowest(buttons.map(\.need)) + gaps <= room + chevron + 1
        let turns = overflow.isHidden != fits
        if turns {
            overflow.isHidden = fits
            // "+" moves over for it in the same pass. Between squeezed panes nothing but "+" keeps the strip's width:
            // left where it was, it made the strip wider by the chevron, with room for all tabs, and narrower again.
            room += chevron - chevronRoom
        }
        if giveRoom(room) { sizes = measure() }
        measured = turns ? nil : sizes
        let offset = max(0, min(sizes.tabs, room))
        if abs((addLead?.constant ?? 0) - offset) > 0.5 { addLead?.constant = offset }
        super.layout()
        fadeEdges()
        locateChosen()
        // When the strip is squeezed (a narrower window, the inspector opening), the chosen tab is scrolled back into
        // view.
        if bounds.width != laidOutWidth {
            laidOutWidth = bounds.width
            revealSoon()
        }
    }

    /// Gives each tab's title its share of `room` (`share`), and returns whether any title's width changed.
    private func giveRoom(_ room: CGFloat) -> Bool {
        let needs = buttons.map(\.need)
        var changed = false
        for (button, (need, title)) in zip(buttons, zip(needs, Self.share(needs, room: room - gaps))) {
            let given = title < need.whole ? title : nil
            if button.title.given != given {
                button.title.given = given
                changed = true
            }
        }
        return changed
    }

    /// The room between the tabs and at the stack's ends.
    private var gaps: CGFloat {
        CGFloat(max(buttons.count - 1, 0)) * stack.spacing + stack.edgeInsets.left + stack.edgeInsets.right
    }

    private func measure() -> (tabs: CGFloat, others: CGFloat, regular: CGFloat) {
        return (
            stack.fittingSize.width, (overflow.superview?.fittingSize.width ?? 0) + adds.fittingSize.width,
            buttons.reduce(gaps) { $0 + $1.regularMinimum }
        )
    }

    /// Tabs cut by the strip's ends fade out there, so a cut one reads as "more this way", not as a broken tab.
    private func fadeEdges() {
        let clip = scroll.contentView.bounds
        let cutLeft = clip.minX > 0.5, cutRight = clip.maxX < stack.frame.maxX - 0.5
        guard cutLeft || cutRight else {
            scroll.layer?.mask = nil
            return
        }
        let fade = 20 / max(scroll.bounds.width, 40)
        CATransaction.still {
            edgeMask.frame = scroll.bounds
            edgeMask.colors = [
                cutLeft ? NSColor.clear.cgColor : NSColor.black.cgColor, NSColor.black.cgColor, NSColor.black.cgColor,
                cutRight ? NSColor.clear.cgColor : NSColor.black.cgColor
            ]
            edgeMask.locations = [0, NSNumber(value: fade), NSNumber(value: 1 - fade), 1]
            scroll.layer?.mask = edgeMask
        }
    }

    /// Keeps the selected tab in view when the strip is scrolled or squeezed.
    private func revealSelected() {
        guard let index = items.firstIndex(where: { $0.id == selectedId }), buttons.indices.contains(index) else {
            return
        }
        layoutSubtreeIfNeeded()
        buttons[index].scrollToVisible(buttons[index].bounds.insetBy(dx: -Self.room, dy: 0))
    }

    private var chosen: (button: TabButton, item: Item)? {
        guard let index = items.firstIndex(where: { $0.id == selectedId }), buttons.indices.contains(index) else {
            return nil
        }
        return (buttons[index], items[index])
    }

    /// Shows the capsule while the chosen tab is scrolled wholly out of the strip, at the end it went past.
    private func locateChosen() {
        guard let chosen,
            let edge = EdgeLocator.edge(of: chosen.button.frame, in: scroll.documentVisibleRect, vertical: false)
        else { return locator.point(to: nil, image: nil, label: "") }
        locator.point(
            to: edge, image: chosen.item.icon,
            label: String(localized: "Show the current tab: \(chosen.item.title)"))
    }

    /// The capsule's click: the strip scrolls to the chosen tab, which lights up briefly. The keyboard stays put.
    private func revealChosen() {
        guard let button = chosen?.button else { return }
        let clip = scroll.contentView, shown = clip.bounds, reach = button.frame.insetBy(dx: -Self.room, dy: 0)
        let left =
            reach.minX < shown.minX ? reach.minX : reach.maxX > shown.maxX ? reach.maxX - shown.width : shown.minX
        let x = min(max(0, left), max(0, stack.frame.width - shown.width))
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.duration(Motion.appear)
            ctx.timingFunction = Motion.soft
            clip.animator().setBoundsOrigin(NSPoint(x: x, y: shown.minY))
        } completionHandler: { [weak button] in
            MainActor.assumeIsolated {   // AppKit ends the group on the main thread
                button?.lightUp(radius: button?.layer?.cornerRadius ?? Metrics.radiusSM)
            }
        }
        scroll.reflectScrolledClipView(clip)
    }

    private func tip(_ title: String, _ id: String) -> String { hint?(title, id) ?? title }
    /// Sets the tooltips of the buttons beside the tabs. With no title, a key comes as " (⌘T)" and no key as nothing.
    private func showTips() {
        showZoom()
        let agent = tip("", "agents.new"), terminal = tip("", "terminal.new")
        add.toolTip = String(localized: "New tab: an agent\(agent), a terminal\(terminal), a browser…")
    }

    /// ⤢ fills the area with this pane, ⤡ brings the others back: no accent on either (design decision 91).
    private func showZoom() {
        let words = zoomed ? String(localized: "Show All Panes") : String(localized: "Maximize Pane")
        zoom.image = .symbol(
            zoomed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", words)
        zoom.toolTip = tip(words, "view.maximizePane")
    }
    @objc private func zoomTapped() { onZoom?() }
    @objc private func stripScrolled() {
        fadeEdges()
        locateChosen()
        // The tabs moved under a pointer that stayed still, and AppKit tells them only when it next moves.
        for button in buttons { button.followPointer() }
    }
    /// Sets the agent that the button beside "+" starts (nil when no agent CLI was found, and the button hides). Its
    /// icon is grey at rest, about as strong as the "+" beside it, as a mark that isn't a state must be here; its
    /// colour comes under the pointer. Limit: a black logo stays black in grey, as a paused agent's does in the
    /// sidebar.
    func setNewAgent(icon: NSImage?, grey: NSImage?, name: String) {
        if hasNewAgent != (icon != nil) { (hasNewAgent, measured) = (icon != nil, nil) }
        newAgent.isHidden = !hasNewAgent || agentGivesWay
        newAgent.show(icon, atRest: grey)
        newAgent.toolTip =
            tip(String(localized: "New \(name)"), "agents.new") + "\n" + String(localized: "⌘-click: in a new group")
        newAgent.setAccessibilityLabel(String(localized: "New \(name)"))
    }
    @objc private func newAgentTapped() { onNewAgent?() }
    @objc private func addTapped() {
        if let menu = addMenu?() { add.popUpMenuBelow(menu) }
    }

    @objc private func overflowTapped() {
        let menu = NSMenu()
        for item in items {
            let menuItem = menu.add(item.title) { [weak self] in self?.onSelect?(item.id) }
            menuItem.show(item.icon)
            menuItem.state = item.id == selectedId ? .on : .off
        }
        overflow.popUpMenuBelow(menu)
    }

    /// A right-click on the empty strip shows what the + offers.
    public override func menu(for event: NSEvent) -> NSMenu? { addMenu?() }

    /// Double-click on the empty strip: new tab, like Safari's tab bar.
    public override func mouseDown(with event: NSEvent) {
        guard event.clickCount == 2, let menu = addMenu?() else {
            super.mouseDown(with: event)
            return
        }
        menu.popUp(positioning: nil, at: convert(event.locationInWindow, from: nil), in: self)
    }
}
