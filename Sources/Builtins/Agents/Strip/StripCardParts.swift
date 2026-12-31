// The parts of a card over the agent strip: its header, what the agent asks, and the answers under it.
import AppKit
import Core
import DesignKit
import KelpKit

/// A push button that takes a click even while Kelp is behind other apps.
final class CardButton: NSButton {
    private var run: (() -> Void)?
    convenience init(
        _ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = [], _ run: @escaping () -> Void
    ) {
        self.init(frame: .zero)
        self.title = title
        self.run = run
        bezelStyle = .push
        keyEquivalent = key
        keyEquivalentModifierMask = modifiers
        target = self
        action = #selector(fire)
    }
    /// A key it answers without showing it as its own, such as This Session's ⌥↩: a Return key equivalent would draw
    /// the button as the card's default answer.
    var quietKey: (key: String, modifiers: NSEvent.ModifierFlags)?
    @objc private func fire() { run?() }

    /// The size the system's button had, once the button fills itself.
    private var filled: NSSize?
    override var intrinsicContentSize: NSSize { filled ?? super.intrinsicContentSize }
    /// Draws the button on the accent itself. The system tints a primary button only in the window that has the
    /// keyboard, and a card that opens under the pointer leaves the keyboard where it is.
    func fillItself() {
        filled = super.intrinsicContentSize
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = Metrics.radiusSM
        layer?.cornerCurve = .continuous
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [.foregroundColor: NSColor.white, .font: font ?? .ui(TextSize.body)]
        )
        fill()
    }
    private func fill() {
        guard filled != nil else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        fill()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let quietKey, isEnabled, event.charactersIgnoringModifiers == quietKey.key,
            event.modifierFlags.intersection([.command, .option, .control, .shift]) == quietKey.modifiers
        {
            fire()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// A text button, such as Later or Open in Kelp. It looks quieter than the answers, and it too takes the first click
/// while Kelp is behind other apps.
final class CardLink: PointerButton {
    convenience init(_ title: String, _ run: @escaping () -> Void) {
        self.init(title: title, action: run)
        font = .ui(TextSize.row)
        // It stays quiet through its size and lack of fill, in the label's colour like the card's text.
        contentTintColor = .labelColor
        padding = Metrics.gap / 2
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

extension StripCard {
    /// Whether Kelp is the app in front: tests say.
    static var kelpInFront: @MainActor () -> Bool = { NSApp.isActive }

    /// Builds the card's header: the project, the agent, which of the waiting questions this is, and ✕. The ✕ only
    /// closes the card, and a click on the tile brings it back.
    func header(_ session: Session, position: (Int, Int)?) -> NSView {
        let worktree = app.worktree(session.worktreeId)
        let place = app.groupName(worktree) ?? app.projectName(worktree?.repoId) ?? ""
        let icon = NSImageView()
        icon.wantsLayer = true
        icon.layer?.cornerRadius = Metrics.radiusXS
        icon.layer?.masksToBounds = true
        icon.imageScaling = .scaleProportionallyUpOrDown
        if let repo = app.repo(worktree?.repoId)?.path { ProjectIcon.show(repo, in: icon, app: app) }
        icon.widthAnchor.constraint(equalToConstant: Metrics.appIcon).isActive = true
        icon.heightAnchor.constraint(equalToConstant: Metrics.appIcon).isActive = true
        // A group's card says how many chats ask, then the project.
        let (first, then) =
            isGroup
            ? (String(localized: "\(members.count) chats ask"), place) : (place, app.catalog.displayName(session))
        let name = NSMutableAttributedString(
            string: first,
            attributes: [.font: NSFont.ui(TextSize.caption), .foregroundColor: NSColor.labelColor])
        name.append(
            NSAttributedString(
                string: " · " + then,
                attributes: [.font: NSFont.ui(TextSize.caption), .foregroundColor: NSColor.secondaryLabelColor]))
        let label = NSTextField(labelWithAttributedString: name)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        var views: [NSView] = [icon, label, NSView()]
        if let (index, count) = position {
            let of = NSTextField(labelWithString: String(localized: "\(index) of \(count)"))
            of.font = .uiDigits(TextSize.caption)
            of.textColor = .secondaryLabelColor
            views.append(of)
            counter = of
            counted.append(of)
        }
        if step != nil {
            let arrows = [
                IconButton(.symbol("chevron.left"), tip: String(localized: "Previous Question")) { [weak self] in
                    self?.step?(-1)
                },
                IconButton(.symbol("chevron.right"), tip: String(localized: "Next Question")) { [weak self] in
                    self?.step?(1)
                }
            ]
            views += arrows
            counted += arrows
        }
        views.append(
            IconButton(.symbol("xmark"), tip: String(localized: "Close")) { [weak self] in self?.onEnd(.left) })
        let bar = NSStackView(views: views)
        bar.spacing = Metrics.gap
        return bar
    }

    /// Builds what the agent asks. A permission shows its kind above the whole of what it would do, a question shows
    /// its answers, and anything else shows what the agent said.
    func body(_ session: Session, _ kind: StripCardKind, armed: Bool = false) -> [NSView] {
        switch kind {
        case .permission:
            let (title, detail) = StripModel.permission(session.summary)
            let kept = forSession.map { [note(String(localized: "This Session allows \($0) until this chat ends."))] }
            let command = RoutineAsk(session.summary).flatMap { ask in
                ask.command.map { [note(RoutineAsked.runs(ask)), code($0)] }
            }
            return [heading(title, red: false)] + (detail.map { [code($0)] } ?? []) + (command ?? []) + (kept ?? [])
        case .choices(let labels):
            // A command too long for the card is allowed where all of it shows.
            let about = (session.asksWhole.map { [code($0)] } ?? []) + (session.asksNote.map { [note($0)] } ?? [])
            let buttons = answers(labels, session.keys(of: labels), armed: armed)
            return [heading(session.summary, red: false)] + about + [buttons]
        case .reply, .look:
            if session.status == .working { return [heading(session.displayTitle, red: false)] }
            let plain =
                session.status == .done
                ? String(localized: "Done")
                : session.status == .error ? String(localized: "Failed") : String(localized: "Needs your input")
            let said = heading(session.summary.isEmpty ? plain : session.summary, red: session.status == .error)
            return kind == .reply ? [said, reply] : [said]
        }
    }

    private func heading(_ text: String, red: Bool) -> NSView {
        let label = NSTextField(wrappingLabelWithString: text)
        says(text) { label.stringValue = $0 }
        label.font = .ui(TextSize.body, weight: .semibold)
        label.textColor = red ? .textRed : .labelColor
        label.maximumNumberOfLines = 4
        label.cell?.truncatesLastVisibleLine = true   // .byTruncatingTail would keep it to one line
        label.preferredMaxLayoutWidth = width - 2 * inset
        return label
    }

    /// A quiet line under what the agent asks, such as what This Session allows.
    private func note(_ text: String) -> NSView {
        let label = NSTextField(wrappingLabelWithString: text)
        says(text) { label.stringValue = $0 }
        label.font = .ui(TextSize.caption)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = width - 2 * inset
        return label
    }

    /// Shows the whole command or path, wrapped, in the code font, so the user sees all of what Allow allows.
    private func code(_ text: String) -> NSView {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .uiMono(TextSize.caption)
        label.maximumNumberOfLines = Self.codeRows
        label.lineBreakMode = .byCharWrapping
        let inner = width - 2 * inset - 2 * Metrics.gapWide
        label.preferredMaxLayoutWidth = inner
        let box = NSView()
        box.wantsLayer = true
        box.layer?.cornerRadius = Metrics.radiusMD   // a block
        box.layer?.cornerCurve = .continuous
        box.effectiveAppearance.performAsCurrentDrawingAppearance {
            box.layer?.backgroundColor = NSColor.fillRest.cgColor
        }
        let (gap, wide) = (Metrics.gap, Metrics.gapWide)
        box.pin(label, inset: NSEdgeInsets(top: gap, left: wide, bottom: gap, right: wide))
        return box
    }

    /// Makes one button per answer, with the answer's digit as its key. The buttons sit side by side when there are at
    /// most three short answers, and one under another otherwise. One of them may delete something, so they arm too.
    private func answers(_ labels: [String], _ keys: [String?], armed: Bool) -> NSView {
        let buttons = zip(labels, keys).map { label, key in
            CardButton(label, key: key.flatMap { $0.count == 1 ? $0 : nil } ?? "") { [weak self] in self?.pick(label) }
        }
        rows = buttons
        if !armed { arming(buttons) }
        let stack = NSStackView(views: buttons)
        for (label, button) in zip(labels, buttons) {
            says(label) {
                button.title = $0
                let wide = buttons.count > 3 || buttons.map(\.title).joined().count > 30
                stack.orientation = wide ? .vertical : .horizontal
                stack.alignment = wide ? .leading : .centerY
                stack.spacing = wide ? Metrics.lineGap : Metrics.gap
            }
        }
        return stack
    }

    /// Lists the chats a group's card answers, oldest first, each with its mark and how long it has waited, under a
    /// hairline.
    func chats() -> NSView {
        let rows = members.map { s -> NSView in
            let mark = StatusMark(.row)
            mark.status = s.status
            mark.follow(s)
            let name = NSTextField(labelWithString: app.catalog.displayName(s))
            name.font = .ui(TextSize.caption)
            name.lineBreakMode = .byTruncatingTail
            name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let waited = NSTextField(labelWithString: shortAgo(s.since))
            waited.font = .uiDigits(TextSize.caption)
            waited.textColor = .secondaryLabelColor
            let row = NSStackView(views: [mark, name, NSView(), waited])
            row.spacing = Metrics.gap
            return row
        }
        let line = NSBox()
        line.boxType = .separator
        let list = NSStackView(views: [line] + rows)
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = Metrics.lineGap
        for view in list.arrangedSubviews { view.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true }
        return list
    }

    /// Builds the footer, with the quiet Later and Open in Kelp on the left and the answers on the right. The answers
    /// are Deny, This Session when the agent offers it, and Allow (both fill in as they arm), or the quick reply and
    /// Send. A group's card has One by One in
    /// place of Open in Kelp, and its answers go to every chat in it.
    func footer(_ kind: StripCardKind, asks: String = "", armed: Bool = false) -> NSView {
        // With Kelp in front (a card over its window), the chat is a tab away rather than in another app.
        let go = Self.kelpInFront() ? String(localized: "Go to Chat") : String(localized: "Open in Kelp")
        // Nothing to put off while the agent works.
        let later =
            status == .working
            ? [] : [CardLink(String(localized: "Later")) { [weak self] in self?.onEnd(.later) }]
        var views: [NSView] =
            later + [
                isGroup
                    ? CardLink(String(localized: "One by One")) { [weak self] in self?.onEnd(.apart) }
                    : CardLink(go) { [weak self] in self?.openInKelp() },
                NSView()
            ]
        switch kind {
        case .permission:
            let deny = isGroup ? String(localized: "Deny All") : StripModel.deny(asks)
            views.append(CardButton(deny, key: "\u{8}", modifiers: .command) { [weak self] in self?.answer("deny") })
            var yes: [NSButton] = []
            if forSession != nil {
                let kept = CardButton(String(localized: "This Session")) { [weak self] in self?.answer("session") }
                kept.quietKey = ("\r", .option)
                thisSession = kept
                yes.append(kept)
            }
            let title = isGroup ? String(localized: "Allow All") : StripModel.allow(asks)
            let allow = CardButton(title, key: "\r") { [weak self] in self?.answer("allow") }
            stands(allow)
            self.allow = allow
            yes.append(allow)
            if !armed { arming(yes) }
            views += yes
        case .reply:
            let goOn = QuickReply.goOn
            views.append(CardButton(goOn.title) { [weak self] in self?.say(goOn.text) })
            let send = CardButton(String(localized: "Send"), key: "\r") { [weak self] in self?.send() }
            stands(send)
            views.append(send)
        case .choices, .look: break
        }
        let bar = NSStackView(views: views)
        bar.spacing = Metrics.gap
        return bar
    }

    /// Makes the button the card's one primary action.
    private func stands(_ button: CardButton) {
        if heads == nil, !quiet { NSButton.primary(button) } else { button.fillItself() }
    }

    /// Arms the answers again, as another question is on the card now.
    func armAnew() {
        arm?.cancel()
        cameAt = Date()
        arming([thisSession, allow].compactMap(\.self) + rows)
    }

    /// Lets the answers take clicks only once they have filled in, so a click meant for something else can't answer a
    /// card that came up under it.
    private func arming(_ buttons: [NSButton]) {
        for button in buttons {
            button.isEnabled = false
            button.alphaValue = Metrics.paneDim
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.duration(Self.arming)
            context.timingFunction = CAMediaTimingFunction(name: .linear)
            for button in buttons { button.animator().alphaValue = 1 }
        }
        arm = Task {
            do { try await Task.sleep(for: Self.armAfter) } catch { return }
            for button in buttons {
                button.alphaValue = 1
                button.isEnabled = true
            }
        }
    }
}
