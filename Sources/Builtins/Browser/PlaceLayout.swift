// Where each part of the browser's list stands, and where a tab or a folder dragged over it would go.
import AppKit
import DesignKit

@MainActor
struct PlaceLayout {
    enum Part: Hashable {
        case tab(String), folder(String), newTab
        /// The plate two tabs side by side stand on, by the left one's id.
        case pair(String)
        /// The line under what stays, a private space's heading, and where a first tile can be dropped.
        case line, heading, firstTile
        /// Where what is dragged would stand.
        case landing
    }
    private(set) var frames: [Part: NSRect] = [:]
    private(set) var height: CGFloat = 0
    private let tabs: PlaceTabs, lifted: String?, others: Set<String>
    private var tilesEnd: CGFloat = 0, rows: CGFloat = 0
    private let inset = Metrics.gapWide, line = TextSize.of(Metrics.rowSection)
    /// How much of a folder's name, at its top and its bottom, stands for the place over it and under it.
    private static let edge = 0.2

    /// `lifted` is the tab or the folder that is dragged: its place stays open for it. The `others` dragged with it
    /// have none until it's let go. `opensTop`: it was at the top of the list, where the first tile and the first
    /// pinned row get their room.
    init(
        _ tabs: PlaceTabs, width: CGFloat, isPrivate: Bool = false, lifted: String? = nil, others: Set<String> = [],
        opensTop: Bool = false
    ) {
        (self.tabs, self.lifted, self.others) = (tabs, lifted, others)
        let shown = Set(tabs.shown(with: lifted).map(\.id))
        putTiles(width: width, opensTop: opensTop)
        height = tilesEnd == 0 ? 0 : tilesEnd + Metrics.gap
        for id in tabs.shelf where !others.contains(id) {
            guard tabs.group(id) != nil else {
                put(id, in: row(width))
                continue
            }
            frames[.folder(id)] = row(width)
            guard id != lifted else { continue }
            for page in standing(where: { $0.group == id && shown.contains($0.id) }) {
                put(page.id, in: row(width, step: Metrics.indentStep))
            }
        }
        if !frames.isEmpty || opensTop {
            height += Metrics.gapTight
            frames[.line] = NSRect(x: 2 * inset, y: height, width: width - 2 * inset, height: Metrics.hairline)
            height += Metrics.hairline + Metrics.gap
        }
        if isPrivate { frames[.heading] = row(width) }
        frames[.newTab] = row(width)
        for page in standing(where: \.loose) where !tabs.isNew(page) { put(page.id, in: row(width)) }
        if let lifted { frames[.landing] = place(of: lifted) }
    }

    private func standing(where holds: (PlaceTabs.Page) -> Bool) -> [PlaceTabs.Page] {
        tabs.leads(where: holds).filter { !others.contains($0.id) }
    }
    private mutating func row(_ width: CGFloat, step: CGFloat = 0) -> NSRect {
        defer { height += line + Metrics.lineGap }
        return NSRect(x: inset + step, y: height, width: width - step, height: line)
    }
    /// The tiles share the width of the list, four or so in a row.
    private mutating func putTiles(width: CGFloat, opensTop: Bool) {
        let tiles = standing(where: \.tile), gap = Metrics.gap, high = Metrics.rowCard
        guard !tiles.isEmpty else {
            guard opensTop, let page = tabs[lifted], page.address != PlaceTabs.blank else { return }
            frames[.firstTile] = NSRect(x: inset, y: 0, width: width, height: high)
            tilesEnd = high + gap
            return
        }
        let most = max(Int((width + gap) / (Metrics.settingField / 5 + gap)), 1), across = min(tiles.count, most)
        let wide = (width - CGFloat(across - 1) * gap) / CGFloat(across)
        for (at, tile) in tiles.enumerated() {
            let place = NSPoint(x: inset + CGFloat(at % across) * (wide + gap), y: CGFloat(at / across) * (high + gap))
            put(tile.id, in: NSRect(origin: place, size: NSSize(width: wide, height: high)))
            tilesEnd = place.y + high + gap
        }
    }
    private mutating func put(_ id: String, in place: NSRect) {
        let unit = tabs.unit(id)
        guard unit.count > 1 else { return frames[.tab(id)] = place }
        frames[.pair(id)] = place
        for (tab, half) in zip(unit, Self.parts(unit.count, of: place)) { frames[.tab(tab)] = half }
    }
    /// Tabs shown together on their plate, the same distance from its edges and from each other.
    static func parts(_ count: Int, of place: NSRect) -> [NSRect] {
        let gap = Metrics.iconGap, inside = place.insetBy(dx: gap, dy: gap)
        let wide = (inside.width - gap * CGFloat(count - 1)) / CGFloat(count)
        return (0..<count).map {
            NSRect(x: inside.minX + CGFloat($0) * (wide + gap), y: inside.minY, width: wide, height: inside.height)
        }
    }

    /// The place of a tab, with the one beside it, or of a folder's name. An empty one's is New Tab.
    func place(of id: String) -> NSRect? {
        let lead = tabs.unit(id)[0]
        return frames[.folder(id)] ?? frames[.pair(lead)] ?? frames[.tab(lead)]
            ?? tabs[id].flatMap { tabs.isNew($0) ? frames[.newTab] : nil }
    }

    // MARK: dragging

    /// Whether something dragged there is at the top of a list that has no tiles.
    func isTop(_ point: NSPoint) -> Bool { tilesEnd == 0 && point.y < line / 2 }

    /// Where what is dragged goes with its middle at `point`.
    func spot(at point: NSPoint) -> PlaceTabs.Spot {
        let lead = lifted.map { tabs.unit($0)[0] }, page = tabs[lead]
        func over(_ ids: [String]) -> Int {
            ids.filter { $0 != lead && (place(of: $0)?.midY ?? .infinity) < point.y }.count
        }
        if page != nil, point.y < tilesEnd {
            return .tile(
                tabs.leads(where: \.tile).filter { tile in
                    guard tile.id != lead, let place = place(of: tile.id) else { return false }
                    return place.maxY < point.y || place.minY <= point.y && place.midX < point.x
                }.count)
        }
        var at = 0
        for id in tabs.shelf where id != lead {
            guard let place = place(of: id) else { continue }
            guard let folder = tabs.group(id) else {
                if point.y < place.midY { return .shelf(at) }
                at += 1
                continue
            }
            let inside = tabs.leads { $0.group == id && self.place(of: $0.id) != nil }.map(\.id)
            let end = inside.compactMap { self.place(of: $0)?.maxY }.max() ?? place.maxY
            if let page, folder.live == nil || page.group == id {
                let edge = place.height * Self.edge
                if point.y < place.minY + edge { return .shelf(at) }
                if point.y < max(place.maxY - edge, end) {
                    return .folder(id, folder.folded ? PlaceTabs.Spot.last : over(inside))
                }
            } else if point.y < (place.minY + end) / 2 {
                return .shelf(at)
            }
            at += 1
        }
        guard page != nil, point.y >= frames[.line]?.midY ?? -.infinity else { return .shelf(at) }
        // An empty tab stands anywhere among them, and isn't seen there.
        let loose = standing(where: \.loose).filter { $0.id != lead }
        let next = loose.firstIndex { !tabs.isNew($0) && (place(of: $0.id)?.midY ?? .infinity) >= point.y }
        return .loose(next ?? loose.count)
    }
}
