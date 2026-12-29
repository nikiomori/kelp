import AppKit
import Core
import DesignKit
import SwiftUI

/// From where on a chat is drawn: its last items, and more as the user goes up. Drawn whole, a long chat held the
/// window still for seconds as it opened, and each step of its agent's went through all of it.
struct ChatDrawn: Equatable {
    /// The last items drawn at first: more than a screen of them, however short each is.
    static let few = 60
    /// How many more come at a time: few enough to go on scrolling while they do.
    /// Limit: all that was drawn is laid out anew with them, so they cost more the further up they are.
    private static let more = 20
    /// The most that stays drawn at the chat's end, and that is translated ahead.
    private static let most = 4 * few
    /// The turn it is drawn from. A place counted from the end would move with each item that comes.
    private var first: String?

    /// Where in `items` drawing starts. Work that is over is one line: what was drawn from the middle of it starts over
    /// it then.
    func start(in items: [ChatItem]) -> Int {
        let index = first.flatMap { Self.index(of: $0, in: items) }
        return Self.start(of: max(Self.few, index.map { items.count - $0 } ?? 0), in: items)
    }

    /// Stays where it is as more is said. At the chat's end, nobody sees what has come to stand far above.
    mutating func keep(_ items: [ChatItem], atEnd: Bool) {
        let drawn = items.count - start(in: items)
        start(at: atEnd && drawn > Self.most ? Self.few : drawn, in: items)
    }

    /// The user came near to where it starts.
    mutating func grow(_ items: [ChatItem]) { start(at: items.count - start(in: items) + Self.more, in: items) }

    /// What comes next as the user goes up.
    func ahead(in items: [ChatItem]) -> ArraySlice<ChatItem> { items[..<start(in: items)].suffix(Self.most) }

    /// Draws `turn`, and a page over it. true when it was drawn before.
    @discardableResult mutating func reach(_ turn: String, in items: [ChatItem]) -> Bool {
        guard let index = Self.index(of: turn, in: items), index < start(in: items) else { return true }
        start(at: items.count - index + Self.few, in: items)
        return false
    }

    private mutating func start(at count: Int, in items: [ChatItem]) {
        first = items.isEmpty ? nil : items[Self.start(of: count, in: items)].first
    }

    /// Where `turn` is: by itself, or in the work that has it.
    private static func index(of turn: String, in items: [ChatItem]) -> Int? {
        items.firstIndex { $0.id == turn } ?? items.firstIndex { $0.has(turn) }
    }

    /// Where the last `count` items start, or the message a little above them, as what follows belongs to it.
    private static func start(of count: Int, in items: [ChatItem]) -> Int {
        let start = max(0, items.count - count)
        return items.prefix(start + 1).suffix(few).lastIndex { $0.turn?.role == .user } ?? start
    }
}

extension SessionConversation.Conversation {
    /// Read again as more is said, it lacks the oldest turns, which no longer fit (`ConversationTurns.fitting`). They
    /// stay: gone from over the page, they would move what the user reads there.
    /// Limit: a thousand of them, as each line the agent says goes through all.
    /// None are there while its last turn is still the one that was `left` with /new.
    func after(_ before: Self?, left: String?) -> Self {
        if let left, turns.last?.id == left { return .init(turns: [], more: false, known: true, setup: setup) }
        guard let before, let first = turns.first?.id,
            let gone = before.turns.firstIndex(where: { $0.id == first }), gone > 0
        else { return self }
        var whole = self
        whole.turns = before.turns[..<gone].suffix(1000) + turns
        whole.more = before.more || gone > 1000
        return whole
    }
}

/// Behind a chat's conversation, in the view it scrolls in. Asks for more to be drawn over the page: at once when the
/// user scrolls near to where drawing starts, and some pages ahead when the page has rested a moment, which nobody
/// notices.
struct ChatScroll: NSViewRepresentable {
    let handle: Handle, away: Bool, more: () -> Void

    /// What the chat does with it.
    @MainActor final class Handle {
        fileprivate weak var view: Inside?
        /// Set while the page is on its way to a message.
        fileprivate var arrive: (() -> Void)?

        /// The page slides to a message: nothing comes over it until it rests, and then `arrive` sends it there again
        /// at once. SwiftUI may else slide a second time when more comes, to where the message was before.
        func goes(_ arrive: @escaping () -> Void) {
            self.arrive = arrive
            view?.moved()
        }

        /// What in the chat has the keys: a page the user works in (`PageInChat`), words they selected, a message they
        /// change. Let go of, it would lose what they did there.
        var inUse: NSView? {
            guard let drawn = view?.enclosingScrollView?.documentView else { return nil }
            return (drawn.window?.firstResponder as? NSView).flatMap { $0.isDescendant(of: drawn) ? $0 : nil }
        }

        /// Lets `change` draw more over the page, and leaves in its place what the page shows. `scrollTo` in the same
        /// update lost it: near where drawing starts again and again, a swipe that glided on drew all of the chat.
        /// In a tab that isn't shown nothing is laid out, so nothing comes.
        func stays(_ change: () -> Void) {
            guard arrive == nil else { return }
            guard let scroll = view?.enclosingScrollView, let drawn = scroll.documentView, let window = scroll.window
            else { return }
            window.layoutIfNeeded()   // what else has come meanwhile
            let page = scroll.contentView, toEnd = drawn.frame.height - page.bounds.minY
            change()
            window.layoutIfNeeded()
            page.scroll(to: NSPoint(x: page.bounds.minX, y: drawn.frame.height - toEnd))
            scroll.reflectScrolledClipView(page)
        }
    }

    final class Inside: NSView {
        fileprivate var handle: Handle?, away = false, more: () -> Void = {}
        private let resting = Debounce()

        /// Clicks are for what is over it.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            handle?.arrive = nil   // it holds the chat, whose tab may be closed
            let center = NotificationCenter.default
            center.removeObserver(self)
            guard window != nil, let scroll = enclosingScrollView else { return }
            center.addObserver(
                self, selector: #selector(scrolled), name: NSScrollView.didLiveScrollNotification, object: scroll)
            center.addObserver(
                self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        }

        /// By hand: AppKit doesn't say so of a page that slides to a message.
        @objc private func scrolled() {
            handle?.arrive = nil
            if pagesOver < 1 { more() }
        }

        @objc fileprivate func moved() { resting.after(0.3) { [weak self] in self?.rested() } }

        private func rested() {
            if let arrive = handle?.arrive {
                handle?.arrive = nil
                arrive()
                moved()
            } else if pagesOver < (away ? 6 : 1) {
                more()
            }
        }

        /// How many pages are drawn over this one.
        private var pagesOver: CGFloat {
            guard let page = enclosingScrollView?.contentView.bounds, page.height > 0 else { return .infinity }
            return page.minY / page.height
        }
    }

    func makeNSView(context: Context) -> Inside {
        let view = Inside()
        (handle.view, view.handle) = (view, handle)
        return view
    }
    func updateNSView(_ view: Inside, context: Context) { (view.away, view.more) = (away, more) }
}
