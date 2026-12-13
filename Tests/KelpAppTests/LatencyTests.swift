import AppKit
import Core
import TestSupport
import Testing

@testable import BuiltinGit
@testable import BuiltinIssues
@testable import DesignKit
@testable import KelpKit

/// The latency rule's waits, made short: a wait shows past `patience` and stays `held`.
@MainActor private func shortWaits() {
    LoadingView.patience = 0.05
    LoadingView.held = 0.3
}
@MainActor private func usualWaits() {
    LoadingView.patience = 1
    LoadingView.held = 0.4
}

private enum LatentWork: CaseIterable { case quick, slow, holdsTheMainThread }

extension OneAtATime {
    /// Work behind a wait: quick work never shows it and comes back at once; slow work shows it past a second, and its
    /// answer comes only once the wait has stayed up its moment. An answer that comes while the wait's own turn is still
    /// due (the main thread was busy past the second) comes back at once too: the wait doesn't come up after it.
    @Test(arguments: LatentWork.allCases)
    fileprivate func aWaitAroundWorkShowsOnlyWhenSlowAndThenStays(_ work: LatentWork) async {
        shortWaits()
        defer { usualWaits() }
        var shown: Date?
        let answer = await whileSlow {
            shown = .now
        } during: {
            switch work {
            case .quick: break
            case .slow: _ = try? await waitFor(10) { shown != nil }
            case .holdsTheMainThread:
                await Task.yield()   // the wait starts counting its second
                usleep(150_000)
            }
            return 42
        }
        let answered = Date.now
        await Task.yield()   // a wait that would come up late has its turn first
        #expect(answer == 42)
        #expect((shown != nil) == (work == .slow))
        if let shown { #expect(answered.timeIntervalSince(shown) >= LoadingView.held - 0.01) }
    }

    /// An icon button at work: a quick click shows no spinner at all; a slow one shows it past a second and keeps it
    /// its moment after the work ends; a server's wait (`busyAtOnce`) shows it at once.
    @Test(arguments: [(false, false), (false, true), (true, false)])
    func anIconButtonsSpinnerFollowsTheLatencyRule(_ atOnce: Bool, _ slowWork: Bool) async throws {
        shortWaits()
        defer { usualWaits() }
        let button = IconButton(.symbol("arrow.clockwise"), tip: "Refresh") {}
        button.busyAtOnce = atOnce
        func spinning() -> Bool { button.subviews.contains { $0 is Spinner && !$0.isHidden } }
        button.busy = true
        #expect(spinning() == atOnce)
        let slow = atOnce || slowWork
        if slow { #expect(try await waitFor(10) { spinning() }) }
        button.busy = false
        #expect(spinning() == slow)   // a shown spinner stays its moment
        #expect(try await waitFor(10) { !spinning() })
    }

    /// An answer behind a wait: one that never showed gives way at once; one on screen stays its moment, then the
    /// answer is shown.
    @Test func anAnsweredWaitStaysItsMomentWhenShown() async throws {
        shortWaits()
        defer { usualWaits() }
        let wait = LoadingView()
        let window = onScreen(wait)
        defer { offScreen(window) }
        var shownAt: Date?
        #expect(!wait.answered { shownAt = .now })
        let asked = Date.now
        wait.show("Reading…")
        #expect(wait.answered { shownAt = .now })
        #expect(wait.answered { Issue.record("a second answer while it holds shows twice") })
        #expect(try await waitFor(10) { shownAt != nil })
        #expect(shownAt.map { $0.timeIntervalSince(asked) >= LoadingView.held - 0.01 } == true)
        #expect(!wait.showing)
    }

    /// A wait taken away for its answer: one on screen crossfades into what comes next (its own fade would be cut
    /// short); one that never showed changes nothing.
    @Test(arguments: [true, false])
    func aDismissedWaitCrossfadesOnlyWhenItShowed(_ shown: Bool) {
        let parent = NSView(), wait = LoadingView()
        let window = onScreen(wait, in: parent)
        defer { offScreen(window) }
        if shown { wait.show("Reading…") } else { wait.wait("Reading…") }
        wait.dismiss()
        #expect(wait.superview == nil)
        #expect((parent.layer?.animation(forKey: kCATransition) is CATransition) == shown)
    }

    /// Another source's read over the last one's "No Changes" waits in view: the empty state gives way, and the answer
    /// comes only after the wait has had its moment. Before, the old "No Changes" stood through the read.
    @Test func aDiffOfAnotherSourceWaitsOverTheLastOnesNoChanges() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let vc = DiffViewController(app: rig.app)
        rig.show(vc, 900, 700)
        vc.show(worktree: rig.workspace.id)
        await vc.load()
        #expect(vc.empty.showing)   // a clean tree: No Changes
        LoadingView.patience = 0
        LoadingView.held = 1
        defer { usualWaits() }
        vc.sourcePicked = .staged
        vc.loads.asking += 1   // as the source menu does
        let asked = Date.now
        await vc.load()
        #expect(Date.now.timeIntervalSince(asked) >= LoadingView.held - 0.01, "the read showed no wait")
        #expect(vc.empty.showing && !vc.loading.showing)
    }
}

extension OneAtATime {
    /// The symbols being read: the rows on screen stay until a second has gone by, then a heading with a spinner
    /// beside it takes their place, unless something else was typed meanwhile.
    @Test func readingSymbolsKeepsTheRowsAndThenShowsASpinner() {
        let q = QuickOpen(app: AppModel(builtins: []))
        q.build()
        q.field.stringValue = "@"
        let old = QuickOpen.Item(kind: "Symbol", icon: "number", title: "main", detail: "", action: {})
        q.setRows([old], grouped: false)
        let slow = q.readingSymbols()
        #expect(q.rows.count == 1 && q.rows.first?.isItem == true)   // kept until the wait is slow
        slow()
        guard case .heading(let heading)? = q.rows.first else {
            Issue.record("no heading")
            return
        }
        #expect(heading == QuickOpen.readingSymbols)
        func spinning(_ view: NSView?) -> Bool {
            guard let view else { return false }
            return (view is Spinner && !view.isHidden) || view.subviews.contains(where: spinning)
        }
        #expect(spinning(q.tableView(q.table, viewFor: nil, row: 0)))
        q.setRows([], grouped: false, heading: "No symbols")
        #expect(!spinning(q.tableView(q.table, viewFor: nil, row: 0)))
        q.field.stringValue = "@x"
        let stale = q.readingSymbols()
        q.field.stringValue = "@xy"
        q.setRows([old], grouped: false)
        stale()
        #expect(q.rows.first?.isItem == true)   // it was for what was typed before
    }
}

/// A step still being read waits with a spinner the size of the step marks, so the name beside it stands where the
/// steps' names will.
@MainActor @Test(arguments: [("completed", "success"), ("queued", nil), ("in_progress", nil)])
func aReadingStepsSpinnerIsAStepMarksSize(_ status: String, _ conclusion: String?) throws {
    func nameStart(_ mark: NSView) throws -> CGFloat {
        let cell = CIRow.line(mark, "Run swift test", font: .ui(TextSize.caption), color: .labelColor, right: nil).cell
        cell.frame = NSRect(x: 0, y: 0, width: 300, height: 24)
        cell.layoutSubtreeIfNeeded()
        let name = try #require(
            cell.subviews.first?.subviews.first { ($0 as? NSTextField)?.stringValue == "Run swift test" })
        return name.convert(name.bounds, to: cell).minX
    }
    let reading = CIRunLook.mark("reading", nil)
    #expect(reading is Spinner)
    #expect(try nameStart(reading) == nameStart(CIRunLook.mark(status, conclusion)))
}

/// Push says it runs with the ring in its capsule alone: a glow is for what calls you. How it ended still lights the
/// edge, green or red.
@MainActor
@Test(
    arguments: [
        (SplitPushButton.Work.running, nil), (.done, NSColor.systemGreen), (.failed, NSColor.systemRed), (.none, nil)
    ] as [(SplitPushButton.Work, NSColor?)])
func pushRunsWithoutAGlow(_ work: SplitPushButton.Work, _ glow: NSColor?) {
    let button = SplitPushButton(title: "Push", arrowTip: "")
    button.work = .running
    button.work = work
    #expect(button.glow.color == glow)
}
