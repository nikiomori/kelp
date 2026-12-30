import AppKit
import DesignKit
import WebKit

/// ⌘F on a web view, for the tabs that show one: the find card floats over `over` the first time Edit › Find reaches
/// the tab (`perform`), and WebKit finds and selects the match. How many there are it says only to a delegate that
/// isn't public (Safari's "3 of 12"); on a system without it the card shows no count.
@MainActor
package final class WebFind: NSObject {
    private let web: WKWebView, world: WKContentWorld, over: NSView, counts: Bool, onClose: () -> Void
    private var card: FindCard?

    /// `onClose` hears the card close (it gives the page the keys back); `world` is where its script runs. Without
    /// `counts` it asks WebKit only what is public, for a web view that is someone else's (Quick Look's).
    package init(
        web: WKWebView, world: WKContentWorld, over: NSView, counts: Bool = true, onClose: @escaping () -> Void
    ) {
        (self.web, self.world, self.over, self.onClose) = (web, world, over, onClose)
        self.counts = counts && [Self.setDelegate, Self.find].allSatisfy(web.responds)
        super.init()
        if self.counts { web.perform(Self.setDelegate, with: self) }
    }
    private static let setDelegate = Selector(("_setFindDelegate:")), find = Selector(("_findString:options:maxCount:"))
    /// More than this WebKit doesn't count, as in Safari.
    private static let most = 1000

    package func perform(_ action: NSFindPanelAction?) {
        switch action {
        case .next?: step(forward: true)
        case .previous?: step(forward: false)
        default: shown().begin(nil)
        }
    }

    /// Another page is there: what was counted was the last one's.
    package func left() {
        if let card { (card.total, card.selected) = (-1, -1) }
    }

    private func shown() -> FindCard {
        if let card { return card }
        let card = FindCard()
        card.onSearch = { [weak self] _ in
            guard let self else { return }
            // Search from the match shown, so typing a longer word finds the same match again instead of the next one.
            web.evaluateJavaScript("getSelection()?.collapseToStart()", in: nil, in: world) { _ in }
            step(forward: true)
        }
        card.onStep = { [weak self] in self?.step(forward: $0) }
        card.onClose = onClose
        card.float(in: over, top: web, trailing: over)
        self.card = card
        return card
    }

    private func step(forward: Bool) {
        guard let card, !card.isHidden else { return shown().begin(nil) }
        let needle = card.field.stringValue
        guard !needle.isEmpty else { return card.show(count: "", canStep: false) }
        if counts {
            typealias Find = @convention(c) (AnyObject, Selector, NSString, UInt, UInt) -> Void
            // _WKFindOptions: any case, wrap around, show the mark, say which match it is; backwards
            let options: UInt = 1 << 0 | 1 << 4 | 1 << 6 | 1 << 9 | (forward ? 0 : 1 << 3)
            return unsafeBitCast(web.method(for: Self.find), to: Find.self)(
                web, Self.find, needle as NSString, options, UInt(Self.most))
        }
        let options = WKFindConfiguration()
        options.backwards = !forward
        Task {
            let found: Bool
            do { found = try await web.find(needle, configuration: options).matchFound } catch { found = false }
            guard card.field.stringValue == needle else { return }   // a newer search answers for itself
            card.show(count: found ? "" : String(localized: "No matches"), canStep: found)
        }
    }

    // What WebKit answers. One for words typed over since is dropped.
    @objc(_webView:didFindMatches:forString:withMatchIndex:)
    private func found(_: WKWebView, matches: UInt, needle: String, index: Int) {
        guard let card, card.field.stringValue == needle else { return }
        if matches > UInt(Self.most) {
            return card.show(count: String(localized: "\(Self.most)+ found"), canStep: true)
        }
        (card.total, card.selected) = (Int(matches), index)
    }
    @objc(_webView:didFailToFindString:)
    private func foundNothing(_: WKWebView, needle: String) {
        if let card, card.field.stringValue == needle { card.total = 0 }
    }
}
