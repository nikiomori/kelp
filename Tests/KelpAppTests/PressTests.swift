import AppKit
import SwiftUI
import TestSupport
import Testing

@testable import BuiltinBrowser
@testable import DesignKit
@testable import KelpKit

/// A mouse event at `point` in `view`, sent to its window.
@MainActor func mouse(_ type: NSEvent.EventType, at point: NSPoint, in view: NSView) -> NSEvent {
    NSEvent.mouseEvent(
        with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
        windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
}

/// The background `view` shows now, in its own appearance.
@MainActor private func fill(_ view: NSView) -> CGColor? { view.layer?.backgroundColor }
@MainActor private func resolved(_ color: NSColor?, in view: NSView) -> CGColor? {
    var cg: CGColor?
    view.effectiveAppearance.performAsCurrentDrawingAppearance { cg = color?.cgColor }
    return cg
}

/// The scale a press animation ends on, and how many steps it takes there.
@MainActor private func press(_ view: NSView) -> (end: CGFloat?, steps: Int, held: Bool)? {
    switch view.layer?.animation(forKey: "press") {
    case let dip as CABasicAnimation:
        return ((dip.toValue as? NSValue)?.caTransform3DValue.m11, 2, !dip.isRemovedOnCompletion)
    case let spring as CAKeyframeAnimation:
        return ((spring.values?.last as? NSValue)?.caTransform3DValue.m11, spring.values?.count ?? 0, false)
    default: return nil
    }
}

/// A control that counts its clicks.
@MainActor private final class Counted: PointerControl {
    var clicks = 0, holds = 0
    override func clicked() { clicks += 1 }
}

extension OneAtATime {
    /// One press everywhere: held, a button dips at once and stays dipped; let go, it springs back from there, a little
    /// past. The click that follows doesn't dip it again. A press with no hold (a key) dips and springs in one go.
    @Test func aHeldButtonDipsAtOnceAndSpringsBackWhenLetGo() {
        let button = PointerButton(title: "Fetch") {}
        let window = onScreen(button)
        defer { offScreen(window) }
        button.highlight(true)
        let dip = Motion.pressDip(button.bounds.size)
        #expect(press(button)?.held == true && press(button)?.end == dip)
        #expect(fill(button) == resolved(.fillSelected, in: button))   // darker at once, with the dip
        button.highlight(false)
        let spring = try? #require(press(button))
        #expect(spring?.held == false && spring?.end == 1 && spring?.steps == 3)
        _ = button.sendAction(button.action, to: button.target)
        #expect(press(button)?.steps == 3)   // still the spring, not a second dip
        button.layer?.removeAllAnimations()
        _ = button.sendAction(button.action, to: button.target)
        #expect(press(button)?.steps == 4)   // `pressBounce`
    }

    /// Under Reduce Motion a held button darkens at once and nothing moves.
    @Test func underReduceMotionAPressOnlyDarkens() {
        let button = PointerButton(title: "Fetch") {}
        let window = onScreen(button, reduced: true)
        defer { offScreen(window) }
        button.highlight(true)
        #expect(press(button) == nil && fill(button) == resolved(.fillSelected, in: button))
        button.highlight(false)
        #expect(press(button) == nil)
    }

    /// A drawn control does the same: held, it dips; let go on it, it springs back and acts; dragged off and let go
    /// there, it springs back and nothing happens.
    @Test(arguments: [(NSPoint(x: 20, y: 8), 1), (NSPoint(x: 300, y: 8), 0)])
    func aHeldControlSpringsBackWhereverItIsLetGo(up: NSPoint, clicks: Int) {
        let control = Counted()
        let window = onScreen(control)
        defer { offScreen(window) }
        control.mouseDown(with: mouse(.leftMouseDown, at: NSPoint(x: 20, y: 8), in: control))
        #expect(press(control)?.held == true)
        control.mouseDragged(with: mouse(.leftMouseDragged, at: up, in: control))
        control.mouseUp(with: mouse(.leftMouseUp, at: up, in: control))
        #expect(control.clicks == clicks)
        #expect(press(control)?.steps == 3 && press(control)?.end == 1)   // sprung back from the hold
        #expect(fill(control) == nil)   // lighter again
    }

    /// A button that does something of its own when held (Back lists its places) still clicks when let go at once on
    /// it, and does nothing let go off it. Held until `Motion.hold` runs out, it does its hold instead of the click,
    /// and the let-go after it does nothing more. The test steps the time itself (`Debounce.flush`).
    @Test(arguments: [
        (false, NSPoint(x: 20, y: 8), 1), (false, NSPoint(x: 300, y: 8), 0), (true, NSPoint(x: 20, y: 8), 0)
    ])
    func aHeldButtonDoesItsHoldInPlaceOfTheClick(held: Bool, up: NSPoint, clicks: Int) {
        let count = Counted()
        let button = PointerButton(title: "Back") { count.clicks += 1 }
        button.onHold = { count.holds += 1 }
        let window = onScreen(button)
        defer { offScreen(window) }
        button.mouseDown(with: mouse(.leftMouseDown, at: NSPoint(x: 20, y: 8), in: button))
        #expect(press(button)?.held == true)
        if held { button.holdTimer.flush() }
        button.mouseUp(with: mouse(.leftMouseUp, at: up, in: button))
        button.holdTimer.flush()   // the time running out after a let-go does nothing
        #expect(count.clicks == clicks && count.holds == (held ? 1 : 0))
        #expect(fill(button) == nil)   // lighter again
    }

    /// Under the pointer and held, a control goes a step past what it rests on: on the chosen grey (an option that is
    /// on, Design Mode) that is the pressed grey, not the grey it already shows. A disabled one doesn't answer.
    @Test(arguments: [
        (NSColor?.none, true, NSColor?.some(.fillHover)), (.fillRest, true, .fillHover),
        (.fillHover, true, .fillSelected),
        (.fillSelected, true, .fillPressed), (nil, false, nil)
    ])
    func underThePointerAControlGoesAStepPastItsRest(rest: NSColor?, enabled: Bool, hover: NSColor?) {
        let button = PointerButton(title: "Aa") {}, control = PointerControl()
        let window = onScreen(button, reduced: true)
        defer { offScreen(window) }
        window.contentView?.addSubview(control)
        control.frame = NSRect(x: 60, y: 10, width: 40, height: 16)
        for view in [button, control] as [NSControl] {
            (view as? PointerButton)?.restFill = rest
            (view as? PointerControl)?.restFill = rest
            view.isEnabled = enabled
            view.mouseEntered(with: mouse(.mouseMoved, at: .zero, in: view))
            #expect(fill(view) == resolved(hover, in: view), "\(type(of: view))")
        }
    }

    /// A control hidden under the pointer hears no exit; shown again, it comes back at rest, not grey.
    @Test func aControlShownAgainComesBackAtRest() {
        let button = PointerButton(title: "+") {}, control = PointerControl()
        let window = onScreen(button, reduced: true)
        defer { offScreen(window) }
        window.contentView?.addSubview(control)
        for view in [button, control] as [NSView] {
            view.mouseEntered(with: mouse(.mouseMoved, at: .zero, in: view))
            #expect(fill(view) != nil)
            view.isHidden = true
            view.isHidden = false
            #expect(fill(view) == nil, "\(type(of: view))")
        }
    }

    /// A button whose action opened a menu missed the pointer leaving it; once the action returns it looks where the
    /// pointer is (here, nowhere near the window) and loses its grey.
    @Test func aButtonLooksForThePointerAfterItsAction() {
        let button = PointerButton(title: "+") {}
        let window = onScreen(button, reduced: true)
        defer { offScreen(window) }
        window.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
        button.mouseEntered(with: mouse(.mouseMoved, at: .zero, in: button))
        #expect(fill(button) != nil)
        _ = button.sendAction(button.action, to: button.target)
        #expect(fill(button) == nil)
    }

    /// With Full Keyboard Access a drawn control is a stop for Tab, its ring follows its corners, and Space or Return
    /// presses it; another key goes on up the chain.
    @Test(arguments: [(" ", 1), ("\r", 1), ("a", 0)])
    func aKeyPressesAFocusedControl(key: String, clicks: Int) throws {
        let control = Counted()
        let window = onScreen(control)
        defer { offScreen(window) }
        #expect(control.acceptsFirstResponder == NSApp.isFullKeyboardAccessEnabled)
        #expect(control.focusRingMaskBounds == control.bounds)
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0))
        control.keyDown(with: event)
        #expect(control.clicks == clicks)
        control.isEnabled = false
        #expect(!control.acceptsFirstResponder)
    }

    /// A segment pressed and dragged off lightens, and darkens again back on it. Moving from one segment to the next,
    /// the grey of the one left fades where it was while the next one's comes in.
    @Test func aSegmentAnswersADragAndHandsItsGreyOn() throws {
        let control = CapsuleSegments(labels: ["One", "Two", "Three"], name: "Count")
        control.selectedSegment = 2
        let window = onScreen(control, reduced: true)
        defer { offScreen(window) }
        control.frame = NSRect(origin: NSPoint(x: 10, y: 10), size: control.intrinsicContentSize)
        control.layout()
        let rects = control.segmentRects()
        func greys() -> [NSRect] { control.subviews.filter { fill($0) != nil }.map(\.frame) }
        let first = NSPoint(x: rects[0].midX, y: rects[0].midY), second = NSPoint(x: rects[1].midX, y: rects[1].midY)
        control.mouseDown(with: mouse(.leftMouseDown, at: first, in: control))
        #expect(greys().contains(rects[0]))
        control.mouseDragged(with: mouse(.leftMouseDragged, at: NSPoint(x: -50, y: -50), in: control))
        #expect(!greys().contains(rects[0]))
        control.mouseDragged(with: mouse(.leftMouseDragged, at: first, in: control))
        #expect(greys().contains(rects[0]))
        control.mouseUp(with: mouse(.leftMouseUp, at: NSPoint(x: -50, y: -50), in: control))
        #expect(control.selectedSegment == 2)

        Motion.pinned = false
        control.mouseMoved(with: mouse(.mouseMoved, at: first, in: control))
        control.mouseMoved(with: mouse(.mouseMoved, at: second, in: control))
        let left = try #require(control.subviews.first { $0.frame == rects[0] })
        #expect(left.layer?.animation(forKey: "backgroundColor") != nil)   // still fading out
        #expect(control.subviews.contains { $0.frame == rects[1] && fill($0) != nil })
    }

    /// The find card's Done is a word button, as the options and arrows beside it are, not a push button.
    @Test func theFindCardsDoneIsAWordButton() {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let done = all(FindCard()).compactMap { $0 as? NSButton }.filter { $0.title == String(localized: "Done") }
        #expect(done.count == 1 && done.allSatisfy { $0 is TextButton })
    }

    /// SwiftUI's fold motion is the AppKit one, and none at all under Reduce Motion.
    @Test(arguments: [true, false])
    func aSwiftUIFoldFollowsReduceMotion(reduced: Bool) {
        Motion.pinned = reduced
        defer { Motion.pinned = nil }
        #expect((Animation.fold == nil) == reduced)
    }

    /// Design Mode is an icon button as its neighbours in the browser's bar are: the same plate, and on, it stays
    /// pressed in. VoiceOver hears its name, the tip being its help.
    @Test func designModeIsAnIconButtonAmongIconButtons() {
        let tab = BrowserTab(uri: "about:blank", app: AppModel())
        #expect(tab.designButton.plateSize == tab.recordButton.plateSize)
        #expect(tab.designButton.accessibilityLabel() == String(localized: "Design Mode"))
    }
}

/// Whether the keyboard's focus ring `control` draws (`drawFocusRingMask`) covers the pixel at `x`, `y`.
@MainActor private func ringCovers(_ control: NSView, _ x: Int, _ y: Int) throws -> Bool {
    let rep = try #require(
        NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(control.bounds.width), pixelsHigh: Int(control.bounds.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    control.drawFocusRingMask()
    NSGraphicsContext.restoreGraphicsState()
    return (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5
}

/// The Needs You capsule's focus ring is its rounded glass, not a square around it.
@MainActor @Test func theNeedsYouCapsulesFocusRingIsRound() throws {
    let summary = AgentSummary(app: AppModel(builtins: []))
    let capsule = try #require(
        summary.allSubviews(of: PointerControl.self).first { !($0 is SummarySegment) })
    capsule.frame = NSRect(x: 0, y: 0, width: 80, height: 24)
    #expect(try ringCovers(capsule, 40, 12))
    #expect(try !ringCovers(capsule, 0, 0))
}
