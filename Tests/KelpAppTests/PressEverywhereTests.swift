import AppKit
import Testing

@testable import DesignKit
@testable import KelpKit

extension OneAtATime {
    /// A tab presses as every control does: held, it dips at once and stays dipped; let go, it springs back.
    @Test func aHeldTabDipsAtOnceAndSpringsBackWhenLetGo() throws {
        let tab = TabButton()
        let window = onScreen(tab)
        defer { offScreen(window) }
        tab.wantsLayer = true
        let middle = NSPoint(x: tab.bounds.midX, y: tab.bounds.midY)
        tab.mouseDown(with: mouse(.leftMouseDown, at: middle, in: tab))
        let dip = try #require(tab.layer?.animation(forKey: "press") as? CABasicAnimation)
        #expect(!dip.isRemovedOnCompletion)   // held while the button is down
        #expect((dip.toValue as? NSValue)?.caTransform3DValue.m11 == Motion.pressDip(tab.bounds.size))
        tab.mouseUp(with: mouse(.leftMouseUp, at: middle, in: tab))
        let spring = try #require(tab.layer?.animation(forKey: "press") as? CAKeyframeAnimation)
        #expect((spring.values?.last as? NSValue)?.caTransform3DValue.m11 == 1)
    }
}
