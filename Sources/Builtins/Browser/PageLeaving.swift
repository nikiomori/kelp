// A page that holds something not saved asks before it goes: at a link, at a reload, as its tab closes, as Kelp quits.
import AppKit
import DesignKit
import KelpKit
import WebKit

/// Whether a page may close, while it and the user are asked.
@MainActor
final class PageLeaving {
    /// WebKit's own way to ask a page. Limit: it isn't public. Without it a tab closes without a question, as before.
    static let ask = Selector(("_tryClose"))
    /// Set once the page goes in any case: what Kelp loads in its place asks nothing again.
    var agreed = false
    fileprivate(set) var decides = false
    /// Whether the user is asked now, for a link as well.
    fileprivate(set) var asks = false
    /// Whether the user was asked the last time.
    fileprivate var asked = false
    /// The page is asked for Kelp alone, as a tab goes to sleep: one that would ask the user stays.
    fileprivate var quietly: Task<Bool, Never>?
    fileprivate var said: CheckedContinuation<Bool, Never>?
    /// The time WebKit was told to ask the page for the answer awaited now. What an earlier time left on its way says
    /// nothing about this one.
    fileprivate var told: UUID?
    let clock = Debounce()
    /// When the page last heard that it stays.
    fileprivate var stayed = Date.distantPast

    /// Returns whether anyone waited for it.
    @discardableResult func answer(_ goes: Bool) -> Bool {
        clock.cancel()
        guard let said else { return false }
        self.said = nil
        said.resume(returning: goes)
        return true
    }
}

extension BrowserTab {
    /// Asks the page whether it may close, and the user if it says that something on it isn't saved.
    func mayLeave() async -> Bool {
        _ = await asked.leaving.quietly?.value
        return await asksToLeave()
    }

    /// Whether the page has nothing to lose, as it says itself: one that sends a file, or holds a drawing, asks.
    func losesNothing() async -> Bool {
        let leaving = asked.leaving
        if asked.quit { return true }   // its process is gone, and asking would start another
        guard leaving.quietly == nil else { return false }
        let says = Task { await asksToLeave() }
        leaving.quietly = says
        defer { leaving.quietly = nil }
        return await says.value
    }

    private func asksToLeave() async -> Bool {
        let leaving = asked.leaving
        if leaving.agreed || agent || web.url == nil || !web.responds(to: PageLeaving.ask) { return true }
        guard !leaving.decides, !leaving.asks else { return false }   // its question is up already
        (leaving.decides, leaving.asked, leaving.told) = (true, false, nil)
        defer { leaving.decides = false }
        return await withCheckedContinuation { said in
            leaving.said = said
            // First something small to answer: WebKit closes a page that says nothing within 50 ms, and one that is out
            // of sight takes longer to wake.
            web.evaluateJavaScript("0", in: nil, in: Self.world) { [weak self] _ in self?.tryToClose() }
            leaving.clock.after(asked.hangs ? 0 : 3) { [weak self] in self?.saysNothing() }
        }
    }

    /// The page says nothing, and can't be asked whether what was typed on it is saved. The user is asked, unless the
    /// tab has gone meanwhile.
    private func saysNothing() {
        let leaving = asked.leaving
        guard !holds.typed.isEmpty, !leaving.agreed else { return _ = leaving.answer(true) }
        guard leaving.quietly == nil else { return _ = leaving.answer(false) }
        Task {
            guard leaving.said != nil else { return }   // the page has said meanwhile that it may go
            leaving.answer(await askUser())
        }
    }

    /// WebKit closes the page. It also says so when it had no answer within 50 ms, as on a busy Mac: then the page's
    /// question is on its way still, and comes before the page does anything else. After a no the page has as long to
    /// say that it heard it, and is closed too if that takes more.
    /// Returns whether it was asked by Kelp.
    func closes() -> Bool {
        let leaving = asked.leaving
        guard leaving.said != nil else { return Date().timeIntervalSince(leaving.stayed) < 3 }
        guard let told = leaving.told else { return true }   // it's about the last time, and the page was told to stay
        web.evaluateJavaScript("0", in: nil, in: Self.world) { _ in
            if leaving.told == told, !leaving.asks { leaving.answer(true) }
        }
        return true
    }

    /// Limit: what was typed on a page that an agent opened goes with the agent's chat, without a question.
    func goesWithItsChat() { asked.leaving.agreed = true }

    /// Without a question the page says so at once, or in `webViewDidClose`.
    private func tryToClose() {
        guard asked.leaving.said != nil, !asked.leaving.asks, let method = web.method(for: PageLeaving.ask) else {
            return   // or the user is asked already, as it said nothing for so long
        }
        asked.leaving.told = UUID()
        typealias Ask = @convention(c) (NSObject, Selector) -> Bool
        if unsafeBitCast(method, to: Ask.self)(web, PageLeaving.ask) { asked.leaving.answer(true) }
    }

    /// What WebKit calls when a page the user did something on wants them asked first (`beforeunload`).
    /// Limit: it isn't public. Without it such a page goes without a question.
    @objc(_webView:runBeforeUnloadConfirmPanelWithMessage:initiatedByFrame:completionHandler:)
    func webView(
        _ webView: WKWebView, asksBeforeLeaving message: String, in frame: WKFrameInfo,
        answer: @escaping @MainActor (Bool) -> Void
    ) {
        let leaving = asked.leaving
        leaving.clock.cancel()
        if leaving.agreed { return answer(true) }
        if leaving.quietly != nil || leaving.asks {
            leaving.stayed = Date()
            answer(false)
            if !leaving.asks { leaving.answer(false) }
            return
        }
        if agent || agentAnswers {
            noteDialog("the page asked before it was left → left")
            return answer(true)
        }
        Task {
            let goes = await askUser()
            if !goes { leaving.stayed = Date() }
            answer(goes)
            // If it goes, `webViewDidClose` comes, once its other frames were asked too, or never if it hangs now.
            if goes { leaving.clock.after(3) { leaving.answer(true) } }
            guard !goes, !leaving.answer(false) else { return }
            // WebKit goes on giving out the address it stayed for, as loading, until the page tells its own again.
            web.evaluateJavaScript("history.replaceState(history.state, '')", in: nil, in: Self.world)
        }
    }

    private func askUser() async -> Bool {
        let leaving = asked.leaving
        // What is open in a locked space isn't told.
        let question =
            isShut ? String(localized: "Leave this page?") : String(localized: "Leave “\(ownTitle)”?")
        let alert = NSAlert(
            question: question, detail: String(localized: "What you changed on it may not be saved."),
            action: String(localized: "Leave"), cancel: String(localized: "Stay"))
        (leaving.asks, leaving.asked) = (true, true)
        defer { leaving.asks = false }
        return await runSheet(alert, on: asksOn) == .alertFirstButtonReturn
    }
    /// One out of sight, behind another tab or as an agent has it, asks on the main window.
    private var asksOn: NSWindow? {
        [park == nil ? web.window : nil, app.workbench.mainWindow].compactMap(\.self).first(where: \.isVisible)
    }

    /// Whether a form is sent once more, as Reload and Back do with the page that answers it.
    /// Limit: a part of a page that answers a form of its own sends it again without a word.
    func sendsAgain() async -> Bool {
        if agent || agentAnswers {
            noteDialog("the page answers a form → the form was sent again")
            return true
        }
        if isShut { return false }   // what is open in a locked space isn't told
        let alert = NSAlert(
            question: String(localized: "Send the form again?"),
            detail: String(
                localized:
                    "This page is the answer to a form you sent. Sending it again can repeat an order or a payment."),
            action: String(localized: "Send Again"), cancel: String(localized: "Cancel"))
        return await runSheet(alert, on: asksOn) == .alertFirstButtonReturn
    }
}

extension BrowserPlace {
    /// Limit: a page that only drew or picked something, with no text typed, isn't asked when Kelp quits.
    private var typedOn: [BrowserTab] {
        (Array(live.values) + small.map(\.page) + [glance?.page].compactMap(\.self)).filter { !$0.holds.typed.isEmpty }
    }

    var losesByQuitting: Bool { !typedOn.isEmpty || Downloads.of(app).areComing }

    func mayQuit() async -> QuitAnswer {
        var asked = false
        for page in typedOn {
            guard await page.mayLeave() else { return .stay }
            asked = asked || page.asked.leaving.asked
        }
        guard Downloads.of(app).areComing else { return asked ? .quit : .notAsked }
        return await confirm(
            String(localized: "Quit while files are downloading?"),
            detail: String(localized: "What came of them so far is deleted."), action: String(localized: "Quit"),
            cancel: String(localized: "Cancel")) ? .quit : .stay
    }

    /// Asks the pages of several tabs before any of them closes, so with one that stays all do.
    func closePages(of ids: [String]) async -> Bool {
        let pages = ids.compactMap { live[$0] }
        for page in pages { guard await page.mayLeave() else { return false } }
        for page in pages {
            page.asked.leaving.agreed = true
            _ = await page.close()
        }
        return true
    }
}
