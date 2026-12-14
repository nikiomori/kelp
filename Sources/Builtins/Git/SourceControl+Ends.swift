// Following a cut line in the graph: a click on its end takes the list to its other end.
import AppKit
import Core
import DesignKit
import KelpKit

extension SourceControlController {
    /// The graph takes a plain click on the end of a cut line for itself, before the list selects the row.
    func followEnds() {
        graphOutline.onMouseDown = { [weak self] event in
            guard let self, event.clickCount == 1,
                event.modifierFlags.isDisjoint(with: [.command, .shift, .option, .control])
            else { return false }
            let point = graphOutline.convert(event.locationInWindow, from: nil), row = graphOutline.row(at: point)
            guard row >= 0, case .commit(let index)? = (graphOutline.item(atRow: row) as? Node)?.kind,
                let cell = graphOutline.view(atColumn: 0, row: row, makeIfNecessary: false) as? CommitCell,
                let end = cell.end(at: cell.convert(point, from: graphOutline))
            else { return false }
            return follow(end: end, of: index, under: point.y)
        }
    }

    /// The row the list was at when it last followed a line to this commit, so a click here leads back there.
    private func cameFrom(_ index: Int) -> Int? {
        lastJump.flatMap { $0.to == commits[index].hash ? jumps.row(of: $0.from) : nil }
    }

    private func end(_ place: Int, of hash: String) -> (row: Int, end: CutEnd)? {
        guard let row = jumps.row(of: hash), commits[row].ends.indices.contains(place) else { return nil }
        return (row, commits[row].ends[place])
    }

    func endWords(_ place: Int, of hash: String) -> String? {
        end(place, of: hash).flatMap { jumps.words(row: $0.row, end: $0.end, cameFrom: cameFrom($0.row)) }
    }

    func endFollows(_ place: Int, of hash: String) -> Bool {
        end(place, of: hash).map { jumps.target(row: $0.row, end: $0.end) != nil } ?? false
    }

    /// Takes the list to the other end of a line cut at `commits[index]`: that end comes to where the pointer is
    /// (`pointer`, down the list; its middle without one) as far as the list can scroll, and its row is lit for a
    /// moment. False, and nothing moves, when the other end isn't among the commits loaded.
    @discardableResult
    func follow(end place: Int, of index: Int, under pointer: CGFloat? = nil) -> Bool {
        guard commits.indices.contains(index), commits[index].ends.indices.contains(place) else { return false }
        let end = commits[index].ends[place]
        guard let target = jumps.target(row: index, end: end, cameFrom: cameFrom(index)),
            let row = (0..<graphOutline.numberOfRows).first(where: {
                if case .commit(target)? = (graphOutline.item(atRow: $0) as? Node)?.kind { true } else { false }
            }), let clip = graphOutline.enclosingScrollView?.contentView
        else { return false }
        // The end that leads back is the one to bring under the pointer: a second click there returns.
        let back = jumps.endBack(from: index, end: end, at: target).map { commits[target].ends[$0].down } ?? !end.down
        card.close()
        if view.window != nil { graphOutline.crossfade(Motion.base) }
        var bounds = clip.bounds
        bounds.origin.y += graphOutline.rect(ofRow: row).minY + GraphView.anchor(down: back) - (pointer ?? bounds.midY)
        clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
        graphOutline.enclosingScrollView?.reflectScrolledClipView(clip)
        (graphOutline.rowView(atRow: row, makeIfNecessary: true) as? ListRowView)?.flash()
        lastJump = (commits[index].hash, commits[target].hash)
        return true
    }
}
