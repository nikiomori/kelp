import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// The chat view in a pane: what draws it, its state, and its field.
@MainActor
struct ChatSurface {
    let model: ChatModel, field: ChatField.Handle, view: ChatHost, finder: ChatFinder
    func focus() { view.focus() }
    /// Where the keys are: in a message being changed, or in the one under the conversation. What is given goes there.
    private var taker: ChatField.Handle { field.changed.flatMap { $0.hasKeys ? $0 : nil } ?? field }
    func insert(_ text: String) {
        if taker === field { model.draft.paste(text) }   // dropped words are no more the user's own than pasted ones
        if !taker.insert(text) { model.draft.text += (model.draft.text.isEmpty ? "" : " ") + text }
    }
    func attach(_ paths: [String]) {
        if taker === field { model.draft.add(paths) } else { model.editing?.draft.add(paths) }
    }
    func focusTaker() { taker.focus() }
}

/// The chat's view in its pane. A click in it puts the keys in the field, as a click on a terminal does, unless what was
/// clicked takes them itself (the field, text being selected).
final class ChatHost: NSHostingView<ChatView> {
    private var drag: ChatDrag?
    private var words: String?, link: URL?   // what a right-click is on: selected words, or a link
    private var keys: Any?
    private var glance: ChatGlance?

    required init(rootView: ChatView) {
        super.init(rootView: rootView)
        glance = ChatGlance(rootView.model, in: self)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            glance?.leave()
            rootView.model.voice.left(rootView.model)
        } else {
            rootView.model.voice.came(rootView.model)
        }
        if let keys { NSEvent.removeMonitor(keys) }
        keys = window.flatMap { _ in
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated { self?.typed(event) }   // local monitors run on the main thread
                return event
            }
        }
    }

    /// Words of the page that were clicked or selected keep the keys, for ⌘C and ⇧→, and drop every letter: what is
    /// typed goes into the field, where its caret was. So do what is pasted there and ⌫.
    func typed(_ event: NSEvent) {
        guard event.window === window, let words = window?.firstResponder as? NSView, words.isDescendant(of: self),
            words is ChatSelectionView || (words as? NSTextView)?.isEditable == false,
            PaneView.isPaste(event) || Self.isTyped(event)
        else { return }
        rootView.field.written.focus(atEnd: false)
    }
    private static func isTyped(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .function]),
            let letter = event.characters?.unicodeScalars.first
        else { return false }
        return letter.properties.generalCategory != .control || letter == "\u{7F}"
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        guard (window?.firstResponder as? NSView)?.isDescendant(of: self) != true else { return }
        focus()
    }

    /// Gives the keys to the field. An ended chat has none and takes them itself, so that ⌘W closes it and not the tab
    /// beside it. The field has them again once its agent runs.
    func focus() {
        if hasEnded { window?.makeFirstResponder(self) }
        rootView.field.focus()
    }
    override var acceptsFirstResponder: Bool { hasEnded || super.acceptsFirstResponder }
    private var hasEnded: Bool { rootView.model.session?.status == .exited }

    /// The message's menu, under what can be done with the selected words or the link that is clicked.
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event), model = rootView.model
        guard let own = words.map({ model.menu(for: $0, rootView.field) }) ?? link.map({ model.menu(for: $0) }) else {
            return menu
        }
        guard let menu, let first = menu.items.first else { return own }
        if first.title == own.items.first?.title { menu.removeItem(first) }   // Copy is of the words then
        if !menu.items.isEmpty { menu.insertItem(.separator(), at: 0) }
        for item in own.items.reversed() {
            own.removeItem(item)
            menu.insertItem(item, at: 0)
        }
        return menu
    }

    /// What is selected of the text `view` is, under a right-click at `point` in the window. `hitTest` asks this, so
    /// nothing here may look for the view at that point, as `characterIndexForInsertion` does: it went on for ever.
    static func selected(in view: NSView, at point: NSPoint) -> String? {
        guard let editor = view as? NSTextView, !editor.isEditable, ChatSelectionView.field(of: editor) != nil,
            let place = editor.window?.convertPoint(toScreen: point)
        else { return nil }
        let range = editor.selectedRange()
        guard NSLocationInRange(editor.characterIndex(for: place), range) else { return nil }
        return (editor.string as NSString).substring(with: range)
    }

    /// A right-click on words opens the message's menu. SwiftUI's selectable text would take it and open the Mac's.
    override func hitTest(_ point: NSPoint) -> NSView? {
        (words, link) = (nil, nil)
        guard let hit = super.hitTest(point), let event = Builtins.currentEvent() else { return super.hitTest(point) }
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) { glance?.card.close() }
        press(on: hit, event)
        guard event.type == .rightMouseDown || event.type == .leftMouseDown && event.modifierFlags.contains(.control)
        else { return hit }
        let place = event.locationInWindow
        if let area = window?.firstResponder as? ChatSelectionView, area.isSelected(at: place) {
            words = area.text
        } else if let field = ChatSelectionView.field(of: hit) {
            words = Self.selected(in: hit, at: place)
            link = words == nil ? ChatSelectionView.link(in: field, at: place) : nil
        } else {
            guard !(hit is NSText),
                // The one way it says what is selected: to the Services menu.
                let text = hit.validRequestor(forSendType: .string, returnType: nil) as? NSServicesMenuRequestor,
                text === hit
            else { return hit }
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            if text.writeSelection?(to: board, types: [.string]) == true {
                words = board.string(forType: .string).flatMap { $0.isEmpty ? nil : $0 }
            }
        }
        return menu(for: event) == nil ? hit : self   // words with no menu of the chat's keep their own
    }

    /// Watches a press on an answer's words, for a drag that leaves the text it began in. What was selected across an
    /// answer isn't any more.
    private func press(on hit: NSView, _ event: NSEvent) {
        guard event.type == .leftMouseDown, event.window === window, !event.modifierFlags.contains(.control) else {
            return
        }
        if window?.firstResponder is ChatSelectionView { window?.makeFirstResponder(nil) }
        drag?.end()
        drag = event.clickCount == 1 ? ChatDrag(on: hit, at: event.locationInWindow, in: self) : nil
    }
}

/// Showing a chat as Kelp draws it. It lies over the terminal, which stays attached and keeps its size, so the agent
/// notices nothing, and ends above the pane's own bars and cards (ended, plan limit, database change).
extension PaneView {
    func focus() { if let chat { chat.focus() } else { ghostty?.focus() } }
    /// A click on a bar of the pane's own ("Ended") gives the pane the keys, unless something in it has them.
    override func mouseDown(with event: NSEvent) {
        if (window?.firstResponder as? NSView)?.isDescendant(of: self) != true { focus() }
    }

    /// Inserts text dropped or dictated into the prompt.
    func insert(_ text: String) { if let chat { chat.insert(text) } else { ghostty?.insert(text) } }

    func showChat(_ on: Bool) {
        guard on != (chat != nil) else { return }
        if on {
            let model = ChatModel(id: sessionId, app: app), field = ChatField.Handle()
            model.askedElsewhere = askCard?.isHidden == false
            model.isOther = isOther
            if !model.isBot { model.showTerminal = { [weak self] in self?.turnToTerminal(byHand: $0) } }
            field.paste = { [weak self] in self?.pasteInChat($0) ?? false }
            field.attach = { [weak self] in Task { await self?.attachFiles() } }
            let view = ChatHost(
                rootView: ChatView(model: model, watched: Watched(.conversation, in: app), field: field))
            field.chat = view
            view.sizingOptions = []   // it takes the terminal's place, whatever is in it
            view.translatesAutoresizingMaskIntoConstraints = false
            if let ghostty {
                addSubview(view, positioned: .above, relativeTo: ghostty)
            } else {
                addSubview(view, positioned: .below, relativeTo: nil)
            }
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: lines.bottomAnchor),
                view.leadingAnchor.constraint(equalTo: leadingAnchor),
                view.trailingAnchor.constraint(equalTo: trailingAnchor),
                view.bottomAnchor.constraint(equalTo: foot.topAnchor)
            ])
            model.voice.moves(sessionId, to: model)
            chat = ChatSurface(
                model: model, field: field, view: view,
                finder: ChatFinder(model: model, over: view) { [weak field] in field?.focus() })
            if findBar?.isHidden == false { findBar?.close() }   // it looks through the terminal, now under the chat
        } else {
            chat?.model.keepDraft()
            Voice.of(app).moves(sessionId, to: nil)
            chat?.finder.remove()
            chat?.view.removeFromSuperview()
            chat = nil
        }
        ghostty?.isHidden = on
        overviewCard?.isHidden = on   // the chat asks it itself
        corner?.isHidden = on   // the chat has its own
        onChatShown?(on)
    }

    /// The user's choice of view, kept for this chat and for the next one opened.
    func chooseChat(_ on: Bool) {
        ChatViews(app: app).choose(sessionId, chat: on)
        showChat(on)
        focus()
    }

    /// Shows this chat's terminal for something only it can show. That says nothing of the next chat. Unless its button
    /// was clicked, the terminal gets the keys only from the chat: whoever types elsewhere goes on there.
    private func turnToTerminal(byHand: Bool) {
        let wereFree = window?.keysAreFree != false
        ChatViews(app: app).keep(sessionId, chat: false)
        showChat(false)
        if byHand || !wereFree && window?.keysAreFree == true { focus() }
    }
}

/// Chat | Terminal at the end of a chat's tab strip, one icon where the strip is narrow. Beside it, while the chat
/// shows, the language it is read in.
@MainActor
final class ChatSwitch {
    private let segments: CapsuleSegments
    private let icon: IconButton
    private let language = TextButton("", symbol: "translate") {}
    private let languageIcon = IconButton(.symbol("translate"), tip: "") {}
    private weak var pane: PaneView?
    let control: TabControl

    init(pane: PaneView) {
        self.pane = pane
        segments = CapsuleSegments(
            labels: [String(localized: "Chat"), String(localized: "Terminal")], name: String(localized: "Show As"))
        segments.controlSize = .small
        icon = IconButton(nil, tip: "", target: nil, action: nil)
        icon.size = .row
        languageIcon.size = .row
        control = TabControl(
            wide: Self.row([language, segments]), narrow: Self.row([languageIcon, icon]), setting: language)
        segments.target = self
        segments.action = #selector(chosen)
        icon.target = self
        icon.action = #selector(flipped)
        language.setAccessibilityRole(.checkBox)
        for button in [language, languageIcon] {
            button.onClick = { [weak self] in
                guard let model = self?.pane?.chat?.model else { return }
                model.translate(all: !model.translates)
            }
        }
        pane.onChatShown = { [weak self] in self?.show(chat: $0) }
        show(chat: pane.chat != nil)
    }

    private static func row(_ views: [NSView]) -> NSStackView {
        let row = NSStackView(views: views)
        row.spacing = Metrics.gapWide
        row.setHuggingPriority(.required, for: .horizontal)
        return row
    }

    private func show(chat: Bool) {
        segments.selectedSegment = chat ? 0 : 1
        let words = chat ? String(localized: "Show Terminal") : String(localized: "Show Chat")
        icon.image = .symbol(chat ? "terminal" : "text.bubble", words)
        icon.toolTip = words
        let model = pane?.chat?.model, name = model?.readsIn.map(ChatTranslation.name)
        for button in [language, languageIcon] { button.isHidden = name == nil }
        guard let model, let name else { return }
        language.title = name.prefix(1).localizedUppercase + name.dropFirst()   // “русский” in a Russian Kelp
        track(owner: model) { [weak model] in
            model?.translates == true
        } changed: { [weak self] in
            self?.show(translates: $0, name)
        }
    }

    private func show(translates on: Bool, _ name: String) {
        let tip = String(localized: "Translate Everything into \(name)")
        language.restFill = on ? .fillSelected : nil
        language.contentTintColor = .controlLabel(on: on)
        language.setAccessibilityValue(on)
        language.toolTip = tip
        languageIcon.isOn = on
        languageIcon.toolTip = tip
    }

    @objc private func chosen() { pane?.chooseChat(segments.selectedSegment == 0) }
    @objc private func flipped() { pane.map { $0.chooseChat($0.chat == nil) } }
}
