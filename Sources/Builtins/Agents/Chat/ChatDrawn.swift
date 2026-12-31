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

    /// The user came near to where it starts, or ends. `part` is how much more they come by, of what is drawn.
    mutating func grow(_ items: [ChatItem], down: Bool = false, by part: CGFloat = 0) {
        let range = range(in: items), more = max(Self.more, Int(part * CGFloat(range.count)))
        draw(range.lowerBound - (down ? 0 : more)..<range.upperBound + (down ? more : 0), of: items)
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

/// Behind a chat's conversation, in the view it scrolls in. Leaves what the user reads where it is as the chat changes
/// over it. Asks for more to be drawn over the page, or under it: at once when the user scrolls near to where drawing
/// starts or ends, and some pages ahead when the page has rested a moment, which nobody notices.
struct ChatScroll: NSViewRepresentable {
    let handle: Handle, away: Bool, more: (_ down: Bool, _ part: CGFloat) -> Void

    /// What the chat does with it.
    @MainActor final class Handle {
        /// Words of the chat: the view they are selected in, and what of the chat's page has that.
        @MainActor private struct Words {
            let text: NSView, box: NSView
            /// A point in them, and how far below the page's top it was.
            var part: CGFloat = 0, at: CGFloat = 0
            var said: String? { (text as? NSTextField)?.stringValue ?? text.accessibilityValue() as? String }
        }

        fileprivate weak var view: Inside?
        /// Set while the page is on its way to a message.
        fileprivate var arrive: (() -> Void)?
        /// The user goes up from the chat's end, however slowly. What is said meanwhile doesn't hold them there.
        fileprivate(set) var leaves = false
        /// What stays where it is, until the chat's new layout is in place: its end, of a page that started there, or
        /// the words from the page's top on, of all there were.
        private enum Kept { case end(CGFloat), words([Words], of: Set<NSView>) }
        private var kept: Kept?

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

        /// What SwiftUI selects in, in a program linked with a later SDK than Kelp says it is, as the tests are.
        /// In Kelp it is a text field (`ChatSelection`).
        private static let later: AnyClass? = NSClassFromString("SwiftUI.AppKitTextInteractionView")

        /// The chat's words, in a tab that is shown. Those in the box of a message the user changes stand where the
        /// message's did.
        /// Limit: in views SwiftUI may have later there are none, and the page stays as far from the chat's start.
        private var words: [Words] {
            guard let view, view.window != nil, let page = view.superview?.superview else { return [] }
            return page.subviews.compactMap { box in
                var text: NSView? = box
                while let view = text, !(view is NSTextField || view is NSTextView), type(of: view) != Self.later {
                    text = view.subviews.first
                }
                return text.map { Words(text: $0, box: box) }
            }
        }

        /// The page shows the end of what is drawn, as it is laid out until now, and isn't on its way to a message.
        /// While it is laid out anew, which can take two steps, it only looks so: it shows all there was before.
        var isAtEnd: Bool {
            guard arrive == nil, kept == nil, let page = view?.enclosingScrollView?.contentView else { return false }
            return page.documentRect.maxY - page.bounds.maxY <= Metrics.pageInset
        }

        /// The chat is laid out anew next: all is in its old place yet. What the user reads stays where it is, or at
        /// the chat's end the end. Words that end just over the page count too, as a line under them may be opened.
        func stays(atEnd: Bool = false) {
            guard arrive == nil, let page = view?.enclosingScrollView?.contentView.bounds else { return }
            let all = atEnd ? [] : words
            let near = all.compactMap {
                let frame = $0.box.frame
                var words = $0
                // Of a text without height at the very top it would be 0/0, which is no place.
                words.part = min(max((page.minY - frame.minY) / max(frame.height, 1), 0), 1)
                words.at = frame.minY + words.part * frame.height - page.minY
                return words.at < -2 * Metrics.chatGap ? nil : words
            }
            kept = atEnd ? .end(page.minY) : .words(near, of: Set(all.map(\.text)))
            view?.needsLayout = true
        }

        /// All is in its new place, and isn't shown yet.
        fileprivate func settles() {
            guard let kept, let page = view?.enclosingScrollView?.contentView else { return }
            self.kept = nil
            var place = page.bounds
            switch kept {
            case .end(let start):
                // The box of a message the user changes isn't pushed off the page.
                let box = words.first { $0.text is NSTextView && $0.box.frame.minY >= start }?.box.frame.minY
                place.origin.y = min(
                    page.documentRect.maxY - place.height, box.map { $0 - Metrics.pageInset } ?? .infinity)
            case .words(let near, let known):
                guard let top = top(near, known, place.height) else { return }
                place.origin.y = top
            }
            // Between two pixels its text would be drawn blurred, and SwiftUI would move it on each change.
            place = page.backingAlignedRect(page.constrainBoundsRect(place), options: .alignAllEdgesNearest)
            page.scroll(to: place.origin)
            page.enclosingScrollView?.reflectScrolledClipView(page)
        }

        /// Where the page starts now. The words nearest to its top go back to where they stood. Have they folded away,
        /// the next on the page do, or come up to it where none is left there.
        private func top(_ near: [Words], _ known: Set<NSView>, _ height: CGFloat) -> CGFloat? {
            let all = words, frames = Dictionary(uniqueKeysWithValues: all.map { ($0.text, $0.box.frame) })
            // What the agent was saying is a message now, in views of its own.
            let made = Dictionary(
                all.filter { !known.contains($0.text) }.map { ($0.said, $0.box.frame) }, uniquingKeysWith: { $1 })
            func frame(_ words: Words) -> NSRect? { frames[words.text] ?? words.said.flatMap { made[$0] } }
            func top(_ words: Words, at: CGFloat) -> CGFloat? {
                frame(words).map { $0.minY + words.part * $0.height - at }
            }
            if let first = near.min(by: { abs($0.at) < abs($1.at) }), let top = top(first, at: first.at) { return top }
            let next = near.filter { $0.at >= 0 && frame($0) != nil }.min { $0.at < $1.at }
            return next.flatMap { top($0, at: $0.at < height ? $0.at : height / 3) }
        }
    }

    final class Inside: NSView {
        fileprivate var handle: Handle?, away = false, more: (_ down: Bool, _ part: CGFloat) -> Void = { _, _ in }
        private let resting = Debounce()
        /// Where the page is, and how far its last move was, the user's or not.
        private var place: CGFloat = 0, way: CGFloat = 0
        /// When the user last moved it.
        private var at: TimeInterval = 0
        /// A swipe glides about as far as it would go in this time at its speed.
        private static let glides: TimeInterval = 0.33
        /// Points a second no hand comes to. End, pressed while the page glides, is a move too.
        private static let fastest: CGFloat = 20_000

        /// Clicks are for what is over it.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            handle?.settles()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            handle?.arrive = nil   // it holds the chat, whose tab may be closed
            let center = NotificationCenter.default
            center.removeObserver(self)
            guard window != nil, let scroll = enclosingScrollView else { return }
            (place, way) = (scroll.contentView.bounds.minY, 0)
            center.addObserver(
                self, selector: #selector(scrolled), name: NSScrollView.didLiveScrollNotification, object: scroll)
            center.addObserver(
                self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        }

        /// By hand: AppKit doesn't say so of a page that slides to a message. All that a swipe will come by is drawn at
        /// its start: it would stop at the edge of what is.
        @objc private func scrolled() {
            handle?.arrive = nil
            guard let page = enclosingScrollView?.contentView else { return }
            handle?.leaves = way < 0 && page.documentRect.maxY - page.bounds.maxY > 1
            // Of a move by hand AppKit says so right after it. Nothing moves more often than that.
            let now = CACurrentMediaTime(), speed = min(abs(way) / max(now - at, 0.008), Self.fastest)
            (way, at) = (0, now)
            ask(max(1, speed * Self.glides / page.bounds.height), all: true)
        }

        @objc fileprivate func moved() {
            let now = enclosingScrollView?.contentView.bounds.minY ?? 0
            (place, way) = (now, now - place)
            resting.after(0.3) { [weak self] in self?.rested() }
        }

        private func rested() {
            handle?.leaves = false
            if let arrive = handle?.arrive {
                handle?.arrive = nil
                arrive()
                moved()
            } else {
                ask(away ? 6 : 1)
            }
        }

        /// Asks for more where less than `pages` are drawn, over this one or under it: for some, or for `all` of them.
        /// In a tab that isn't shown nothing is laid out, so nothing comes.
        private func ask(_ pages: CGFloat, all: Bool = false) {
            guard window != nil, let scroll = enclosingScrollView, let drawn = scroll.documentView else { return }
            let page = scroll.contentView.bounds, height = drawn.frame.height, room = pages * page.height
            for (down, there) in [(false, page.minY), (true, height - page.maxY)] where there < room {
                more(down, all ? (room - there) / height : 0)
            }
        }
    }

    func makeNSView(context: Context) -> Inside {
        let view = Inside()
        (handle.view, view.handle) = (view, handle)
        return view
    }
    func updateNSView(_ view: Inside, context: Context) { (view.away, view.more) = (away, more) }
}

extension ChatModel {
    /// Opens or shuts something on the page by hand (`holds`). While it shuts, the page's end is still further down:
    /// SwiftUI would go there.
    func unfolds(_ step: () -> Void) {
        (holds, isUnfolding) = (true, true)
        withAnimation(.easeOut(duration: Motion.duration(Motion.fast))) {
            step()
        } completion: {
            self.isUnfolding = false
        }
    }
}
