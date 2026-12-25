// A field under the words selected on a page, to write about them to the chat beside it.
import AppKit
import Core
import DesignKit
import KelpKit
import WebKit

/// Follows what is selected on a page of the user's and holds the field under it. The selection stays as it is, and the
/// keys stay with the page until the user clicks the field.
/// Limit: not in a window the page itself opened, which shares its opener's scripts.
@MainActor
final class PageWords: NSObject, WKScriptMessageHandler {
    private static let handler = "kelpSelected"
    private weak var tab: BrowserTab?
    private(set) var field: WordsField?
    /// What is selected, and where, in the page's own points.
    private var words = "", place = NSRect.zero
    /// Whom the field names, and gets the words.
    private var chat: String?
    /// Sends what was typed with the selected words. Returns whether they arrived.
    lazy var send: @MainActor (_ typed: String, _ words: String, _ chat: String) async -> Bool = { [weak self] in
        guard let tab = self?.tab, let home = tab.home else { return false }
        return await home.write($0, about: $1, on: tab, to: $2)
    }

    func follow(_ tab: BrowserTab) {
        guard !tab.openedByPage, tab.previewFile == nil else { return }
        self.tab = tab
        let content = tab.web.configuration.userContentController
        content.add(WeakHandler(self), contentWorld: BrowserTab.world, name: Self.handler)
        content.addUserScript(
            WKUserScript(
                source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: BrowserTab.world))
    }

    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        heard(message.body as? [String: Any] ?? [:])
    }

    /// `said` has the selected words and their place, or nothing once they aren't selected any more. A field with
    /// something typed in it stays then, about the same words.
    func heard(_ said: [String: Any]) {
        guard let picked = said["words"] as? String, let at = said["at"] as? [Double], at.count == 4 else {
            return field?.typed.isEmpty == true ? close() : ()
        }
        (words, place) = (picked, NSRect(x: at[0], y: at[1], width: at[2], height: at[3]))
        show()
    }

    private func show() {
        guard let tab, let room = tab.web.superview, let session = tab.home?.chatToWrite, field?.isSending != true
        else { return }
        let field = field ?? made()
        if field.superview !== room { room.addSubview(field) }
        self.field = field
        chat = session.id
        field.show(tab.app.catalog.displayName(session), tab.app.catalog.icon(session.agent))
        let zoom = tab.web.pageZoom * tab.web.magnification
        let there = NSRect(
            x: place.minX * zoom, y: place.minY * zoom, width: place.width * zoom, height: place.height * zoom)
        field.frame = room.convert(
            WordsField.stand(under: there, in: tab.web.bounds.size, height: field.fittingSize.height), from: tab.web)
    }

    private func made() -> WordsField {
        let field = WordsField()
        field.onSend = { [weak self] in self?.go() }
        field.onClose = { [weak self] in self?.leave() }
        // It is for the chat in sight.
        track(owner: field, now: false) { [weak self] in
            self?.tab?.home?.chatToWrite?.id
        } changed: { [weak self] in
            if let self, $0 != chat, self.field?.isSending != true { close() }
        }
        return field
    }

    func close() {
        field?.removeFromSuperview()
        field = nil
    }
    /// The keys go back to the page.
    private func leave() {
        close()
        tab?.focus()
    }

    private func go() {
        guard let field, !field.isSending, let chat else { return }
        field.isSending = true
        Task {
            let sent = await send(field.typed, words, chat)
            field.isSending = false
            if sent, field === self.field { leave() }
        }
    }

    /// Says what the user selected and where it is while the page scrolls, and that nothing is once it isn't. What is
    /// selected in a field of the page's is being written there.
    private static let script = """
        (() => {
          let shown = false;
          const say = m => webkit.messageHandlers.\(handler).postMessage(m);
          const typed = n => { const e = n?.nodeType === 1 ? n : n?.parentElement;
            return !e || e.isContentEditable || !!e.closest('input, textarea') };
          const gone = () => { if (shown) { shown = false; say({}) } };
          const look = () => {
            const s = getSelection(), words = String(s).trim();
            if (!s.rangeCount || words.length < 2 || typed(s.anchorNode)) return gone();
            const r = s.getRangeAt(0).getBoundingClientRect();
            if (!r.width || !r.height) return gone();
            shown = true;
            say({ words: words.slice(0, 3000), at: [r.x, r.y, r.width, r.height] });
          };
          const again = () => { if (shown) look() };
          addEventListener('mouseup', e => { if (e.isTrusted && e.button === 0) setTimeout(look, 0) }, true);
          document.addEventListener('selectionchange', () => { if (getSelection().isCollapsed) gone() });
          addEventListener('scroll', again, { capture: true, passive: true });
          addEventListener('resize', again);
          addEventListener('keydown', e => { if (e.key === 'Escape') gone() }, true);
        })();
        """
}

extension BrowserPlace {
    /// The chat beside the pages, unless it asks something: the words would be typed into its question.
    var chatToWrite: Session? {
        guard app.workbench.sight == .both, let session = chat.flatMap(app.session), session.isAgent,
            ![.waiting, .exited].contains(session.status)
        else { return nil }
        return session
    }

    /// Sends the user's words about some of a page's to a chat. The page and the keys stay where they are.
    fileprivate func write(_ typed: String, about words: String, on page: BrowserTab, to chat: String) async -> Bool {
        let here = AgentCatalog.host(app.worktree(app.session(chat)?.worktreeId)) == nil
        let text = await page.handover(typed, about: words, readsFiles: here)
        return await app.call(SessionSend(id: chat, text: text, enter: true)) != nil
    }
}

/// The field: whose chat it is, what to write, and Send. With nothing typed the selected words go alone.
@MainActor
final class WordsField: NSView, NSTextFieldDelegate {
    private let icon = NSImageView(), name = NSTextField(labelWithString: ""), field = NSTextField()
    var onSend: () -> Void = {}, onClose: () -> Void = {}
    private(set) lazy var send = TextButton(String(localized: "Send")) { [weak self] in self?.onSend() }
    var typed: String { field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isSending = false {
        didSet { (send.isEnabled, field.isEditable) = (!isSending, !isSending) }
    }

    init() {
        super.init(frame: .zero)
        name.font = .ui(TextSize.row)
        name.textColor = .secondaryLabelColor
        name.lineBreakMode = .byTruncatingTail
        field.placeholderString = String(localized: "Write about this")
        field.font = .ui(TextSize.body)
        (field.isBordered, field.drawsBackground, field.focusRingType) = (false, false, .none)
        field.lineBreakMode = .byTruncatingTail
        field.delegate = self
        field.setAccessibilityLabel(String(localized: "Write about the selected words"))
        send.isMain = true
        let row = NSStackView(views: [icon, name, field, send])
        row.spacing = Metrics.gap
        row.edgeInsets = NSEdgeInsets(
            top: Metrics.gap, left: Metrics.gapWide, bottom: Metrics.gap, right: Metrics.gap)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pin(FloatingCard(row))
        name.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 1 / 3).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    func show(_ chat: String, _ logo: NSImage?) {
        name.stringValue = chat
        icon.image = logo
        send.toolTip = String(localized: "Send the selected words to \(chat)")
    }

    /// Under the words, or over them where there is no room, and never past the page's edges. The page's top is 0.
    nonisolated static func stand(under words: NSRect, in page: NSSize, height: CGFloat) -> NSRect {
        let inset = Metrics.inset, width = min(Metrics.codeCardWidth, page.width - 2 * inset)
        let x = min(max(words.minX, inset), page.width - inset - width)
        let under = words.maxY + Metrics.gap, over = words.minY - Metrics.gap - height
        let last = page.height - inset - height
        let y = under <= last ? under : over >= inset ? over : last
        return NSRect(x: x, y: max(y, inset), width: width, height: height)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.insertNewline(_:)): onSend()
        case #selector(NSResponder.cancelOperation(_:)): onClose()
        default: return false
        }
        return true
    }
}
