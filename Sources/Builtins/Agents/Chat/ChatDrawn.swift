import AppKit
import Core
import DesignKit
import SwiftUI

/// What of a chat is drawn: its last items, and more as the user goes up. A message far above is drawn with what is
/// around it, and more on both sides from there. Drawn whole, a long chat held the window still for seconds as it
/// opened, and each step of its agent's went through all of it.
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
    /// The first turn under what is drawn, once a message far above was gone to. nil at the chat's end.
    private var under: String?
    /// The chat's end isn't drawn.
    var isCut: Bool { under != nil }

    /// Where in `items` drawing starts. Work that is over is one line: what was drawn from the middle of it starts over
    /// it then.
    func start(in items: [ChatItem]) -> Int {
        let index = first.flatMap { Self.index(of: $0, in: items) }
        return Self.start(of: max(Self.few, index.map { items.count - $0 } ?? 0), in: items)
    }

    /// Which of `items` are drawn.
    func range(in items: [ChatItem]) -> Range<Int> {
        let start = start(in: items), end = under.flatMap { Self.index(of: $0, in: items) } ?? items.count
        return start..<(end > start ? end : items.count)
    }

    /// Stays where it is as more is said. At the chat's end, nobody sees what has come to stand far above.
    mutating func keep(_ items: [ChatItem], atEnd: Bool) {
        let range = range(in: items)
        draw(atEnd && range.count > Self.most ? items.count - Self.few..<items.count : range, of: items)
    }

    /// The user came near to where it starts, or ends.
    mutating func grow(_ items: [ChatItem], down: Bool = false) {
        let range = range(in: items)
        draw(range.lowerBound - (down ? 0 : Self.more)..<range.upperBound + (down ? Self.more : 0), of: items)
    }

    /// What comes next as the user goes up, or down.
    func ahead(in items: [ChatItem]) -> ArraySlice<ChatItem> {
        let range = range(in: items)
        return items[..<range.lowerBound].suffix(Self.most) + items[range.upperBound...].prefix(Self.most)
    }

    /// Draws `turn`, and a page on each side of it. What was drawn stays when it comes near to that, or isn't to go.
    /// true when `turn` was drawn before.
    @discardableResult mutating func reach(_ turn: String, in items: [ChatItem], keeps: Bool = false) -> Bool {
        let range = range(in: items)
        guard let index = Self.index(of: turn, in: items), !range.contains(index) else { return true }
        var now = index - Self.few..<index + Self.few
        if keeps || now.overlaps(range) {
            now = min(now.lowerBound, range.lowerBound)..<max(now.upperBound, range.upperBound)
        }
        draw(now, of: items)
        return false
    }

    private mutating func draw(_ range: Range<Int>, of items: [ChatItem]) {
        first = items.isEmpty ? nil : items[Self.start(of: items.count - range.lowerBound, in: items)].first
        under = range.upperBound < items.count ? items[range.upperBound].first : nil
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
    func after(_ before: Self?) -> Self {
        guard let before, let first = turns.first?.id,
            let gone = before.turns.firstIndex(where: { $0.id == first }), gone > 0
        else { return self }
        var whole = self
        whole.turns = before.turns[..<gone].suffix(1000) + turns
        whole.more = before.more || gone > 1000
        return whole
    }
}

/// Behind a chat's conversation, in the view it scrolls in. Asks for more to be drawn over the page, or under it: at
/// once when the user scrolls near to where drawing starts or ends, and some pages ahead when the page has rested a
/// moment, which nobody notices.
struct ChatScroll: NSViewRepresentable {
    let handle: Handle, away: Bool, more: (_ down: Bool) -> Void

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
        fileprivate var handle: Handle?, away = false, more: (_ down: Bool) -> Void = { _ in }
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
            ask(1)
        }

        @objc fileprivate func moved() { resting.after(0.3) { [weak self] in self?.rested() } }

        private func rested() {
            if let arrive = handle?.arrive {
                handle?.arrive = nil
                arrive()
                moved()
            } else {
                ask(away ? 6 : 1)
            }
        }

        /// Asks for more where less than `pages` are drawn, over this one or under it.
        private func ask(_ pages: CGFloat) {
            guard let scroll = enclosingScrollView, let drawn = scroll.documentView else { return }
            let page = scroll.contentView.bounds, room = pages * page.height
            if page.minY < room { more(false) }
            if drawn.frame.height - page.maxY < room { more(true) }
        }
    }

    func makeNSView(context: Context) -> Inside {
        let view = Inside()
        (handle.view, view.handle) = (view, handle)
        return view
    }
    func updateNSView(_ view: Inside, context: Context) { (view.away, view.more) = (away, more) }
}
