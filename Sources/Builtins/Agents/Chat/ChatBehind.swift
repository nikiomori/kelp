import AppKit
import DesignKit
import SwiftUI

/// Behind the conversation, in the view it scrolls in, for the field's keys that go through it.
struct ChatBehind: NSViewRepresentable {
    let field: ChatField.Handle
    /// Goes to the chat's end where it isn't drawn, around a message far above (`ChatDrawn`).
    let toEnd: (() -> Void)?

    final class Inside: NSView {
        fileprivate var toEnd: (() -> Void)?

        /// Clicks are for what is over it.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        /// Page Up and Page Down go by a page, Home and End, or ⌥ with the other two, to the start and the end. False
        /// for any other key. SwiftUI's scroll view takes none of these commands itself.
        /// Limit: the start is that of what is read so far, and Page Up from there reads more.
        func scroll(_ command: Selector, _ model: ChatModel) -> Bool {
            guard let page = enclosingScrollView, let drawn = page.documentView else { return false }
            let clip = page.contentView, end = max(0, drawn.frame.height - clip.bounds.height), place: CGFloat
            let step = (clip.bounds.height * 7 / 8).rounded()   // some lines stay in sight, as in a browser
            switch command {
            case #selector(NSResponder.scrollPageUp(_:)): place = max(0, clip.bounds.minY - step)
            case #selector(NSResponder.scrollPageDown(_:)): place = min(end, clip.bounds.minY + step)
            case #selector(NSResponder.scrollToBeginningOfDocument(_:)), #selector(NSResponder.pageUp(_:)):
                if clip.bounds.minY > 0 { model.seeks = model.turns.first?.id }
                return true
            case #selector(NSResponder.pageDown(_:)) where NSApp.currentEvent?.modifierFlags.contains(.control) == true:
                return false   // ⌃V says it too, with which a picture is pasted in Claude Code's terminal
            case #selector(NSResponder.scrollToEndOfDocument(_:)), #selector(NSResponder.pageDown(_:)):
                if let toEnd {
                    toEnd()
                    return true
                }
                place = end
            default: return false
            }
            // SwiftUI holds on to its own scrolling only: with the agent's next words it would go back to the end.
            model.holds = end - place > Metrics.pageInset
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: place))
            page.reflectScrolledClipView(clip)
            // By the user's hand, as AppKit says of the wheel.
            NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: page)
            return true
        }
    }

    func makeNSView(context: Context) -> Inside {
        let view = Inside()
        field.behind = view
        return view
    }
    func updateNSView(_ view: Inside, context: Context) { view.toEnd = toEnd }
}
