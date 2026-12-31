// A page that takes the pointer, as a 3D game, a street map or a remote desktop does to look around with the mouse.
import AppKit
import DesignKit
import KelpKit
import WebKit

@MainActor
final class PagePointer {
    /// Whether the page has it, and when it gave it back.
    var isTaken = false
    fileprivate var left = Date.distantPast
    /// How to get it back, over the page's top for a few seconds.
    fileprivate(set) lazy var hint: NSView = {
        let label = NSTextField(labelWithString: String(localized: "Press Esc to get the pointer back"))
        label.font = .ui(TextSize.body)
        let words = NSView()
        words.pin(
            label,
            inset: NSEdgeInsets(top: Metrics.gap, left: Metrics.inset, bottom: Metrics.gap, right: Metrics.inset))
        let card = FloatingCard(words)
        card.alphaValue = 0
        return card
    }()
    let clock = Debounce()
    static let lasts: TimeInterval = 4

    fileprivate func say(_ on: Bool) {
        clock.cancel()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.duration(on ? Motion.appear : Motion.leave)
            hint.animator().alphaValue = on ? 1 : 0
        }
        if on { clock.after(Self.lasts) { [weak self] in self?.say(false) } }
    }
}

extension BrowserTab {
    /// WebKit asks this only after a click or a key in the page. It takes the pointer back itself at Esc, before the
    /// page hears of it, and once the page or its window isn't in front.
    /// Limit: these aren't public. Without them no page gets the pointer.
    @objc(_webViewDidRequestPointerLock:completionHandler:)
    func webViewWantsPointer(_ webView: WKWebView, answer: @escaping @MainActor (Bool) -> Void) {
        let may = onScreen && !isShut && !agent && !agentAnswers, pointer = asked.pointer
        pointer.isTaken = may
        answer(may)
        guard may else { return }
        if pointer.hint.superview == nil {   // in the page's own view, which is all there is when it fills the screen
            pointer.hint.translatesAutoresizingMaskIntoConstraints = false
            web.addSubview(pointer.hint)
            NSLayoutConstraint.activate([
                pointer.hint.topAnchor.constraint(equalTo: web.topAnchor, constant: Metrics.inset),
                pointer.hint.centerXAnchor.constraint(equalTo: web.centerXAnchor)
            ])
        }
        pointer.say(true)
    }
    @objc(_webViewDidLosePointerLock:)
    func webViewLosesPointer(_ webView: WKWebView) {
        (asked.pointer.isTaken, asked.pointer.left) = (false, Date())
        asked.pointer.say(false)
        if asked.hangs, let window = web.window, window.firstResponder === window { window.makeFirstResponder(web) }
    }

    /// Whether Esc has just given the pointer back: it does nothing more then.
    var gavePointerBack: Bool { Date().timeIntervalSince(asked.pointer.left) < 1 }

    /// WebKit hears of Esc from the page, and one that hangs says nothing. A page that loses the keyboard loses the
    /// pointer too, and gets the keyboard again then.
    func takePointerBack() {
        guard asked.pointer.isTaken, let window = web.window, window.firstResponder === web else { return }
        window.makeFirstResponder(nil)
    }
}
