import AppKit

/// The mouse as macOS gives it: what is under the pointer gets the press, and the drag and the release after it,
/// wherever they end. Not through the window's `sendEvent`: a test's window is never the active one, whose first click
/// only wakes it.
@MainActor struct Hand {
    let window: NSWindow
    private var root: NSView? { window.contentView?.superview }
    func hit(_ at: NSPoint) -> NSView? { root?.hitTest(at) }
    /// What is hit and all it stands in, to say in a failure.
    func chain(_ at: NSPoint) -> String {
        sequence(first: hit(at), next: { $0?.superview }).prefix { $0 != nil }
            .map { "\(type(of: $0!)) \($0!.frame)" }.joined(separator: " < ")
    }

    func event(
        _ type: NSEvent.EventType, _ at: NSPoint, clicks: Int = 1, _ keys: NSEvent.ModifierFlags = []
    ) -> NSEvent {
        NSEvent.mouseEvent(
            with: type, location: at, modifierFlags: keys, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)
            ?? NSEvent()
    }
    /// Clicks what is there, and says what it was. A button is clicked by its action: its own loop ends a test's run.
    @discardableResult func click(_ at: NSPoint, _ keys: NSEvent.ModifierFlags = []) -> NSView? {
        let view = hit(at)
        if let button = view as? NSButton {
            KelpAppTests.click(button)
        } else {
            view?.mouseDown(with: event(.leftMouseDown, at, keys))
            view?.mouseUp(with: event(.leftMouseUp, at, keys))
        }
        return view
    }
    /// Drags what is there, in steps as small as a hand's.
    func drag(_ from: NSPoint, _ to: NSPoint, steps: Int = 12) {
        let view = hit(from)
        view?.mouseDown(with: event(.leftMouseDown, from))
        for step in 1...steps {
            let part = CGFloat(step) / CGFloat(steps)
            let at = NSPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part)
            view?.mouseDragged(with: event(.leftMouseDragged, at))
        }
        view?.mouseUp(with: event(.leftMouseUp, to))
    }
    /// The menu of a right click there.
    func menu(_ at: NSPoint) -> NSMenu? {
        var view = hit(at)
        while let one = view {
            if let menu = one.menu(for: event(.rightMouseDown, at)) { return menu }
            view = one.superview
        }
        return nil
    }
    /// The pointer comes to a place, and leaves where it was: each area it watches is told.
    func point(_ at: NSPoint, from old: NSPoint = NSPoint(x: -1, y: -1)) {
        func all(_ view: NSView) -> [NSView] { view.isHidden ? [] : [view] + view.subviews.flatMap(all) }
        for view in root.map(all) ?? [] {
            view.updateTrackingAreas()   // which only a window that is drawn does by itself
            for area in view.trackingAreas {
                // What a view that doesn't clip says it shows runs on past its edges, but the pointer has to be in it.
                let rect =
                    area.options.contains(.inVisibleRect) ? view.visibleRect.intersection(view.bounds) : area.rect
                let isIn = rect.contains(view.convert(at, from: nil)), was = rect.contains(view.convert(old, from: nil))
                guard isIn != was, let owner = area.owner as? NSResponder else { continue }
                let event = NSEvent.enterExitEvent(
                    with: isIn ? .mouseEntered : .mouseExited, location: at, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, trackingNumber: 0, userData: nil)
                guard let event else { continue }
                if isIn { owner.mouseEntered(with: event) } else { owner.mouseExited(with: event) }
            }
        }
    }
}

extension NSView {
    /// A place in it, in the window: its middle, or so far from its left.
    func spot(x: CGFloat? = nil) -> NSPoint { convert(NSPoint(x: x ?? bounds.midX, y: bounds.midY), to: nil) }
}

extension NSRect {
    /// Where a pointer in the middle of it is.
    var spot: NSPoint { NSPoint(x: midX, y: midY) }
}
