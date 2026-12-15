import AppKit
import DesignKit
import Observation
import SwiftUI

extension View {
    /// Shows `card` in Kelp's own card (`KelpCard`) while `isPresented` is true, above this view and with its text
    /// where this view starts. SwiftUI's `.popover` would draw the system's glass, with an arrow.
    func kelpCard<Card: View>(isPresented: Binding<Bool>, @ViewBuilder _ card: @escaping () -> Card) -> some View {
        background(CardAnchor(isPresented: isPresented, card: card))
    }
}

/// The view a card opens from. It shows the card, keeps it up to date while it's up, and closes it.
private struct CardAnchor<Card: View>: NSViewRepresentable {
    @Binding var isPresented: Bool
    let card: () -> Card

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let coordinator = context.coordinator
        coordinator.closed = { if isPresented { isPresented = false } }
        guard isPresented else { return coordinator.close() }
        coordinator.shown.card = card()
        guard !coordinator.popover.isShown, view.window != nil else { return }
        coordinator.popover.contentViewController = Popover.host(Shown.View(shown: coordinator.shown))
        // Not flipped, so the top edge is above it.
        coordinator.popover.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) { coordinator.close() }

    @MainActor
    final class Coordinator: NSObject, NSPopoverDelegate {
        let popover = KelpCard()
        let shown = Shown()
        /// Tells the owner the card went, whoever closed it.
        var closed: () -> Void = {}

        override init() {
            super.init()
            popover.behavior = .applicationDefined   // a hover card: its owner says when it goes
            popover.animates = false
            popover.delegate = self
        }

        func close() { if popover.isShown { popover.close() } }

        func popoverDidClose(_ notification: Notification) { closed() }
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
