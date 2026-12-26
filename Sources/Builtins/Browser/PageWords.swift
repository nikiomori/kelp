// A field under a part of a page, to write about it to an agent: under the words selected there, for the chat beside
// the page, and under what "Send to…" was chosen for in the menu (PageSend.swift).
import AppKit
import Core
import DesignKit
import KelpKit
import WebKit
import os

/// Follows what is selected on a page of the user's and holds the field under it. The selection stays as it is, and the
/// keys stay with the page until the user clicks the field. One the user asked for in the menu has the keys at once.
/// Limit: in a window the page itself opened, which shares its opener's scripts, the field comes from the menu alone
/// and stays where it is as the page scrolls.
@MainActor
final class PageWords: NSObject, WKScriptMessageHandler {
    private static let handler = "kelpSelected"
    private weak var tab: BrowserTab?
    private(set) var field: WordsField?
    /// Round the picture the field is about.
    private(set) var ring: PictureRing?
    /// Over the page while a part of it is chosen and written about.
    private(set) var cut: PageCut?
    /// What the field is about, and where that is, in the page's own points.
    private var bit = PageBit.words(""), place = NSRect.zero
    /// Whom the field names, and who gets it.
    private(set) var target: AskChoices.Target?
    /// Whether the user asked for the field, or chose whom it is for: it no longer goes along with the chat in sight.
    private var isAsked = false
    private var picture: Task<PagePicture?, Never>?
    /// What the page the field is about was called, and whether the tab shows another by now.
    private(set) var page = "", isGone = false
    /// Sends what was typed about a part of the page. Returns whether it arrived.
    lazy var send: @MainActor (_ typed: String, PageBit, AskChoices.Target) async -> Bool = { [weak self] in
        guard let self, let tab, let home = tab.home else { return false }
        let page = page
        var said = (selection: "", text: "")
        switch $1 {
        case .page, .words: if !isGone { said = await tab.said() }
        case .link, .picture, .part: break
        }
        let text = await tab.handover(
            $0, about: $1, on: (page, said.selection, said.text), picture: await picture?.value, to: $2)
        return await home.write(text, to: $2)
    }

    func follow(_ tab: BrowserTab) {
        self.tab = tab
        guard !tab.openedByPage, tab.previewFile == nil else { return }
        let content = tab.web.configuration.userContentController
        content.add(WeakHandler(self), contentWorld: BrowserTab.world, name: Self.handler)
        content.addUserScript(
            WKUserScript(
                source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: BrowserTab.world))
    }

    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        heard(message.body as? [String: Any] ?? [:])
    }

    /// `said` has the place of what the field is about, with the words when they are selected, or nothing once the user
    /// is done with it on the page. A field with something typed in it stays then, about the same.
    func heard(_ said: [String: Any]) {
        guard cut == nil else { return }   // the frame stays where it is
        guard let at = said["at"] as? [Double], at.count == 4 else {
            return field?.typed.isEmpty == true ? close() : ()
        }
        if let picked = said["words"] as? String, bit != .words(picked) || field == nil {
            if isAsked || isGone {
                guard field?.typed.isEmpty != false else { return }
                close()
            }
            bit = .words(picked)
        } else if field == nil {
            return
        }
        place = NSRect(x: at[0], y: at[1], width: at[2], height: at[3])
        show()
    }

    /// Opens the field under what was clicked at `point` of the web view, with the keys in it.
    /// In a frame of the page (`isFramed`) nothing says where that is but the click.
    func write(about bit: PageBit, to target: AskChoices.Target, at point: NSPoint, isFramed: Bool = false) {
        guard let tab, field?.isSending != true else { return }
        let zoom = tab.web.pageZoom * tab.web.magnification
        let clicked = NSRect(x: point.x / zoom, y: point.y / zoom, width: 0, height: 0)
        Task {
            let place = isFramed ? clicked : await self.place(of: bit, in: tab, clicked: clicked)
            guard field?.isSending != true else { return }
            let typed = field?.typed ?? ""
            close()
            (self.bit, self.target, self.place, isAsked) = (bit, target, place, true)
            show()
            if case .picture(let address) = bit {
                let spot = scaled(place, by: zoom)
                picture = Task { await tab.picture(at: address, standing: spot) }
            }
            field?.typed = typed   // what was written about something else on the page isn't lost
            field?.takeKeys()
        }
    }

    /// Asks for a frame over the page, and opens the field under it. Another one can be dragged in its place.
    func cut(for target: AskChoices.Target) {
        guard let tab, let room = tab.web.superview, field?.isSending != true else { return }
        if cut != nil, field == nil { return leave() }   // the key again
        let typed = field?.typed ?? ""
        close()
        let cut = PageCut(over: tab.web)
        cut.onCancel = { [weak self] in self?.leave() }
        cut.canDrag = { [weak self] in self?.field?.isSending != true }
        cut.onPart = { [weak self, weak tab] part in
            guard let self, let tab else { return }
            picture?.cancel()
            picture = Task { await tab.look(at: part) }
            let zoom = tab.web.pageZoom * tab.web.magnification, isFirst = field == nil
            place = scaled(part, by: 1 / zoom)
            if isFirst { (bit, self.target, isAsked) = (.part, target, true) }
            show()
            if isFirst { field?.typed = typed }
            field?.takeKeys()
        }
        cut.translatesAutoresizingMaskIntoConstraints = false
        room.addSubview(cut)
        NSLayoutConstraint.activate([
            cut.leadingAnchor.constraint(equalTo: tab.web.leadingAnchor),
            cut.trailingAnchor.constraint(equalTo: tab.web.trailingAnchor),
            cut.topAnchor.constraint(equalTo: tab.web.topAnchor),
            cut.bottomAnchor.constraint(equalTo: tab.web.bottomAnchor)
        ])
        self.cut = cut
        cut.window?.makeFirstResponder(cut)
    }

    /// Where the page says it is, or the click when it can't (a PDF, a frame inside the page).
    private func place(of bit: PageBit, in tab: BrowserTab, clicked: NSRect) async -> NSRect {
        do {
            let said = try await tab.web.callAsyncJavaScript(
                "return globalThis.kelpHold ? kelpHold(kind, x, y) : null",
                arguments: ["kind": bit.name, "x": clicked.minX, "y": clicked.minY], contentWorld: BrowserTab.world)
            if let at = said as? [Double], at.count == 4 {
                return NSRect(x: at[0], y: at[1], width: at[2], height: at[3])
            }
        } catch { Logger.kelp("browser").debug("a page didn't say where a part of it is: \(error)") }
        return clicked
    }

    private func scaled(_ place: NSRect, by zoom: CGFloat) -> NSRect {
        NSRect(x: place.minX * zoom, y: place.minY * zoom, width: place.width * zoom, height: place.height * zoom)
    }

    private func show() {
        guard let tab, let room = tab.web.superview, field?.isSending != true else { return }
        if !isAsked {
            guard let session = tab.home?.chatToWrite else { return }
            target = .chat(session.id, title: session.displayTitle)
        }
        guard let target else { return }
        if field == nil { (page, isGone) = (tab.called, false) }
        let field = field ?? made(), there = scaled(place, by: tab.web.pageZoom * tab.web.magnification)
        if case .picture = bit, there.width > 0 {
            let ring = ring ?? PictureRing()
            if ring.superview !== room { room.addSubview(ring) }
            ring.stand(round: room.convert(there, from: tab.web))
            self.ring = ring
        }
        if field.superview !== room { room.addSubview(field) }
        self.field = field
        field.show(name(of: target, in: tab.app), icon(of: target, in: tab.app), about: bit)
        field.frame = room.convert(
            WordsField.stand(under: there, in: tab.web.bounds.size, height: field.fittingSize.height), from: tab.web)
    }

    private func name(of target: AskChoices.Target, in app: AppModel) -> String {
        switch target {
        case .chat(let id, let title): app.session(id).map(app.catalog.displayName) ?? title
        case .new(_, let title): String(localized: "New chat in \(title)")
        }
    }
    private func icon(of target: AskChoices.Target, in app: AppModel) -> NSImage? {
        switch target {
        case .chat(let id, _): app.catalog.icon(app.session(id)?.agent)
        case .new: app.catalog.icon(app.catalog.defaultAgent)
        }
    }

    private func made() -> WordsField {
        let field = WordsField()
        field.onSend = { [weak self] in self?.go() }
        field.onClose = { [weak self] in self?.leave() }
        field.onName = { [weak self] in self?.choose() }
        // Under words that were only selected it is for the chat in sight.
        track(owner: field, now: false) { [weak self] in
            self?.tab?.home?.chatToWrite?.id
        } changed: { [weak self] now in
            guard let self, !isAsked, case .chat(let id, _)? = target, now != id else { return }
            if self.field?.isSending != true { close() }
        }
        return field
    }

    /// Another chat, or a new one, for what is typed.
    func others() -> NSMenu {
        let menu = NSMenu()
        guard let app = tab?.app else { return menu }
        let choices = AskChoices(app)
        for (chat, project) in choices.chats {
            menu.add("\(name(of: chat, in: app)) · \(project)") { [weak self] in self?.take(chat) }
                .state = chat.id == target?.id ? .on : .off
        }
        guard !choices.projects.isEmpty else { return menu }
        menu.addItem(.sectionHeader(title: String(localized: "New Chat")))
        for project in choices.projects {
            guard case .new(_, let title) = project else { continue }
            menu.add(title) { [weak self] in self?.take(project) }.state = project.id == target?.id ? .on : .off
        }
        return menu
    }
    private func choose() { field?.name.popUpMenuBelow(others()) }
    private func take(_ target: AskChoices.Target) {
        (self.target, isAsked) = (target, true)
        show()
        field?.takeKeys()
    }

    /// The tab goes to another page. A field on its way stays, for what is typed in it, until it has arrived.
    func left() {
        guard field?.isSending == true else { return close() }
        isGone = true
        ring?.removeFromSuperview()
        cut?.removeFromSuperview()
        (ring, cut) = (nil, nil)
    }
    func close() {
        field?.removeFromSuperview()
        ring?.removeFromSuperview()
        cut?.removeFromSuperview()
        picture?.cancel()
        (field, ring, cut, picture, isAsked) = (nil, nil, nil, nil, false)
    }
    /// The keys go back to the page.
    private func leave() {
        close()
        tab?.focus()
    }

    private func go() {
        guard let field, !field.isSending, let target else { return }
        field.isSending = true
        Task {
            let sent = await send(field.typed, bit, target)
            field.isSending = false
            if sent, field === self.field { leave() }
        }
    }

    /// Says what the user selected and where it is while the page scrolls, and that nothing is once it isn't. What is
    /// selected in a field of the page's is being written there. `kelpHold` does the same for what was clicked, until
    /// the next click on the page.
    private static let script = """
        (() => {
          let shown = false, held = null;
          const say = m => webkit.messageHandlers.\(handler).postMessage(m);
          const typed = n => { const e = n?.nodeType === 1 ? n : n?.parentElement;
            return !e || e.isContentEditable || !!e.closest('input, textarea') };
          const gone = () => { if (shown) { shown = false; held = null; say({}) } };
          const four = r => [r.x, r.y, r.width, r.height];
          const look = () => {
            const s = getSelection(), words = String(s).trim();
            if (!s.rangeCount || words.length < 2 || typed(s.anchorNode)) return gone();
            const r = s.getRangeAt(0).getBoundingClientRect();
            if (!r.width || !r.height) return gone();
            shown = true;
            say({ words: words.slice(0, \(BrowserTab.inlineMost)), at: four(r) });
          };
          const follow = () => held.isConnected === false ? gone() : say({ at: four(held.getBoundingClientRect()) });
          const again = () => { if (shown) held ? follow() : look() };
          const done = () => { held = null; look() };
          globalThis.kelpHold = (kind, x, y) => {
            const s = getSelection();
            held = kind === 'words' && s.rangeCount && !s.isCollapsed ? s.getRangeAt(0).cloneRange()
              : globalThis.kelpOn?.[kind] || { getBoundingClientRect: () => new DOMRect(x, y, 0, 0) };
            shown = true;
            return four(held.getBoundingClientRect());
          };
          addEventListener('mouseup', e => { if (e.isTrusted && e.button === 0) setTimeout(done, 0) }, true);
          document.addEventListener('selectionchange', () => { if (!held && getSelection().isCollapsed) gone() });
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
}

/// The field: whose chat it is, what to write, and Send. With nothing typed the part of the page goes alone.
@MainActor
final class WordsField: NSView, NSTextFieldDelegate {
    private let icon = NSImageView(), field = NSTextField()
    /// Whose chat it is. A click chooses another.
    let name = PointerButton(frame: .zero)
    var onSend: () -> Void = {}, onClose: () -> Void = {}, onName: () -> Void = {}
    private(set) lazy var send = TextButton(String(localized: "Send")) { [weak self] in self?.onSend() }
    var typed: String {
        get { field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
        set { field.stringValue = newValue }
    }
    var isSending = false {
        didSet { (send.isEnabled, name.isEnabled, field.isEditable) = (!isSending, !isSending, !isSending) }
    }

    init() {
        super.init(frame: .zero)
        name.font = .ui(TextSize.row)
        name.contentTintColor = .secondaryLabelColor
        name.lineBreakMode = .byTruncatingTail
        name.image = .symbol("chevron.down", "")
        (name.imagePosition, name.imageHugsTitle) = (.imageTrailing, true)
        name.symbolConfiguration = .chrome(Metrics.iconTiny)
        name.onClick = { [weak self] in self?.onName() }
        name.toolTip = String(localized: "Choose another chat")
        field.placeholderString = String(localized: "Write about this")
        field.font = .ui(TextSize.body)
        (field.isBordered, field.drawsBackground, field.focusRingType) = (false, false, .none)
        field.lineBreakMode = .byTruncatingTail
        field.delegate = self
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

    func show(_ chat: String, _ logo: NSImage?, about bit: PageBit) {
        name.title = chat
        icon.image = logo
        let (what, tip) =
            switch bit {
            case .words:
                (
                    String(localized: "Write about the selected words"),
                    String(localized: "Send the selected words to \(chat)")
                )
            case .picture:
                (String(localized: "Write about the picture"), String(localized: "Send the picture to \(chat)"))
            case .part: (String(localized: "Write about this part"), String(localized: "Send this part to \(chat)"))
            case .link: (String(localized: "Write about the link"), String(localized: "Send the link to \(chat)"))
            case .page: (String(localized: "Write about the page"), String(localized: "Send the page to \(chat)"))
            }
        field.setAccessibilityLabel(what)
        send.toolTip = tip
    }
    func takeKeys() { window?.makeFirstResponder(field) }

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
