import AppKit

/// A menu in Kelp's own card, on the same ground as every other card: macOS draws its menus in a glass nothing can
/// tint, which stood out beside them. It takes an `NSMenu` and behaves as one: the row under the pointer or the arrows'
/// is lit, a click or Return picks it, ⌥ shows the alternates, an item's own keys pick it, Esc or a click outside
/// closes. A submenu opens in place, under its item. A menu's delegate fills it as it opens and hears which item is
/// lit.
@MainActor
public final class MenuCard: NSObject {
    private static var shown: MenuCard?
    private static var closed: (from: ObjectIdentifier, rect: NSRect, at: Date)?

    let list: MenuCardList
    private let card = KelpCard()
    let controller = NSViewController()
    private var source: (view: ObjectIdentifier, rect: NSRect)?
    private var picking = false
    private var pick: @MainActor (NSMenuItem) -> Void = MenuCard.send
    private var over: () -> Void = {}
    private var leaving: Timer?

    /// `titled` is for a pull-down button's menu, whose first item is the button's title.
    init(_ menu: NSMenu, titled: Bool = false) {
        list = MenuCardList(menu, titled: titled)
        super.init()
        let scroll = NSScrollView()
        scroll.documentView = list
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(
            top: Metrics.rowPlateInset, left: 0, bottom: Metrics.rowPlateInset, right: 0)
        controller.view = scroll
        list.picked = { [weak self] item in
            guard let self else { return }   // held until the action is done: closing lets go of the card
            picking = true
            card.close()
            // The card is gone first, so what the item opens gets the keys.
            pick(item)
            over()
        }
        list.resized = { [weak self] in self?.fit() }
        fit()
    }

    /// Runs a picked item's action.
    public static func send(_ item: NSMenuItem) {
        if let action = item.action { NSApp.sendAction(action, to: item.target, from: item) }
    }

    /// Opens `menu` in a card under `rect` of `view` (all of it by default), or over it. `onClose` runs once, when the
    /// card is gone and what was picked has run; at once if the card can't open, or the click is the one that closed
    /// it. With `closingWhenLeft` the card goes a moment after the pointer is off both it and the view.
    public static func show(
        _ menu: NSMenu, below view: NSView, rect: NSRect? = nil, above: Bool = false, titled: Bool = false,
        closingWhenLeft: Bool = false, pick: @escaping @MainActor (NSMenuItem) -> Void = MenuCard.send,
        onClose: @escaping () -> Void = {}
    ) {
        guard view.window != nil, !justClosed(below: view, rect: rect) else { return onClose() }
        shown?.card.close()
        let made = MenuCard(menu, titled: titled)
        (made.pick, made.over) = (pick, onClose)
        made.card.behavior = .transient
        made.card.contentViewController = made.controller
        NotificationCenter.default.addObserver(
            made, selector: #selector(didClose), name: NSPopover.didCloseNotification, object: made.card)
        made.source = (ObjectIdentifier(view), rect ?? view.bounds)
        shown = made
        made.card.show(
            relativeTo: rect ?? view.bounds, of: view, preferredEdge: view.isFlipped != above ? .maxY : .minY)
        made.list.window?.makeFirstResponder(made.list)
        if closingWhenLeft { made.closeWhenLeft(view) }
    }

    /// Whether the card under `rect` of `view` closed a moment ago: the click on its button that closed it doesn't open
    /// it again. Another button in the same view (a page's, a list's row) opens its own at once.
    public static func justClosed(below view: NSView, rect: NSRect? = nil) -> Bool {
        guard let closed, closed.from == ObjectIdentifier(view), Date().timeIntervalSince(closed.at) < 0.25 else {
            return false
        }
        return closed.rect.insetBy(dx: -Metrics.gap, dy: -Metrics.gap).intersects(rect ?? view.bounds)
    }

    @objc private func didClose() {
        Self.closed = source.map { ($0.view, $0.rect, Date()) }
        leaving?.invalidate()
        list.closed()
        if !picking { over() }
        if Self.shown === self { Self.shown = nil }
    }

    private func closeWhenLeft(_ view: NSView) {
        var left: Date?
        leaving = Timer.scheduledTimer(withTimeInterval: Motion.stagger, repeats: true) { [weak self, weak view] _ in
            MainActor.assumeIsolated {   // a timer of the main run loop
                guard let self, let panel = self.list.window else { return }
                let button = view.flatMap { v in v.window?.convertToScreen(v.convert(v.bounds, to: nil)) }
                if (button ?? panel.frame).union(panel.frame).contains(NSEvent.mouseLocation) {
                    left = nil
                } else if Date().timeIntervalSince(left ?? Date()) >= Motion.hoverClose {
                    self.card.close()
                } else {
                    left = left ?? Date()
                }
            }
        }
    }

    /// The card is as tall as its rows, up to most of the screen; then they scroll.
    private func fit() {
        let screen = (list.window?.screen ?? NSScreen.main)?.visibleFrame.height ?? .greatestFiniteMagnitude
        let size = NSSize(width: list.width, height: min(list.height + 2 * Metrics.rowPlateInset, screen * 0.8))
        controller.preferredContentSize = size
        card.contentSize = size
    }
}

/// The items of a `MenuCard`, a row each.
@MainActor
final class MenuCardList: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
    private let items: NSMenu, titled: Bool
    private var owners: [any NSMenuDelegate] = []   // a menu holds its delegate weakly
    private var open: Set<ObjectIdentifier> = []   // the submenus shown in place
    private var option = false
    private(set) var rows: [NSMenuItem] = []
    private var lit: NSMenuItem?
    var picked: (NSMenuItem) -> Void = { _ in }
    var resized: () -> Void = {}

    init(_ menu: NSMenu, titled: Bool = false) {
        items = menu
        self.titled = titled
        super.init(frame: .zero)
        let column = NSTableColumn()
        column.resizingMask = .autoresizingMask
        addTableColumn(column)
        headerView = nil
        style = .plain
        backgroundColor = .clear
        intercellSpacing = .zero
        rowSizeStyle = .custom
        dataSource = self
        delegate = self
        setAccessibilityRole(.menu)
        prepare(menu)
        rows = shown(menu)
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        )
        reloadData()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The rows a menu shows now: alternates in their items' places while ⌥ is down, an open submenu's own under it.
    private func shown(_ menu: NSMenu) -> [NSMenuItem] {
        var list: [NSMenuItem] = []
        for item in menu.items.dropFirst(titled && menu === items ? 1 : 0) where !item.isHidden {
            if item.isAlternate {
                if option, !list.isEmpty { list[list.count - 1] = item }
                continue
            }
            list.append(item)
            if let sub = item.submenu, open.contains(ObjectIdentifier(item)) { list += shown(sub) }
        }
        return list
    }

    /// What macOS does as it opens a menu: its delegate fills it, and its items are turned on or off.
    private func prepare(_ menu: NSMenu) {
        if let owner = menu.delegate {
            owners.append(owner)
            owner.menuNeedsUpdate?(menu)
            owner.menuWillOpen?(menu)
        }
        if menu.autoenablesItems { menu.update() }
    }

    /// Tells the delegates the menu is over, as macOS does before the picked item runs.
    func closed() {
        light(nil)
        items.delegate?.menuDidClose?(items)
    }

    /// Tells the item's menu it is lit (a setting's choice is tried on while the pointer is on it).
    private func light(_ item: NSMenuItem?) {
        guard item !== lit else { return }
        if let was = lit?.menu, was !== item?.menu { was.delegate?.menu?(was, willHighlight: nil) }
        lit = item
        if let menu = item?.menu { menu.delegate?.menu?(menu, willHighlight: item) }
    }
    func tableViewSelectionDidChange(_: Notification) {
        light(rows.indices.contains(selectedRow) ? rows[selectedRow] : nil)
    }

    /// How far in a row stands: what its menu gave it, and a step for each menu it is inside.
    func depth(_ item: NSMenuItem) -> Int {
        var steps = item.indentationLevel, menu = item.menu
        while let here = menu, here !== items, let up = here.supermenu {
            steps += 1
            menu = up
        }
        return steps
    }

    private func cell(_ item: NSMenuItem) -> MenuCardCell {
        MenuCardCell(
            item, marks: rows.contains { $0.state != .off }, pictures: rows.contains { $0.shownImage != nil },
            depth: depth(item))
    }

    static func picks(_ item: NSMenuItem) -> Bool { item.isEnabled && (item.action != nil || item.hasSubmenu) }

    func choose(_ row: Int) {
        guard rows.indices.contains(row), Self.picks(rows[row]) else { return }
        let item = rows[row]
        guard item.hasSubmenu else { return picked(item) }
        open.formSymmetricDifference([ObjectIdentifier(item)])
        if let sub = item.submenu, open.contains(ObjectIdentifier(item)) { prepare(sub) }
        rows = shown(items)
        reloadData()
        selectRowIndexes([row], byExtendingSelection: false)
        resized()
    }

    // MARK: Size

    /// As wide as its widest row. Laying a row out costs too much to do for each of a thousand branches or fonts, so
    /// only those with the most letters are.
    var width: CGFloat {
        let letters = { [self] (item: NSMenuItem) in
            (item.attributedTitle?.length ?? item.title.count) + MenuCardCell.end(item).count + 2 * depth(item)
        }
        let longest = rows.filter { !$0.isSectionHeader }.map { ($0, letters($0)) }.sorted { $0.1 > $1.1 }.prefix(24)
        let titles = longest.map { cell($0.0).fittingSize.width }.max() ?? 0
        return min(max(ceil(titles), Metrics.sourceList), Metrics.pageColumn)
    }
    var height: CGFloat { rows.map(tall).reduce(0, +) }
    private func tall(_ item: NSMenuItem) -> CGFloat {
        if item.isSeparatorItem { return 2 * Metrics.gapTight + Metrics.hairline }
        return TextSize.of(item.isSectionHeader ? Metrics.rowSection : Metrics.row)
    }

    // MARK: Rows

    func numberOfRows(in _: NSTableView) -> Int { rows.count }
    func tableView(_: NSTableView, heightOfRow row: Int) -> CGFloat { tall(rows[row]) }
    func tableView(_: NSTableView, shouldSelectRow row: Int) -> Bool { Self.picks(rows[row]) }
    func tableView(_: NSTableView, typeSelectStringFor _: NSTableColumn?, row: Int) -> String? {
        Self.picks(rows[row]) ? rows[row].title : nil
    }
    func tableView(_: NSTableView, rowViewForRow _: Int) -> NSTableRowView? {
        ListRowView(selection: .fillSelected, lights: { _ in false })   // the row under the pointer is the chosen one
    }
    func tableView(_: NSTableView, viewFor _: NSTableColumn?, row: Int) -> NSView? {
        let item = rows[row]
        if item.isSectionHeader { return SectionHeading(item.title) }
        guard item.isSeparatorItem else { return cell(item) }
        let line = NSBox(), cell = NSView()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(line)
        NSLayoutConstraint.activate([
            line.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            line.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: Metrics.inset),
            line.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -Metrics.inset)
        ])
        return cell
    }

    // MARK: Pointer and keys

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
    override func mouseMoved(with event: NSEvent) {
        let row = row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0, Self.picks(rows[row]) else { return deselectAll(nil) }
        selectRowIndexes([row], byExtendingSelection: false)
    }
    override func mouseExited(with _: NSEvent) { deselectAll(nil) }
    override func mouseDown(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseUp(with event: NSEvent) { choose(row(at: convert(event.locationInWindow, from: nil))) }
    override func flagsChanged(with event: NSEvent) {
        let now = event.modifierFlags.contains(.option)
        guard now != option else { return }
        option = now
        let chosen = selectedRow
        rows = shown(items)
        reloadData()
        if rows.indices.contains(chosen) { selectRowIndexes([chosen], byExtendingSelection: false) }
        resized()
    }
    override func keyDown(with event: NSEvent) {
        let picks = [.carriageReturn, .enter].contains(event.specialKey) || event.charactersIgnoringModifiers == " "
        if picks { choose(selectedRow) } else { super.keyDown(with: event) }
    }
    override func cancelOperation(_ sender: Any?) { window?.cancelOperation(sender) }
    /// An item's own keys pick it while the menu is up.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let held = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let match = rows.firstIndex {
            !$0.keyEquivalent.isEmpty && $0.keyEquivalent == event.charactersIgnoringModifiers
                && $0.keyEquivalentModifierMask == held
        }
        guard let match else { return super.performKeyEquivalent(with: event) }
        choose(match)
        return true
    }
}

extension NSMenuItem {
    /// The picture a menu shows for the item: macOS 27's leave out those an item doesn't ask for (`show`).
    fileprivate var shownImage: NSImage? {
        #if compiler(>=6.4)   // the macOS 27 SDK
            if #available(macOS 27, *), preferredImageVisibility != .visible { return nil }
        #endif
        return image
    }
}

/// An item's row: its check mark, its picture, its words, and its keys or its badge at the end. The mark and the
/// picture have a column only in a menu that has some.
@MainActor
final class MenuCardCell: NSStackView {
    init(_ item: NSMenuItem, marks: Bool, pictures: Bool, depth: Int) {
        super.init(frame: .zero)
        let state = [.on: "checkmark", .mixed: "minus"][item.state] as String?
        let mark = Self.slot(state.map { .symbol($0, size: Metrics.mark) }, .labelColor)
        let picture = Self.slot(item.shownImage, .secondaryLabelColor)
        let words = NSTextField.label(item.title, font: .menuFont(ofSize: 0))
        if let title = item.attributedTitle { words.attributedStringValue = title }
        if #available(macOS 14.4, *), let line = item.subtitle, !line.isEmpty {
            words.attributedStringValue = NSMenuItem.titleWithNote(
                item.title, note: line, column: NSMenuItem.noteColumn([item.title]))
        }
        words.lineBreakMode = .byTruncatingTail
        if !MenuCardList.picks(item) { words.textColor = .tertiaryLabelColor }
        let end =
            item.hasSubmenu
            ? Self.slot(.symbol("chevron.down", size: Metrics.mark), .secondaryLabelColor)
            : NSTextField.label(Self.end(item), font: .menuFont(ofSize: 0), color: .tertiaryLabelColor)
        end.setContentCompressionResistancePriority(.required, for: .horizontal)
        words.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        let room = NSView()
        room.setContentHuggingPriority(.init(1), for: .horizontal)
        setViews((marks ? [mark] : []) + (pictures ? [picture] : []) + [words, room, end], in: .leading)
        spacing = Metrics.gap
        edgeInsets = NSEdgeInsets(
            top: 0, left: Metrics.inset + CGFloat(depth) * Metrics.indentStep, bottom: 0, right: Metrics.inset)
        toolTip = item.toolTip
        setAccessibilityElement(true)
        setAccessibilityRole(.menuItem)
        setAccessibilityLabel(words.stringValue.replacingOccurrences(of: "\t", with: ", "))
        setAccessibilityEnabled(MenuCardList.picks(item))
    }
    required init?(coder: NSCoder) { fatalError() }

    private static func slot(_ image: NSImage?, _ color: NSColor) -> NSImageView {
        let view = NSImageView()
        view.image = image
        view.contentTintColor = color
        view.widthAnchor.constraint(equalToConstant: Metrics.iconSlot).isActive = true
        return view
    }

    /// What stands at the row's end: its badge, else its keys.
    static func end(_ item: NSMenuItem) -> String {
        guard let badge = item.badge else { return keys(item) }
        return badge.stringValue ?? "\(badge.itemCount)"
    }

    private static let named = [
        "\u{8}": "⌫", "\u{7f}": "⌫", "\r": "↩", "\u{1b}": "⎋", "\t": "⇥", " ": "␣", "\u{f700}": "↑", "\u{f701}": "↓",
        "\u{f702}": "←", "\u{f703}": "→"
    ]
    static func keys(_ item: NSMenuItem) -> String {
        guard !item.keyEquivalent.isEmpty else { return "" }
        let held: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return held.filter { item.keyEquivalentModifierMask.contains($0.0) }.map(\.1).joined()
            + (named[item.keyEquivalent] ?? item.keyEquivalent.uppercased())
    }
}
