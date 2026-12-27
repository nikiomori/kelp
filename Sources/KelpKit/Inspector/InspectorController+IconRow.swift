// The inspector's icon row: which icons fold into the » menu, the row's right-click menu, and moving an icon.
import AppKit
import Core
import DesignKit
import SwiftUI

extension InspectorController {
    /// The registry's panels in the icon row's order: as the user dragged them, and the ones the saved order doesn't
    /// name yet after those, in the registry's order. The web pages' tabs come first until they are dragged.
    static func ordered(_ app: AppModel) -> [PanelSpec] {
        let order = app.settings[SettingKeys.panelOrder]
        func rank(_ entry: (offset: Int, element: PanelSpec)) -> (Int, Int) {
            let unnamed = entry.element.role == .pages ? -1 : Int.max
            return (order.firstIndex(of: entry.element.id) ?? unnamed, entry.offset)
        }
        return app.extensions.all.panels.enumerated().sorted { rank($0) < rank($1) }.map(\.element)
    }

    /// The panels that have an icon in the row, in its order. The View menu lists and numbers these, so ⌥⌘1 is the
    /// row's first icon whatever the user dragged or hid.
    static func shown(_ app: AppModel) -> [PanelSpec] {
        let hidden = Set(app.settings[SettingKeys.hiddenPanels] ?? [])
        return ordered(app).filter { !hidden.contains($0.id) }
    }

    static func size(_ button: NSButton) {
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: Metrics.segment.width),
            button.heightAnchor.constraint(equalToConstant: Metrics.segment.height)
        ])
    }

    /// How far past half the glyph's width a badge starts: at 1 pt the branch's right node touched the number.
    private static let badgeStart = Metrics.segmentPoint / 2 + 3

    /// The room between a column's icons and the window's edge: enough for the widest count, "99+", beside its glyph at
    /// this text size. It doesn't follow the count, so the icons don't move when it passes 99.
    static var columnEdge: CGFloat {
        let widest = CountCapsule(.icon)
        widest.text = CountCapsule.text(.max)
        return max(Card.gap, badgeStart + widest.fittingSize.width + Metrics.iconGap - Metrics.segment.width / 2)
    }

    /// Pins a count badge past the top-right corner of the icon's glyph, clear of its strokes. Placed over the strokes,
    /// the badge hid a node of the branch symbol.
    func pin(_ countBadge: CountBadge, on button: NSButton) {
        countBadge.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(countBadge)
        let half = Metrics.segmentPoint / 2
        // In a row a badge too wide for its place moves left rather than onto the next icon, and ends 3 pt before that
        // icon's glyph.
        let start = countBadge.leadingAnchor.constraint(equalTo: button.centerXAnchor, constant: Self.badgeStart)
        start.priority = .defaultLow - 1   // gives way before the digits are cut off or the stack of icons stretches
        let nextGlyph = Metrics.iconGap + (Metrics.segment.width - Metrics.segmentPoint) / 2
        let beforeNext = countBadge.trailingAnchor.constraint(
            lessThanOrEqualTo: button.trailingAnchor, constant: nextGlyph - 3)
        beforeNext.isActive = selector.orientation == .horizontal
        countBadge.beforeNext = beforeNext
        NSLayoutConstraint.activate([
            start,
            countBadge.centerYAnchor.constraint(equalTo: button.centerYAnchor, constant: Metrics.iconGap - half - 1)
        ])
    }

    /// The first list of a panel that can take the keys.
    static func list(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table.isHiddenOrHasHiddenAncestor ? nil : table }
        for sub in view.subviews { if let found = list(in: sub) { return found } }
        return nil
    }

    /// Answers a key that a panel's list passed on. Return does what a click on the selected row does (or a
    /// double-click, in a list where only that acts), and Esc gives the keys back to the tab.
    func answer(_ event: NSEvent) -> Bool {
        guard let list = view.window?.firstResponder as? NSTableView, list.isDescendant(of: view) else { return false }
        switch event.keyCode {
        case 53: cancelOperation(nil)
        case 36, 76:
            guard list.selectedRow >= 0, let action = list.action ?? list.doubleAction else { return false }
            NSApp.sendAction(action, to: list.target, from: list)
        default: return false
        }
        return true
    }

    /// Keeps as many icons in the row as the inspector's width holds, in the row's order, and puts the rest into the »
    /// menu. The shown panel's icon stays in the row (taking the last slot if it would have folded), so the row always
    /// shows which panel is open.
    func fold() {
        let hidden = Set(app.settings[SettingKeys.hiddenPanels] ?? [])
        let current = panels.firstIndex { $0.id == shown?.id }
        let order = selector.arrangedSubviews.compactMap { v in buttons.firstIndex { $0 === v } }
            .filter { !hidden.contains(panels[$0].id) }
        let column = selector.orientation == .vertical
        let length = column ? view.bounds.height - WindowBar.height : view.bounds.width - Card.gap - gutter
        let room = length - 2 * Metrics.insetTrailing - Metrics.iconGap
        let fits = max(1, Int(room / ((column ? Metrics.segment.height : Metrics.segment.width) + Metrics.iconGap)))
        var shown = order
        if order.count > fits {
            shown = Array(order.prefix(fits - 1))   // the last slot goes to the »
            if let current, !shown.contains(current) {
                if shown.isEmpty { shown = [current] } else { shown[shown.count - 1] = current }
            }
        }
        let next = order.filter { !shown.contains($0) }
        if more.isHidden != next.isEmpty { more.isHidden = next.isEmpty }
        for (index, button) in buttons.enumerated() {
            let off = !shown.contains(index)
            if button.isHidden != off { button.isHidden = off }
        }
        if next != folded {
            folded = next
            more.toolTip =
                next.isEmpty
                ? nil : String(localized: "More Panels: \(next.map { loc(panels[$0].title) }.joined(separator: ", "))")
            showCounts()
        }
        measureSites()
    }

    /// Shows each panel's mark on its icon, and says it in the icon's tooltip.
    func showCounts() {
        let onScreen = view.window != nil && !view.isHiddenOrHasHiddenAncestor
        var folds: [PanelBadge] = []
        for (index, panel) in panels.enumerated() where counts.indices.contains(index) {
            var badge = panel.badge?()
            if let dot = badge, dot.count == 0 {
                if onScreen, !isClosed, panel.id == app.workbench.inspectorPanel { seen[panel.id] = dot.key }
                if seen[panel.id] == dot.key { badge = nil }
            }
            counts[index].badge = badge
            if let badge, folded.contains(index) { folds.append(badge) }
            // The tooltip and VoiceOver say the badge with the name: its words, its number, or that the panel has
            // something new.
            let said = badge.map { $0.words ?? ($0.count > 0 ? "\($0.count)" : String(localized: "Has changes")) }
            buttons[index].toolTip =
                badge.map {
                    $0.count > 0 && $0.words == nil
                        ? "\(loc(panel.title)) (\($0.count))" : "\(loc(panel.title)) — \(said ?? "")"
                } ?? loc(panel.title)
            buttons[index].setAccessibilityLabel([loc(panel.title), said].compactMap(\.self).joined(separator: ", "))
        }
        // The » shows a dot when a folded panel has a badge, and the dot is red if any of those badges is an alert.
        moreBadge.badge = folds.isEmpty ? nil : PanelBadge(alert: folds.contains(where: \.alert))
    }

    @objc func selected(_ sender: Any) {
        guard let tag = (sender as? NSButton)?.tag ?? (sender as? NSMenuItem)?.tag, panels.indices.contains(tag) else {
            return
        }
        // A second click closes the panel, where the icons have a column to stay in.
        let closes = app.workbench.hasIconColumn && !isClosed && shown?.id == panels[tag].id
        app.workbench.inspectorPanel = panels[tag].id
        app.workbench.setPanel(open: !closes)
        showSelected()   // a click on the shown panel's icon keeps its state on
    }

    @objc func showMore(_ button: NSButton) { showMore(byHover: false) }

    /// Shows the » menu of folded panels. Opened by a click, the menu stays until the next click; opened by the pointer
    /// resting on the », it closes when the pointer leaves.
    func showMore(byHover: Bool) {
        let menu = NSMenu()
        for index in folded {
            let panel = panels[index],
                item = NSMenuItem(title: loc(panel.title), action: #selector(selected(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.show(.symbol(panel.icon, loc(panel.title)))   // macOS 27 hides an item's image unless asked
            if let badge = panel.badge?(), badge.count > 0 { item.badge = NSMenuItemBadge(count: badge.count) }
            menu.addItem(item)
        }
        MenuCard.show(menu, below: more, closingWhenLeft: byHover)
    }

    /// Builds the row's right-click menu (on an icon or the band around it). It sets which icons show, where the row
    /// sits, and auto-hide.
    func rowMenu(_ event: NSEvent) -> NSMenu? {
        let point = view.convert(event.locationInWindow, from: nil)
        let band = view.bounds.height - WindowBar.height
        let settings = app.settings, column = settings[SettingKeys.inspectorIconsPosition] == "side"
        let onRow =
            column
            ? selector.superview.map { $0.convert(selector.frame, to: view).contains(point) } ?? false
            : (band - TabStrip.height(settings)...band).contains(point.y)
                || (selector.frame.minY...selector.frame.maxY).contains(point.y)
        guard onRow else { return nil }
        let hidden = Set(settings[SettingKeys.hiddenPanels] ?? []), menu = NSMenu()
        menu.addItem(.sectionHeader(title: String(localized: "Icons")))
        for panel in panels {
            menu.addItem(item(loc(panel.title), #selector(toggleIcon(_:)), panel.id, on: !hidden.contains(panel.id)))
        }
        let at = settings[SettingKeys.inspectorIconsPosition]
        menu.addItem(.sectionHeader(title: String(localized: "Position")))
        // The choices named as Settings names them (Beside the Tabs…), so the two places read the same.
        let names = Builtins.inspectorRows.first { $0.key == SettingKeys.inspectorIconsPosition.key }?.labels ?? [:]
        for edge in ["top", "bottom", "side"] {
            let choice = (SettingKeys.inspectorIconsPosition.key, edge)
            menu.addItem(item(names[edge] ?? loc(edge.capitalized), #selector(setChoice(_:)), choice, on: at == edge))
        }
        let side =
            ["left", "right"].contains(settings[SettingKeys.inspectorIcons])
            ? settings[SettingKeys.inspectorIcons] : "center"
        if !column {   // a column has no alignment
            menu.addItem(.sectionHeader(title: String(localized: "Alignment")))
            for alignment in ["left", "center", "right"] {
                let choice = (SettingKeys.inspectorIcons.key, alignment)
                menu.addItem(item(loc(alignment.capitalized), #selector(setChoice(_:)), choice, on: side == alignment))
            }
        }
        menu.addItem(.separator())
        menu.addSettingsLink(String(localized: "Inspector Settings…"), section: "appearance", group: "Inspector", app)
        return menu
    }

    private func item(_ title: String, _ action: Selector, _ value: Any?, on: Bool) -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: "")
        menuItem.target = self
        menuItem.representedObject = value
        menuItem.state = on ? .on : .off
        return menuItem
    }

    @objc private func toggleIcon(_ menuItem: NSMenuItem) {
        guard let id = menuItem.representedObject as? String else { return }
        var hidden = app.settings[SettingKeys.hiddenPanels] ?? []
        if let index = hidden.firstIndex(of: id) { hidden.remove(at: index) } else { hidden.append(id) }
        app.settings.set(SettingKeys.hiddenPanels, hidden.isEmpty ? nil : hidden)
        // Hiding the shown panel's icon shows the first panel that still has one.
        let shown = panels.first { $0.id == app.workbench.inspectorPanel } ?? panels.first
        if shown?.id == id, hidden.contains(id), let next = panels.first(where: { !hidden.contains($0.id) }) {
            app.workbench.inspectorPanel = next.id
        }
    }

    @objc private func setChoice(_ menuItem: NSMenuItem) {
        guard let (key, v) = menuItem.representedObject as? (String, String) else { return }
        app.settings.set(key, .string(v))
    }

    /// Moves a dragged icon into the slot under the pointer (`p`, in the row's or column's coordinates); the other
    /// icons slide aside.
    func move(_ button: NSButton, to point: NSPoint) {
        var views = selector.arrangedSubviews
        views.removeAll { $0 === button || $0 === more }   // the » stays last
        let down = selector.isFlipped ? 1.0 : -1.0   // a column's next slot is further down
        let next = views.first { candidate in
            !candidate.isHidden
                && (selector.orientation == .vertical
                    ? (candidate.frame.midY - point.y) * down > 0 : candidate.frame.midX > point.x)
        }
        let index = next.flatMap { slot in views.firstIndex { $0 === slot } } ?? views.count
        guard selector.arrangedSubviews.firstIndex(of: button) != index else { return }
        selector.removeArrangedSubview(button)
        selector.insertArrangedSubview(button, at: index)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.duration(Motion.fast)
            ctx.allowsImplicitAnimation = true
            selector.layoutSubtreeIfNeeded()
        }
    }

    func saveOrder() {
        let order = selector.arrangedSubviews.compactMap { v in buttons.firstIndex { $0 === v }.map { panels[$0].id } }
        app.settings.set(SettingKeys.panelOrder, order)
    }
}
