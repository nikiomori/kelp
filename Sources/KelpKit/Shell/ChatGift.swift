// What only a chat takes when it is dragged: a part of a web page, or the whole page by its tab.
import AppKit
import Core
import DesignKit

/// Something dragged that goes to a chat, onto its pane or its row in the sidebar.
@MainActor
package protocol ChatGift: AnyObject {
    /// Whether the chat can have it.
    func goes(to session: String) -> Bool
    func give(to session: String)
}

extension NSPasteboard.PasteboardType {
    /// Says only that `Workbench.gift` is dragged. No other app and no web page reads it, so a drop there does nothing.
    package static let chatGift = NSPasteboard.PasteboardType("dev.kelp.chat-gift")
}

extension Workbench {
    /// Drags `gift` out of `view`, as `picture` beside the pointer, until it is let go (`ended`). Meanwhile the chats
    /// that take it light up (`takers`).
    package func drag(
        _ gift: ChatGift, picture: NSImage, from view: NSView, with event: NSEvent, ended: @escaping () -> Void
    ) {
        let carried = NSPasteboardItem()
        carried.setString("", forType: .chatGift)
        let item = NSDraggingItem(pasteboardWriter: carried)
        let point = view.convert(event.locationInWindow, from: nil), down = Metrics.gapWide
        // Under the pointer and to its right, so the name of the chat it is over stays in sight.
        item.setDraggingFrame(
            NSRect(
                x: point.x + down, y: view.isFlipped ? point.y + down : point.y - down - picture.size.height,
                width: picture.size.width, height: picture.size.height), contents: picture)
        let drag = GiftDrag { [weak self] in
            self?.giftDrag = nil
            self?.gift = nil
            ended()
        }
        giftDrag = drag
        self.gift = gift
        Self.begin(view, item, event, drag)
    }

    /// Starts the system's drag. A test sets its own, as a real one draws on the screen.
    static var begin: @MainActor (NSView, NSDraggingItem, NSEvent, GiftDrag) -> Void = { view, item, event, drag in
        view.beginDraggingSession(with: [item], event: event, source: drag)
    }

    /// The chats that take what is dragged now.
    package var takers: Set<String> {
        guard let gift else { return [] }
        return Set(app.sessions.map(\.id).filter(gift.goes))
    }

    /// What `pasteboard` brings a chat: what is dragged now, or the page whose tab it is.
    @_spi(Window) public func gift(on pasteboard: NSPasteboard) -> ChatGift? {
        if pasteboard.types?.contains(.chatGift) == true { return gift }
        return pasteboard.string(forType: .kelpTab).flatMap { editor?.contents[$0] as? ChatGift }
    }
}

/// The source of a `ChatGift`'s drag.
final class GiftDrag: NSObject, NSDraggingSource {
    let ended: () -> Void
    init(ended: @escaping () -> Void) { self.ended = ended }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
        -> NSDragOperation
    { context == .withinApplication ? .generic : [] }
    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) { ended() }
}
