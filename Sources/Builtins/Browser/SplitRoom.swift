// How pages shown together share their room. As many of their columns stand open as the window has room for, and the
// others are strips in their places. Pages one above another are open together, or folded.
import AppKit
import KelpKit

extension PlaceTabs.Split {
    /// What there is to share.
    struct Room {
        var frame = NSRect.zero, gap: CGFloat = 0
        /// The columns that stand open. nil: all of them.
        var open: Set<Int>?
        /// How far the wall is pulled into the first open one. The others keep their width.
        var pull: CGFloat = 0
    }
    /// Where each page or its strip stands, in the order of `all`, which of them are open, and the edges to pull.
    struct Places {
        var pages: [NSRect] = [], open: [Bool] = [], edges: [Edge: NSRect] = [:]
    }

    private func open(in room: Room) -> [Int] { columns.indices.filter { room.open?.contains($0) ?? true } }

    /// The parts of the open columns, as they were put while just these stood open. Otherwise they are alike.
    private func shares(_ open: [Int]) -> [Double] {
        (sized ?? Array(columns.indices)) == open ? open.map { columns[$0].part } : open.map { _ in 1 }
    }
    private mutating func share(_ open: [Int], _ parts: [Double]) {
        let whole = parts.reduce(0, +)
        guard whole > 0 else { return }
        for (at, part) in zip(open, parts) { columns[at].part = part / whole }
        sized = open.count == columns.count ? nil : open
    }

    /// How wide each column is. None that is open is under its least while another has more than that.
    func widths(in room: Room) -> [CGFloat] {
        let open = open(in: room)
        var widths = columns.map { _ in PageRoom.strip }
        guard let first = open.first, let last = open.last else { return widths }
        let taken = room.gap * CGFloat(columns.count - 1) + PageRoom.strip * CGFloat(columns.count - open.count)
        let free = max(room.frame.width - taken, 0), parts = shares(open), whole = max(parts.reduce(0, +), 0.001)
        for (at, part) in zip(open, parts) { widths[at] = (free + room.pull) * part / whole }
        widths[first] -= room.pull
        // What one lacks comes from those that have more, by as much as each has.
        let least = min(PageRoom.least, free / CGFloat(open.count))
        let over = open.map { max(widths[$0] - least, 0) }, lacks = open.reduce(0) { $0 + max(least - widths[$1], 0) }
        let spare = max(over.reduce(0, +), 0.001)
        for (at, over) in zip(open, over) { widths[at] = (max(widths[at], least) - lacks * over / spare).rounded() }
        widths[last] = max(free - open.dropLast().reduce(0) { $0 + widths[$1] }, 0)
        return widths
    }

    /// How high each page of a column is.
    private func heights(_ cells: [Cell], _ height: CGFloat, _ gap: CGFloat) -> [CGFloat] {
        let free = max(height - gap * CGFloat(cells.count - 1), 0), whole = max(cells.reduce(0) { $0 + $1.part }, 0.001)
        var heights = cells.map { (free * CGFloat($0.part / whole)).rounded() }
        heights[cells.count - 1] = max(free - heights.dropLast().reduce(0, +), 0)
        return heights
    }

    func places(in room: Room) -> Places {
        let open = open(in: room), widths = widths(in: room), top = room.frame.minY, high = room.frame.height
        var places = Places(), x = room.frame.minX
        for (at, column) in columns.enumerated() {
            let isOpen = open.contains(at), wide = widths[at]
            if isOpen, open.contains(at + 1) {
                places.edges[.column(at)] = NSRect(x: x + wide, y: top, width: room.gap, height: high)
            }
            var y = top
            for (row, down) in heights(column.cells, high, room.gap).enumerated() {
                places.pages.append(NSRect(x: x, y: y, width: wide, height: down))
                places.open.append(isOpen)
                y += down + room.gap
                if isOpen, row < column.cells.count - 1 {
                    places.edges[.cell(at, row)] = NSRect(x: x, y: y - room.gap, width: wide, height: room.gap)
                }
            }
            x += wide + room.gap
        }
        return places
    }

    /// Moves an edge to a point of the room. Only what is beside it changes, and neither is squeezed away.
    mutating func move(_ edge: Edge, to point: NSPoint, in room: Room) {
        func put(_ sizes: inout [CGFloat], _ at: Int, _ place: CGFloat, least: (CGFloat) -> CGFloat) {
            let before = sizes[..<at].reduce(0, +) + room.gap * CGFloat(at) + room.gap / 2
            let both = sizes[at] + sizes[at + 1], least = least(both)
            sizes[at] = min(max(place - before, least), both - least)
            sizes[at + 1] = both - sizes[at]
        }
        switch edge {
        case .column(let at):
            let open = open(in: room)
            guard open.contains(at), open.contains(at + 1) else { return }
            var widths = widths(in: room)
            put(&widths, at, point.x - room.frame.minX) { min(PageRoom.least, $0 / 2) }
            widths[open[0]] += room.pull   // as it is with the wall in its own place
            share(open, open.map { Double(widths[$0]) })
        case .cell(let column, let at):
            guard columns.indices.contains(column), columns[column].cells.indices.contains(at + 1) else { return }
            var heights = heights(columns[column].cells, room.frame.height, room.gap)
            put(&heights, at, point.y - room.frame.minY) { $0 * 0.2 }
            let whole = max(heights.reduce(0, +), 0.001)
            for (row, high) in heights.enumerated() { columns[column].cells[row].part = Double(high / whole) }
        }
    }
    /// Gives what is at both sides of an edge the same again.
    mutating func even(_ edge: Edge, in room: Room) {
        switch edge {
        case .column(let at):
            let open = open(in: room)
            guard let index = open.firstIndex(of: at), open.indices.contains(index + 1) else { return }
            var parts = shares(open)
            let half = (parts[index] + parts[index + 1]) / 2
            (parts[index], parts[index + 1]) = (half, half)
            share(open, parts)
        case .cell(let column, let at):
            guard columns.indices.contains(column), columns[column].cells.indices.contains(at + 1) else { return }
            let half = (columns[column].cells[at].part + columns[column].cells[at + 1].part) / 2
            (columns[column].cells[at].part, columns[column].cells[at + 1].part) = (half, half)
        }
    }
}
