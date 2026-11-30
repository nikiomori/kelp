import AppKit
import DesignKit
import TestSupport
import Testing

@testable import KelpKit

/// Quick Open comes in growing a little about its top as its window fades in, shadow and all, and goes quicker,
/// shrinking a little as it fades out, and only then leaves the screen. Its field takes the keys at once, and opening it
/// while it goes brings it back whole.

/// A palette built and on screen (unseen, as every test's window is), with motion as `reduced` says until `done`.
@MainActor private final class Palette {
    let open = QuickOpen(app: AppModel(builtins: []))
    init(reduced: Bool) {
        _ = testHome
        _ = NSApplication.shared
        Motion.pinned = reduced
        open.build()
        open.present()
    }
    var layer: CALayer? { open.panel.contentView?.layer }
    func animation(_ key: String) -> CABasicAnimation? { layer?.animation(forKey: key) as? CABasicAnimation }
    var alpha: CGFloat { open.panel.alphaValue }
    func done() {
        open.panel.orderOut(nil)
        Motion.pinned = nil
    }
}

extension OneAtATime {
    private func scale(_ value: Any?) -> CGFloat? { (value as? NSValue)?.caTransform3DValue.m11 }
    private func points(_ curve: CAMediaTimingFunction?) -> [Float] {
        (0..<4).flatMap { index in
            var point: [Float] = [0, 0]
            curve?.getControlPoint(at: index, values: &point)
            return point
        }
    }

    @Test func quickOpenComesInGrowingAndFadingAndTakesTheKeysAtOnce() async throws {
        let rig = Palette(reduced: false)
        defer { rig.done() }
        // The field has the keys as it shows. (The panel is made key too, but a test's app is never active, so
        // AppKit doesn't say so.)
        #expect(rig.open.panel.isVisible && rig.open.panel.firstResponder === rig.open.field.currentEditor())
        let come = try #require(rig.animation(NSWindow.comingIn))
        #expect(come.duration == Motion.appear)
        #expect(points(come.timingFunction) == points(Motion.soft))
        #expect(scale(come.fromValue) == Motion.comeScale && scale(come.toValue) == 1)
        // The window fades, so its shadow comes with it, and the content isn't faded a second time.
        #expect(rig.alpha < 1 && rig.layer?.opacity == 1 && rig.layer?.animation(forKey: "opacity") == nil)
        #expect(try await waitFor(5) { rig.alpha == 1 })
    }

    @Test func quickOpenLeavesTheScreenOnlyOnceItHasFaded() async throws {
        let rig = Palette(reduced: false)
        defer { rig.done() }
        rig.open.panel.floatAway()
        #expect(rig.open.panel.isVisible)
        let away = try #require(rig.animation(NSWindow.goingAway))
        #expect(away.duration == Motion.fast && scale(away.toValue) == Motion.goneScale)
        #expect(rig.animation(NSWindow.comingIn) == nil)
        #expect(try await waitFor(5) { !rig.open.panel.isVisible })
        #expect(rig.alpha == 0)   // faded out before it left, and stays so, so it never shows whole as it comes again
        rig.open.present()
        #expect(rig.animation(NSWindow.goingAway) == nil && rig.alpha < 1)
        #expect(try await waitFor(5) { rig.alpha == 1 })
    }

    /// ⌘P (or ⇧⌘P) while it's up changes what it lists, and the panel stays as it is: it doesn't come in again.
    @Test func openingQuickOpenWhileItsUpLeavesItAsItIs() async throws {
        let rig = Palette(reduced: false)
        defer { rig.done() }
        #expect(try await waitFor(5) { rig.animation(NSWindow.comingIn) == nil })   // it has come in
        rig.open.present()
        #expect(rig.open.panel.isVisible && rig.animation(NSWindow.comingIn) == nil)
        #expect(rig.open.panel.firstResponder === rig.open.field.currentEditor())
    }

    @Test func openingQuickOpenWhileItFadesBringsItBackWhole() async throws {
        let rig = Palette(reduced: false)
        defer { rig.done() }
        #expect(try await waitFor(5) { rig.alpha == 1 })
        rig.open.panel.floatAway()
        rig.open.present()
        #expect(rig.animation(NSWindow.goingAway) == nil && rig.animation(NSWindow.comingIn) != nil)
        // Once it has come back in, which takes longer than the fade would have taken to put it away.
        #expect(try await waitFor(5) { rig.animation(NSWindow.comingIn) == nil && rig.alpha == 1 })
        #expect(rig.open.panel.isVisible)
        #expect(rig.animation(NSWindow.goingAway) == nil)
    }

    @Test func underReduceMotionQuickOpenShowsAndGoesAtOnce() {
        let rig = Palette(reduced: true)
        defer { rig.done() }
        #expect(rig.open.panel.isVisible && rig.open.panel.firstResponder === rig.open.field.currentEditor())
        #expect(rig.animation(NSWindow.comingIn) == nil && rig.alpha == 1)
        rig.open.panel.floatAway()
        #expect(!rig.open.panel.isVisible)
    }

    /// The ⌃Tab switcher comes and goes the same way, over its window: its window fades, shadow and all, it leaves the
    /// window only once it has faded, and brought back while it fades, it stays.
    @Test func aPanelOverAWindowLeavesItOnceItHasFaded() async throws {
        _ = NSApplication.shared
        Motion.pinned = false
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 80, height: 60), styleMask: [.borderless], backing: .buffered,
            defer: true)
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 40, height: 30), styleMask: [.borderless], backing: .buffered,
            defer: true)
        panel.contentView = NSView()
        panel.hasShadow = true
        defer {
            panel.orderOut(nil)
            window.orderOut(nil)
            Motion.pinned = nil
        }
        window.orderFront(nil)
        panel.floatIn()
        window.addChildWindow(panel, ordered: .above)
        #expect(panel.contentView?.layer?.animation(forKey: NSWindow.comingIn) != nil && panel.alphaValue < 1)
        #expect(try await waitFor(5) { panel.alphaValue == 1 })
        panel.floatAway()
        #expect(panel.isGoingAway && panel.parent === window)
        panel.floatIn()   // back before it went
        #expect(!panel.isGoingAway && panel.contentView?.layer?.animation(forKey: NSWindow.comingIn) != nil)
        panel.floatAway()
        #expect(try await waitFor(5) { !panel.isVisible })
        #expect(panel.parent == nil && panel.alphaValue == 0)
    }
}

extension OneAtATime {
    /// Quick Open is as tall as its rows, up to its tallest, past which the list scrolls; it grows and shrinks from its
    /// top edge, so the field never moves.
    @Test func quickOpenIsAsTallAsItsRowsAndItsFieldStaysPut() throws {
        let rig = Palette(reduced: true)
        defer { rig.done() }
        let open = rig.open, panel = open.panel!
        let scroll = try #require(open.table.enclosingScrollView)
        func fieldTop() -> CGFloat { panel.convertToScreen(open.field.convert(open.field.bounds, to: nil)).maxY }
        func rows(_ count: Int) -> [QuickOpen.Item] {
            (0..<count).map { QuickOpen.Item(kind: "File", icon: "", title: "file \($0)", detail: "", action: {}) }
        }
        open.setRows(rows(40), grouped: false)
        let top = panel.frame.maxY, field = fieldTop()
        #expect(panel.frame.height == QuickOpen.tallest)
        for count in [2, 0, 40, 2] {
            open.setRows(rows(count), grouped: false)
            panel.contentView?.layoutSubtreeIfNeeded()
            let list = count == 0 ? 0 : open.table.rect(ofRow: count - 1).maxY
            #expect(panel.frame.maxY == top && fieldTop() == field, "\(count) rows")
            if count < 40 {
                #expect(scroll.frame.height == list, "\(count) rows: all shown, nothing under them")
            } else {
                #expect(panel.frame.height == QuickOpen.tallest && scroll.frame.height < list)
            }
        }
    }
}
