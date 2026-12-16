import AppKit

/// How a squeezed strip shares its room among its tabs.
extension TabStrip {
    /// What a tab asks of the strip: its parts besides the title, its title's least and whole widths, the widths it
    /// may take, and a chat's shorter forms (`TabTitle.forms`).
    struct Need: Equatable {
        var parts: CGFloat
        var least: CGFloat
        var whole: CGFloat
        var span: ClosedRange<CGFloat>
        var forms: [CGFloat]?
    }

    /// The width each tab's title gets of `room`. Every title gets the same share, as much of it as it needs, never
    /// less than its least width; a chat's title then takes only its longest form that fits, and the room it leaves
    /// goes to the others, so a squeezed strip has no empty room after a title. Titles that all fit whole are whole.
    static func share(_ needs: [Need], room: CGFloat) -> [CGFloat] {
        func titles(_ share: CGFloat) -> [CGFloat] {
            needs.map { need in
                let room = min(need.whole, need.span.upperBound - need.parts, max(need.least, share))
                return need.forms?.first { $0 <= room } ?? room
            }
        }
        func total(_ share: CGFloat) -> CGFloat {
            zip(needs, titles(share)).reduce(0) { sum, tab in
                sum + min(max(tab.0.parts + tab.1, tab.0.span.lowerBound), tab.0.span.upperBound)
            }
        }
        var low: CGFloat = 0, high = needs.map(\.whole).max() ?? 0
        if total(high) <= room { return titles(high) }
        for _ in 0..<24 {
            let middle = (low + high) / 2
            if total(middle) <= room { low = middle } else { high = middle }
        }
        return spend(room - total(low), on: titles(low), needs: needs)
    }

    /// Gives what a share left over (a chat's next form was too wide for it) to a chat whose next form now fits, then
    /// evenly to titles cut with "…".
    private static func spend(_ left: CGFloat, on titles: [CGFloat], needs: [Need]) -> [CGFloat] {
        var titles = titles, left = max(left, 0)
        for index in needs.indices {
            guard let longer = needs[index].forms?.last(where: { $0 > titles[index] }),
                longer - titles[index] <= left, longer <= needs[index].span.upperBound - needs[index].parts
            else { continue }
            left -= longer - titles[index]
            titles[index] = longer
        }
        let cut = needs.indices.filter { needs[$0].forms == nil && titles[$0] < needs[$0].whole }
        for index in cut { titles[index] = min(needs[index].whole, titles[index] + left / CGFloat(cut.count)) }
        return titles
    }
}
