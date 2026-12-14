/// A line over a chat about something of the user's it was let into (a page of theirs), with the button that ends that.
/// `words` hold `name`, which stands out. A click on them shows the thing.
package struct ChatLine: Equatable {
    package let id: String, symbol: String, words: String, name: String, tip: String
    package let end: (title: String, tip: String)
    package let onOpen: @MainActor () -> Void, onEnd: @MainActor () -> Void
    package init(
        id: String, symbol: String, words: String, name: String, tip: String, end: (title: String, tip: String),
        onOpen: @escaping @MainActor () -> Void, onEnd: @escaping @MainActor () -> Void
    ) {
        (self.id, self.symbol, self.words, self.name) = (id, symbol, words, name)
        (self.tip, self.end, self.onOpen, self.onEnd) = (tip, end, onOpen, onEnd)
    }
    /// Compares what shows, leaving the closures aside.
    package static func == (a: ChatLine, b: ChatLine) -> Bool {
        (a.id, a.symbol, a.words, a.name) == (b.id, b.symbol, b.words, b.name)
    }
}
