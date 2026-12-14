// Following a cut line in the graph: a click on an end's words takes the list to the commit they name.
import AppKit
import Core
import DesignKit
import KelpKit

extension SourceControlController {
    /// Reads what each commit's row says of its cut lines.
    func readEnds() {
        endLines = [:]
        for (index, commit) in commits.enumerated() where !commit.ends.isEmpty {
            endLines[commit.hash] = jumps.lines(row: index, cameFrom: cameFrom(index))
        }
    }

    /// The row the list was at when it last followed a line to this commit, which its words then name first.
    private func cameFrom(_ index: Int) -> Int? {
        lastJump.flatMap { $0.to == commits[index].hash ? jumps.row(of: $0.from) : nil }
    }

    /// A click on an end's words. One line goes to its other end; where several come to the commit, a menu under the
    /// words asks which.
    func follow(_ line: EndLine, of hash: String, from words: NSView) {
        let place = graphOutline.convert(NSPoint(x: 0, y: words.bounds.midY), from: words).y
        let choices = endChoices(line, of: hash, under: place)
        if choices.count == 1 { return choices[0].go() }
        let menu = NSMenu()
        for choice in choices { menu.add(choice.title, choice.go) }
        if !choices.isEmpty { words.popUpMenuBelow(menu) }
    }

    /// A commit an end leads to, with what takes the list there.
    typealias EndChoice = (title: String, go: @MainActor @Sendable () -> Void)
    func endChoices(_ line: EndLine, of hash: String, under place: CGFloat) -> [EndChoice] {
        guard let row = jumps.row(of: hash), commits[row].ends.indices.contains(line.end) else { return [] }
        let end = commits[row].ends[line.end]
        return jumps.targets(row: row, end: end, cameFrom: cameFrom(row)).map { target in
            let to = commits[target].hash
            return (commits[target].rowWords, { [weak self] in self?.go(from: hash, end, to: to, under: place) })
        }
    }

    /// Slides the list to the commit at the other end of a line. The words there that lead back come to `place` (down
    /// the list, where the clicked words are) as far as the list can scroll, so a second click returns, and the row is
    /// lit for a moment.
    private func go(from hash: String, _ end: CutEnd, to other: String, under place: CGFloat) {
        guard let from = jumps.row(of: hash), let target = jumps.row(of: other),
            let clip = graphOutline.enclosingScrollView?.contentView
        else { return }
        let pointer = place - clip.bounds.minY
        lastJump = (hash, other)
        rebuildGraph()   // the commit reached names the one left first
        card.close()
        guard let node = graphNodes[other], case let row = graphOutline.row(forItem: node), row >= 0 else { return }
        let back = jumps.endBack(from: from, end: end, at: target)
        let index = endLines[other]?.firstIndex { $0.end == back }
        let words =
            index.map { CommitCell.wordsAt($0, refs: commits[target].refs, remotes: remoteRefs) }
            ?? CommitCell.lineHeight / 2
        var bounds = clip.bounds
        bounds.origin.y = graphOutline.rect(ofRow: row).minY + words - pointer
        slide(clip, to: clip.constrainBoundsRect(bounds).origin) { [weak self] in
            guard let self, case let row = graphOutline.row(forItem: node), row >= 0 else { return }
            if let reached = graphOutline.rowView(atRow: row, makeIfNecessary: true) as? ListRowView { light(reached) }
        }
    }

    /// Scrolls the way the line goes, so it shows where the list went. A long way starts a screen before its end; under
    /// Reduce Motion the list is there at once.
    private func slide(_ clip: NSClipView, to origin: NSPoint, then done: @escaping @MainActor () -> Void) {
        let list = clip.enclosingScrollView
        func jump(_ y: CGFloat) {
            clip.scroll(to: NSPoint(x: origin.x, y: y))
            list?.reflectScrolledClipView(clip)
        }
        guard view.window != nil, !Motion.reduced else {
            jump(origin.y)
            return done()
        }
        let screen = clip.bounds.height, near = min(max(clip.bounds.minY, origin.y - screen), origin.y + screen)
        if near != clip.bounds.minY { jump(near) }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.fold
            context.timingFunction = Motion.soft
            clip.animator().setBoundsOrigin(origin)
        } completionHandler: {
            // AppKit calls it on the main thread.
            MainActor.assumeIsolated {
                list?.reflectScrolledClipView(clip)
                done()
            }
        }
    }
}
