import AppKit
import Core
import DesignKit
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinRun
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// The window's bar over the chats' half, beside a page.

/// Where there's no room for a button's words it shows its glyph alone, also once its words change.
@MainActor @Test func aButtonWithoutRoomShowsItsGlyphAlone() {
    let button = TextButton("With a Page", symbol: "plus") {}, words = button.fittingSize.width, widths = button.widths
    button.isGlyph = true
    let glyph = button.fittingSize.width
    #expect(glyph < words / 2)
    #expect(button.widths == widths && (0...3).contains(widths.words - words))
    #expect(abs(widths.glyph - glyph) <= 4)   // a glyph's own size differs by screen, Retina or not
    button.title = "Only the Chat"
    #expect(button.imagePosition == .imageOnly && button.fittingSize.width == glyph)
    button.isGlyph = false
    #expect(button.fittingSize.width > words)
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct BarOverAHalf {
        /// Over a half of the window the names keep their room, and the search has what they leave.
        @Test(arguments: [1800, 1440, 1180] as [CGFloat]) func theBarKeepsTheNames(width: CGFloat) throws {
            let rig = try HalvesRig(width: width), bar = rig.main.bar
            defer { rig.end() }
            rig.see(.both)
            // Going back and forward in the window makes way for the names, and for the page's own beside it.
            #expect(bar.back.isHidden && bar.forward.isHidden)
            #expect(!bar.folder.isHidden && bar.folder.frame.width >= bar.folder.intrinsicContentSize.width)
            #expect(bar.search.frame.minX >= bar.context.frame.maxX && bar.tools.frame.maxX <= bar.bounds.maxX)
            #expect(bar.search.frame.maxX <= bar.tools.frame.minX && bar.search.frame.width >= bar.search.smallest)
        }

        /// At each step of a pull the bar is right at once: the names are cut only when all the rest gave way, the search
        /// is its glass or wide enough for its word, and what went doesn't come back while the half gets narrower.
        @Test(arguments: ["main", "a-branch-with-quite-a-long-name"])
        func theBarIsRightAtEachStepOfAPull(branch: String) async throws {
            let rig = try HalvesRig(width: 1440), bar = rig.main.bar, grip = rig.main.halves.grip
            defer { rig.end() }
            let info = BranchInfo(current: branch, head: "a", local: [branch], remote: [], merging: false)
            rig.app.land(GitEvent(worktree: rig.app.gitKey("a"), branches: info))
            rig.app.part { Runs(app: rig.app) }.state.found["a"] = .init(
                options: [
                    .init(id: "r", name: "run", command: "swift run", folder: "", source: "Package.swift", kind: "run")
                ], guess: "r")
            rig.see(.both)
            let run = try #require(bar.runParts.first as? RunChip)
            try await waitFor { !run.isHidden && bar.branch.title == branch }
            let start = grip.spot()
            var before = (width: CGFloat(0), gone: 0)
            grip.mouseDown(with: rig.hand.event(.leftMouseDown, start))
            for x in Array(stride(from: 820, to: 420, by: -19)) + Array(stride(from: 420, to: 820, by: 23)) as [CGFloat]
            {
                grip.mouseDragged(with: rig.hand.event(.leftMouseDragged, NSPoint(x: x, y: start.y)))
                rig.window.contentView?.layoutSubtreeIfNeeded()
                let search = bar.search.frame, width = bar.bounds.width
                let gone = [bar.extras.isHidden, bar.search.isSmall, run.frame.width < run.widest]
                    .prefix { $0 }.count
                let isWhole = bar.context.frame.width >= bar.context.fittingSize.width
                let hasBranch = !bar.branch.isHidden
                #expect(isWhole || gone == 3, "\(x): the names before the rest, \(gone) gone")
                #expect(hasBranch || gone == 3, "\(x): the branch before the rest, \(gone) gone")
                #expect(!hasBranch || bar.branch.frame.width > 40, "\(x): \(bar.branch.frame.width) of the branch")
                #expect(before.width == 0 || (width - before.width) * CGFloat(gone - before.gone) <= 0, "\(x)")
                #expect(
                    search.width == bar.search.smallest && bar.search.isSmall
                        || search.width >= WindowBar.searchNarrowest && !bar.search.isSmall,
                    "\(x): the search is \(search.width) wide")
                #expect(
                    bar.context.frame.maxX <= search.minX && search.maxX <= bar.tools.frame.minX
                        && bar.tools.frame.maxX <= width, "\(x): one over the other")
                before = (width, gone)
            }
            grip.mouseUp(with: rig.hand.event(.leftMouseUp, NSPoint(x: 820, y: start.y)))
        }
    }
}
