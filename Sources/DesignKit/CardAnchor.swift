import AppKit
import Observation
import SwiftUI

extension View {
    /// Shows `card` in Kelp's own card (`KelpCard`) while `isPresented` is true, with its text where this view starts:
    /// above this view (a hover card under the pointer, which its owner closes) or `below` it (a card a click opens,
    /// which a click outside closes). SwiftUI's `.popover` would draw the system's glass, with an arrow.
    public func kelpCard<Card: View>(
        isPresented: Binding<Bool>, below: Bool = false, @ViewBuilder _ card: @escaping () -> Card
    ) -> some View {
        background(CardAnchor(isPresented: isPresented, below: below, card: card))
    }
}

/// The view a card opens from. It shows the card, keeps it up to date while it's up, and closes it.
private struct CardAnchor<Card: View>: NSViewRepresentable {
    @Binding var isPresented: Bool
    let below: Bool
    let card: () -> Card

    func makeCoordinator() -> Coordinator { Coordinator(clicked: below) }
    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let coordinator = context.coordinator
        coordinator.closed = { if isPresented { isPresented = false } }
        guard isPresented else { return coordinator.close() }
        coordinator.shown.card = card()
        guard !coordinator.popover.isShown, view.window != nil else { return }
        // The click outside that closed a click's card was on what opens it: that click closes it, and doesn't open
        // it again.
        guard !coordinator.justClosed else {
            // Not in the middle of SwiftUI's update: at the main run loop's next turn, on the main thread.
            RunLoop.main.perform { MainActor.assumeIsolated { isPresented = false } }
            return
        }
        coordinator.popover.contentViewController = Popover.host(Shown.View(shown: coordinator.shown))
        // Not flipped, so the top edge is above it.
        coordinator.popover.show(relativeTo: view.bounds, of: view, preferredEdge: below ? .minY : .maxY)
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) { coordinator.close() }

    @MainActor
    final class Coordinator: NSObject, NSPopoverDelegate {
        let popover = KelpCard()
        let shown: Shown
        /// Tells the owner the card went, whoever closed it.
        var closed: () -> Void = {}
        private var closedAt = Date.distantPast
        var justClosed: Bool { popover.behavior == .transient && Date().timeIntervalSince(closedAt) < 0.25 }

        init(clicked: Bool) {
            shown = Shown()   // here, on the main actor: a stored default would be made outside it
            super.init()
            // A hover card goes when its owner says; a click's goes at a click outside it.
            popover.behavior = clicked ? .transient : .applicationDefined
            popover.animates = clicked
            popover.delegate = self
        }

        func close() { if popover.isShown { popover.close() } }

        func popoverDidClose(_ notification: Notification) {
            closedAt = Date()
            closed()
        }
    }

    /// The card's content, which changes while the card is up without the card being made again.
    @MainActor
    @Observable
    final class Shown {
        var card: Card?

        struct View: SwiftUI.View {
            let shown: Shown
            var body: some SwiftUI.View { shown.card }
        }
    }
}
