import AppKit
import Testing

@_spi(Window) @testable import KelpKit

@MainActor func press(_ code: UInt16, _ letter: String, on view: NSView) throws {
    let key = try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: view.window?.windowNumber ?? 0, context: nil, characters: letter,
            charactersIgnoringModifiers: letter, isARepeat: false, keyCode: code))
    view.keyDown(with: key)
}

/// A mouse event at `point` in `view`, sent to its window.
@MainActor func mouse(_ type: NSEvent.EventType, at point: NSPoint, in view: NSView) -> NSEvent {
    NSEvent.mouseEvent(
        with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
        windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
}

/// A move of two fingers on a trackpad. A page glides on as fast as the moves followed each other by their `time`.
@MainActor func wheel(
    _ phase: NSEvent.Phase, _ dx: Int32, up dy: Int32 = 0, coasts: Bool = false, at place: NSPoint? = nil,
    time: UInt64 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
) throws -> NSEvent {
    let made = try #require(
        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0))
    let codes: [NSEvent.Phase.RawValue: Int64] = [
        NSEvent.Phase.began.rawValue: 1, NSEvent.Phase.changed.rawValue: 2, NSEvent.Phase.ended.rawValue: 4,
        NSEvent.Phase.mayBegin.rawValue: 128
    ]
    made.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
    made.setIntegerValueField(
        coasts ? .scrollWheelEventMomentumPhase : .scrollWheelEventScrollPhase, value: codes[phase.rawValue] ?? 0)
    made.timestamp = time
    if let place { made.location = CGPoint(x: place.x, y: (NSScreen.screens.first?.frame.height ?? 0) - place.y) }
    return try #require(NSEvent(cgEvent: made))
}

/// A drag at `location` in its window: of a file from Finder, or of what `type` says.
final class FileDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard.withUniqueName()
    let draggingLocation: NSPoint
    let draggingSourceOperationMask: NSDragOperation
    @MainActor init(
        at location: NSPoint = .zero, _ type: NSPasteboard.PasteboardType = .fileURL, _ text: String = "",
        _ operation: NSDragOperation = .copy
    ) {
        draggingLocation = location
        draggingSourceOperationMask = operation
        if type == .fileURL {
            draggingPasteboard.writeObjects([URL(fileURLWithPath: "/tmp/kelp-shot.png") as NSURL])
        } else {
            draggingPasteboard.setString(text, forType: type)
        }
    }
    var draggingDestinationWindow: NSWindow? { nil }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any?
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    private(set) var resets = 0
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(
        options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
    func resetSpringLoading() { resets += 1 }
}

/// Counts the trackpad's clicks.
final class Taps: NSObject, NSHapticFeedbackPerformer {
    var count = 0
    func perform(
        _ pattern: NSHapticFeedbackManager.FeedbackPattern, performanceTime: NSHapticFeedbackManager.PerformanceTime
    ) { count += 1 }
}
