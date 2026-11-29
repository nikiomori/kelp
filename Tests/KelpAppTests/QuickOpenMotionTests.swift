import AppKit
import DesignKit
import TestSupport
import Testing

@testable import KelpKit

/// Quick Open comes in growing a little about its top as it fades in, and goes quicker, shrinking a little as it fades
/// out, and only then leaves the screen. Its field takes the keys at once, and opening it while it goes brings it back whole.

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
    func animation(_ key: String) -> CAAnimationGroup? { layer?.animation(forKey: key) as? CAAnimationGroup }
    func done() {
        open.panel.orderOut(nil)
        Motion.pinned = nil
    }
}

extension OneAtATime {
    /// What one of the panel's animations changes `keyPath` from and to.
    private func change(_ group: CAAnimationGroup?, _ keyPath: String) -> (from: Any?, to: Any?) {
        let change = group?.animations?.compactMap { $0 as? CABasicAnimation }.first { $0.keyPath == keyPath }
        return (change?.fromValue, change?.toValue)
    }
    private func scale(_ value: Any?) -> CGFloat? { (value as? NSValue)?.caTransform3DValue.m11 }
    private func points(_ curve: CAMediaTimingFunction?) -> [Float] {
        (0..<4).flatMap { index in
            var point: [Float] = [0, 0]
            curve?.getControlPoint(at: index, values: &point)
            return point
        }
    }

    @Test func quickOpenComesInGrowingAndFadingAndTakesTheKeysAtOnce() throws {
        let rig = Palette(reduced: false)
        defer { rig.done() }
        // The field has the keys as it shows. (The panel is made key too, but a test's app is never active, so
        // AppKit doesn't say so.)
        #expect(rig.open.panel.isVisible && rig.open.panel.firstResponder === rig.open.field.currentEditor())
        let come = try #require(rig.animation(NSWindow.comingIn))
        #expect(come.duration == Motion.appear)
        #expect(points(come.timingFunction) == points(Motion.soft))
        #expect(change(come, "opacity").from as? Float == 0 && change(come, "opacity").to as? Float == 1)
        #expect(scale(change(come, "transform").from) == Motion.comeScale)
        #expect(scale(change(come, "transform").to) == 1)
        #expect(rig.layer?.opacity == 1)   // the model is whole: only the animation shows it coming
    }

    @Test func quickOpenLeavesTheScreenOnlyOnceItHasFaded() async throws {
        let rig = Palette(reduced: false)
        defer { rig.done() }
        rig.open.hide()
        #expect(rig.open.panel.isVisible)
        let away = try #require(rig.animation(NSWindow.goingAway))
        #expect(away.duration == Motion.fast)
        #expect(change(away, "opacity").to as? Float == 0)
        #expect(scale(change(away, "transform").to) == Motion.goneScale)
        #expect(rig.animation(NSWindow.comingIn) == nil)
        #expect(try await waitFor(5) { !rig.open.panel.isVisible })
        // Away, it stays faded, so when it comes again it never shows whole before it comes in.
        #expect(change(rig.animation(NSWindow.goingAway), "opacity").to as? Float == 0)
        rig.open.present()
        #expect(rig.animation(NSWindow.goingAway) == nil)
        #expect(change(rig.animation(NSWindow.comingIn), "opacity").from as? Float == 0)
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
        rig.open.hide()
        rig.open.present()
        #expect(rig.animation(NSWindow.goingAway) == nil && rig.layer?.opacity == 1)
        #expect(change(rig.animation(NSWindow.comingIn), "opacity").to as? Float == 1)
        // Once it has come back in, longer than the fade would have taken to put it away.
        #expect(try await waitFor(5) { rig.animation(NSWindow.comingIn) == nil })
        #expect(rig.open.panel.isVisible)
        #expect(rig.animation(NSWindow.goingAway) == nil)
    }

    @Test func underReduceMotionQuickOpenShowsAndGoesAtOnce() {
        let rig = Palette(reduced: true)
        defer { rig.done() }
        #expect(rig.open.panel.isVisible && rig.open.panel.firstResponder === rig.open.field.currentEditor())
        #expect(rig.animation(NSWindow.comingIn) == nil)
        rig.open.hide()
        #expect(!rig.open.panel.isVisible)
    }

    /// The ⌃Tab switcher comes and goes the same way, over its window: it leaves the window only once it has faded,
    /// and brought back while it fades, it stays.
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
        defer {
            panel.orderOut(nil)
            window.orderOut(nil)
            Motion.pinned = nil
        }
        window.orderFront(nil)
        panel.floatIn()
        window.addChildWindow(panel, ordered: .above)
        #expect(panel.contentView?.layer?.animation(forKey: NSWindow.comingIn) != nil)
        panel.floatAway()
        #expect(panel.isGoingAway && panel.parent === window)
        panel.floatIn()   // back before it went
        #expect(!panel.isGoingAway && panel.contentView?.layer?.animation(forKey: NSWindow.comingIn) != nil)
        panel.floatAway()
        #expect(try await waitFor(5) { !panel.isVisible })
        #expect(panel.parent == nil)
    }
}
