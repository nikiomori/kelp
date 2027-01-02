// The app object. A page's own swipe back is followed by AppKit, which hears of two fingers before any view and most
// monitors do, partly by looking in the queue itself. Only the app sees every event on its way there.
import AppKit

@MainActor
@_spi(Window) public final class FingersApp: NSApplication {
    /// Hears every move of two fingers, and what the trackpad tells beside it, and may hand on another in its place.
    static var onFingers: ((NSEvent) -> NSEvent)?

    private func handOn(_ event: NSEvent) -> NSEvent {
        guard let onFingers = Self.onFingers, event.type == .scrollWheel || event.type == .gesture else { return event }
        return onFingers(event)
    }
    public override func sendEvent(_ event: NSEvent) { super.sendEvent(handOn(event)) }
    /// What `run` takes out goes through `sendEvent`. AppKit takes the rest itself while it follows a swipe.
    public override func nextEvent(
        matching mask: NSEvent.EventTypeMask, until end: Date?, inMode mode: RunLoop.Mode, dequeue: Bool
    ) -> NSEvent? {
        let event = super.nextEvent(matching: mask, until: end, inMode: mode, dequeue: dequeue)
        return dequeue && mode != .default ? event.map(handOn) : event
    }
}

extension Workbench {
    /// Hears every move of two fingers before AppKit does, and may hand on another event in its place.
    package var onFingers: ((NSEvent) -> NSEvent)? {
        get { FingersApp.onFingers }
        set { FingersApp.onFingers = newValue }
    }
}
