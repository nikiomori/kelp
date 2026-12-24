// The list on the browser's side: the pinned sites as tiles, the folders, and the other tabs under New Tab.
import AppKit
import DesignKit
import KelpKit

extension PlaceSidebar {
    func update() {
        let shown = place.tabs.shown, groups = place.tabs.groups, first = tabs.isEmpty, app = place.app
        let driven = BrowserMarks.driven(nil, app)
        for (id, tab) in tabs where !shown.contains(where: { $0.id == id }) {
            tab.removeFromSuperview()
            tabs[id] = nil
        }
        for page in shown {
            let tab = tabs[page.id] ?? made(page.id)
            tab.show(
                page, selected: page.id == place.tabs.front, icon: icon(page), live: place.live[page.id],
                mark: place.folders.mark(page))
            let by = driven[page.id], kind = by.flatMap { app.session($0.session)?.agent }
            tab.show(
                agent: by.flatMap { _ in app.catalog.icon(kind, size: Metrics.iconSlot) },
                named: by.map { _ in String(localized: "\(app.catalog.name(kind)) has this page") }, hold: by?.hold)
        }
        for (id, name) in names where !groups.contains(where: { $0.id == id }) {
            name.removeFromSuperview()
            cards.removeValue(forKey: id)?.removeFromSuperview()
            names[id] = nil
        }
        for group in groups {
            let name = names[group.id] ?? GroupName()
            names[group.id] = name
            if name.superview == nil { list.addSubview(name) }
            let card = cards[group.id] ?? FillStack()
            cards[group.id] = card
            card.fill = .fillTint(Self.tint(group))
            card.layer?.cornerRadius = Metrics.radiusMD
            if card.superview == nil { list.addSubview(card, positioned: .below, relativeTo: nil) }
            let count = place.tabs.pages.filter { $0.group == group.id }.count
            name.show(group, count: count, tint: Self.tint(group), note: place.folders.note(group, count: count))
            name.onClick = { [weak self] in self?.place.tabs.change(group: group.id) { $0.folded.toggle() } }
            name.items = { [weak self] in self?.menu(of: group.id) }
        }
        needsLayout = true
        arrange(animated: !first)
    }

    private func icon(_ page: PlaceTabs.Page) -> NSImage {
        if let pull = place.folders.pull(page) { return .symbol(pull.symbol) }
        guard let site = SiteIcons.site(page.address) else { return .symbol("safari") }
        return SiteIcons.of(place.app).icon(page.address) ?? IconTile.site(site, size: Metrics.iconSlot)
    }

    private func made(_ id: String) -> PlaceTab {
        let tab = PlaceTab()
        tab.onPress = { [weak self] in
            guard let self else { return }
            pressedOver = place.tabs.front
            place.tabs.front = id
        }
        tab.onClose = { [weak self] in self?.place.finish(id) }
        tab.onSound = { [weak self] in self?.place.live[id]?.toggleSound() }
        tab.items = { [weak self] in self?.menu(for: id) }
        tab.onDrag = { [weak self, weak tab] event, ended in
            if let self, let tab { drag(tab, id, event, ended: ended) }
        }
        tabs[id] = tab
        list.addSubview(tab)
        return tab
    }

    /// The pinned sites in rows of tiles, then the folders with their tabs, New Tab, and the rest.
    func arrange(animated: Bool) {
        let inset = Metrics.gapWide, gap = Metrics.gap, width = scroll.contentSize.width - inset - Metrics.gapTight
        guard width > 0 else { return }
        var frames: [(NSView, NSRect)] = [], y: CGFloat = 0
        let pins = place.tabs.pages.filter(\.pinned).compactMap { tabs[$0.id] }
        let across = max(Int((width + gap) / (Metrics.settingField / 5 + gap)), 1)
        let tile = (width - CGFloat(across - 1) * gap) / CGFloat(across), high = Metrics.rowCard
        for (index, pin) in pins.enumerated() {
            let x = inset + CGFloat(index % across) * (tile + gap), row = CGFloat(index / across)
            frames.append((pin, NSRect(x: x, y: row * (high + gap), width: tile, height: high)))
            y = (row + 1) * (high + gap)
        }
        pinsEnd = y
        if y > 0 { y += gap }
        y = arrangeRows(from: y, width: width, into: &frames)
        list.setFrameSize(NSSize(width: scroll.contentSize.width, height: max(y, scroll.contentSize.height)))
        reveal(frames)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? Motion.duration(Motion.fast) : 0
            for (view, frame) in frames where view !== dragged.flatMap({ tabs[$0.id] }) && view.frame != frame {
                // A tab that just came stands in its place at once.
                if animated, view.frame.width > 0 { view.animator().frame = frame } else { view.frame = frame }
            }
        }
    }

    /// The folders, each on its colour while it's open, then New Tab and the tabs in no folder. Returns where they end.
    private func arrangeRows(from start: CGFloat, width: CGFloat, into frames: inout [(NSView, NSRect)]) -> CGFloat {
        let inset = Metrics.gapWide, line = TextSize.of(Metrics.rowSection), half = (width - Metrics.iconGap) / 2
        var y = start, placed: [(NSView, NSRect)] = []
        func put(_ view: NSView, in step: CGFloat = 0) {
            placed.append((view, NSRect(x: inset + step, y: y, width: width - step, height: line)))
            y += line + Metrics.lineGap
        }
        func put(_ pages: [PlaceTabs.Page], in step: CGFloat) {
            for page in pages {
                guard let tab = tabs[page.id] else { continue }
                // Two pages shown side by side are side by side here too.
                if let split = place.tabs.split(page.id), let left = tabs[split.left],
                    place.tabs.after(split.left) == split.right
                {
                    if split.right == page.id {
                        let first = placed.lastIndex { $0.0 === left }.map { placed[$0].1 } ?? .zero
                        placed.append((tab, first.offsetBy(dx: first.width + Metrics.iconGap, dy: 0)))
                    } else {
                        put(tab, in: step)
                        placed[placed.count - 1].1.size.width = half - step / 2
                    }
                } else {
                    put(tab, in: step)
                }
            }
        }
        let pages = place.tabs.pages.filter { !$0.pinned }
        func first(_ folder: PlaceTabs.Group) -> Int { pages.firstIndex { $0.group == folder.id } ?? -1 }
        let folders = place.tabs.groups.sorted { first($0) < first($1) }
        let isPrivate = place.all.isPrivate
        recentTitle.show(
            isPrivate ? String(localized: "Private Tabs") : String(localized: "Recent"), count: nil, open: nil)
        (foldersTitle.isHidden, recentTitle.isHidden) = (folders.isEmpty, folders.isEmpty && !isPrivate)
        if !folders.isEmpty { put(foldersTitle) }
        for folder in folders {
            let top = y, before = placed.count + 1
            names[folder.id].map { put($0) }
            put(pages.filter { $0.group == folder.id }, in: Metrics.indentStep)
            cards[folder.id]?.isHidden = placed.count <= before
            guard placed.count > before, let card = cards[folder.id] else { continue }
            placed.append((card, NSRect(x: inset, y: top, width: width, height: y - top - Metrics.lineGap)))
            y += Metrics.gap
        }
        if !recentTitle.isHidden { put(recentTitle) }
        put(newTab)
        put(pages.filter { $0.group == nil }, in: 0)
        frames += placed
        return y
    }

    /// Scrolls to the tab that came in front, where it will stand. A list that fits stays at its top.
    private func reveal(_ frames: [(NSView, NSRect)]) {
        let clip = scroll.contentView
        scroll.verticalScrollElasticity = list.frame.height > clip.bounds.height ? .automatic : .none
        clip.scroll(to: clip.constrainBoundsRect(clip.bounds).origin)
        guard dragged == nil, let front = place.tabs.front, front != revealed,
            let frame = frames.first(where: { $0.0 === tabs[front] })?.1
        else { return }
        revealed = front
        list.scrollToVisible(frame)
        scroll.reflectScrolledClipView(clip)
    }

    /// The tab goes with the pointer and the others make room. Over the pinned sites it is pinned, and a pinned one
    /// taken out of them is a tab again.
    private func drag(_ tab: PlaceTab, _ id: String, _ event: NSEvent, ended: Bool) {
        let at = list.convert(event.locationInWindow, from: nil)
        let over = place.pages.convert(event.locationInWindow, from: nil), pane = place.pages.bounds
        let half = pane.contains(over) && !peeking && pressedOver.map { $0 != id } == true ? over.x > pane.midX : nil
        place.pages.light(ended ? nil : half)
        if ended {
            dragged = nil
            if let half, let pressedOver { place.tabs.split(pressedOver, with: id, right: half) }
            return arrange(animated: true)
        }
        if dragged == nil {
            dragged = (id, NSPoint(x: at.x - tab.frame.minX, y: at.y - tab.frame.minY))
            list.addSubview(tab)   // over the others
        }
        guard let grip = dragged?.grip, let page = place.tabs[id] else { return }
        tab.frame.origin = NSPoint(x: page.pinned ? at.x - grip.x : tab.frame.minX, y: at.y - grip.y)
        guard half == nil else { return }
        let pinned = at.y < pinsEnd
        if pinned != page.pinned { place.tabs.pin(id, pinned) }
        let rest = place.tabs.pages.filter { $0.id != id }
        // Tabs of a folded group have no place of their own: the tab goes after the whole group.
        let before = rest.lastIndex { other in
            guard other.pinned == pinned, let frame = tabs[other.id]?.frame else { return false }
            return pinned
                ? frame.maxY < at.y || frame.minY <= at.y && frame.midX < at.x
                : frame.midY < tab.frame.midY
        }
        place.tabs.move(id, to: before.map { $0 + 1 } ?? (pinned ? 0 : rest.filter(\.pinned).count))
    }
}
