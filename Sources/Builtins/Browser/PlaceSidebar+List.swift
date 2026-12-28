// The list of the browser's tabs: the tiles, the pinned tabs and the folders, and the other tabs under New Tab. Where
// each stands: PlaceLayout.swift.
import AppKit
import DesignKit
import KelpKit

extension PlaceSidebar {
    func update() {
        if let lift, place.tabs[lift.id] == nil, place.tabs.group(lift.id) == nil { endDrag() }
        let listed = listed, shown = listed.shown(with: lift?.id), groups = listed.groups, first = tabs.isEmpty
        let here = Set(shown.map(\.id)), driven = BrowserMarks.driven(nil, place.app)
        for (id, tab) in tabs where !here.contains(id) {
            tab.removeFromSuperview()
            tabs[id] = nil
        }
        for page in shown { show(page, by: driven[page.id], on: tabs[page.id] ?? made(page.id)) }
        newTab.showNew(sight: listed[place.shownTab].map { listed.isNew($0) ? sight(of: $0.id) : .none } ?? .none)
        for (id, name) in names where !groups.contains(where: { $0.id == id }) {
            name.removeFromSuperview()
            names[id] = nil
        }
        for group in groups { show(group, on: names[group.id] ?? made(folder: group.id)) }
        let splits = listed.splits ?? []
        for (id, pair) in pairs where !splits.contains(where: { $0.lead == id }) {
            pair.removeFromSuperview()
            pairs[id] = nil
        }
        for split in splits {
            let pair = pairs[split.lead] ?? pairPlate()
            pairs[split.lead] = pair
            let lit = place.shownTab.map(split.all.contains) == true || place.picked.contains(split.lead)
            pair.fill = lit ? .fillHover : .fillRest
            if pair.superview == nil { list.addSubview(pair, positioned: .below, relativeTo: nil) }
        }
        showLifted()
        needsLayout = true
        arrange(animated: !first)
    }

    func show(_ page: PlaceTabs.Page, on tab: PlaceTab) {
        show(page, by: BrowserMarks.driven(nil, place.app)[page.id], on: tab)
    }
    /// The list hears of every tab's news, and a row that says what it said is left alone.
    private func show(_ page: PlaceTabs.Page, by: BrowserMarks.Driver?, on tab: PlaceTab) {
        let app = place.app, live = place.live[page.id], kind = by.flatMap { app.session($0.session)?.agent }
        let who = by.map { _ in String(localized: "\(app.catalog.name(kind)) has this page") }
        let look = PlaceTab.Look(
            page: page, paired: place.tabs.split(page.id) != nil,
            isFront: page.id == place.shownTab && app.workbench.inPlace, ending: place.ending(page.id),
            picked: place.picked.contains(place.tabs.unit(page.id)[0]),
            sight: tab.isUpright ? .none : sight(of: page.id), icon: icon(page), mark: place.folders.mark(page),
            sound: live?.sound, loads: live?.loading == true, watch: live?.pageWatch.state ?? .off,
            agent: who.flatMap { _ in app.catalog.icon(kind, size: Metrics.iconSlot) }, who: who, hold: by?.hold,
            hasCard: place.lookIn.page(page.id) != nil, isNamed: tab.naming != nil, font: .ui(TextSize.row))
        guard tab.look != look else { return }
        tab.look = look
        (tab.paired, tab.isFront, tab.ending, tab.picked) = (look.paired, look.isFront, look.ending, look.picked)
        tab.show(page, sight: look.sight, icon: look.icon, live: live, mark: look.mark)
        tab.show(look.watch)
        tab.show(agent: look.agent, named: who, hold: look.hold)
        if by == nil, look.watch == .off, look.hasCard { tab.toolTip = nil }   // the card says it
    }

    /// The tab the keys are in, and those that are only in sight: the chats have the keys, or a page beside it does.
    private func sight(of id: String) -> NameLine.Look {
        guard place.app.workbench.inPlace, let front = place.shownTab else { return .none }
        if id == front { return place.app.workbench.webHasKeys ? .solid : .dotted }
        return place.inSight.contains { $0 === place.live[id] } ? .dotted : .none
    }

    func show(_ folder: PlaceTabs.Group, on name: GroupName) {
        let count = place.tabs.pages.filter { $0.group == folder.id }.count
        name.show(
            folder, tint: Self.tint(folder), note: place.folders.note(folder, count: count),
            ending: place.ending(folder: folder.id))
    }

    func icon(_ page: PlaceTabs.Page) -> NSImage {
        if let pull = place.folders.pull(page) { return .symbol(pull.symbol) }
        if place.folders.isIssue(page) { return .symbol("smallcircle.filled.circle") }
        return SiteIcons.of(place.app).shown(page.address)
    }

    private func made(_ id: String) -> PlaceTab {
        let tab = PlaceTab()
        tab.onPress = { [weak self] in
            self?.place.lookIn.card.close()
            self?.press(id, $0)
        }
        tab.onHover = { [weak self, weak tab] in
            guard let tab else { return }
            tab.needsLayout = true
            self?.place.lookIn.point(at: id, $0, tab)
        }
        tab.onClick = { [weak self] in self?.place.choose(id) }
        tab.onClose = { [weak self] in self?.place.finish(id) }
        tab.onSound = { [weak self] in self?.place.live[id]?.toggleSound() }
        tab.onBack = { [weak self] in self?.place.goHome(id) }
        tab.items = { [weak self] in self?.menu(for: id) }
        tab.onDrag = { [weak self] in self?.drag(id, $0, ended: $1) }
        tabs[id] = tab
        list.addSubview(tab)
        return tab
    }
    private func made(folder id: String) -> GroupName {
        let name = GroupName()
        name.onClick = { [weak self] in self?.place.tabs.change(group: id) { $0.folded.toggle() } }
        name.onClose = { [weak self] in self?.place.finishFolder(id) }
        name.items = { [weak self] in self?.menu(of: id) }
        name.onDrag = { [weak self] in self?.drag(id, $0, ended: $1) }
        names[id] = name
        list.addSubview(name)
        return name
    }
    /// What two tabs shown side by side stand on.
    func pairPlate() -> FillStack {
        let plate = FillStack()
        plate.wantsLayer = true
        plate.layer?.cornerRadius = Metrics.radiusMD
        plate.layer?.cornerCurve = .continuous
        return plate
    }

    /// The tabs as the list shows them: what is dragged stands where it would go.
    var listed: PlaceTabs {
        var tabs = place.tabs
        if let lift, let spot = lift.spot { tabs.move(lift.ids, to: spot) }
        return tabs
    }
    /// Where everything on the list stands now.
    var places: PlaceLayout {
        PlaceLayout(
            listed, width: scroll.contentSize.width - 2 * Metrics.gapWide,
            isPrivate: place.all.isPrivate, lifted: lift?.id, others: lift?.others ?? [],
            opensTop: lift?.wasAtTop == true)
    }

    /// Puts each view in its place. What has none now (a dragged folder's tabs) isn't seen, and nor is the row whose
    /// copy goes with the pointer.
    func arrange(animated: Bool) {
        guard scroll.contentSize.width > 2 * Metrics.gapWide else { return }
        let layout = places, held = Set(lift?.ids.flatMap { [$0] + place.tabs.unit($0) } ?? [])
        var views: [(view: NSView, part: PlaceLayout.Part)] = [
            (line, .line), (heading, .heading), (newTab, .newTab), (firstTile, .firstTile), (landing, .landing)
        ]
        views += pairs.map { ($1, .pair($0)) }
        views += names.map { ($1, .folder($0)) }
        views += tabs.map { ($1, .tab($0)) }
        list.setFrameSize(
            NSSize(width: scroll.contentSize.width, height: max(layout.height, scroll.contentSize.height)))
        reveal(layout)
        for (view, part) in views {
            view.isHidden = layout.frames[part] == nil
            switch part {
            case .tab(let id), .folder(let id), .pair(let id): view.alphaValue = held.contains(id) ? 0 : 1
            default: break
            }
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? Motion.duration(Motion.fast) : 0
            for (view, part) in views {
                guard let frame = layout.frames[part], view.frame != frame else { continue }
                // What just came stands in its place at once.
                if animated, view.frame.width > 0 { view.animator().frame = frame } else { view.frame = frame }
            }
        }
    }

    /// Scrolls to the tab that came in front, where it will stand. A list that fits stays at its top.
    private func reveal(_ layout: PlaceLayout) {
        let clip = scroll.contentView
        scroll.verticalScrollElasticity = list.frame.height > clip.bounds.height ? .automatic : .none
        clip.scroll(to: clip.constrainBoundsRect(clip.bounds).origin)
        guard lift == nil, let front = place.tabs.front, front != revealed, let frame = layout.place(of: front)
        else { return }
        revealed = front
        list.scrollToVisible(frame)
        scroll.reflectScrolledClipView(clip)
    }
}
