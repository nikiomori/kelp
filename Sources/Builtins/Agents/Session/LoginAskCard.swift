import AppKit
import Core
import DesignKit
import KelpKit

/// A card over the bottom of an agent's terminal while its row asks whether the agent may use the user's login on a
/// site (`kelp browser open --shared`, `AgentSites.question`), a saved password of theirs (`kelp browser login`,
/// `PasswordAsk.question`) or one in their password manager (`LoginAsks`): the question, where the answer is kept, and
/// the answers.
/// The row only says the question; this is where it is answered, as a database change is (`DatabaseAskCard`).
@MainActor
final class LoginAskCard: NSView {
    private let app: AppModel, session: String
    private let title = NSTextField(wrappingLabelWithString: ""), detail = NSTextField(wrappingLabelWithString: "")
    private let allow = NSButton(), deny = NSButton(), never = NSButton()
    private let buttons = NSStackView()
    private let accounts = NSStackView.column([], spacing: Metrics.gap), password = NSSecureTextField()
    private var ask: LoginAsks.Ask?

    init(app: AppModel, session: String) {
        self.app = app
        self.session = session
        super.init(frame: .zero)
        let mark = NSImageView(image: .symbol("person.crop.circle", String(localized: "Your login")))
        mark.symbolConfiguration = .chrome(Metrics.segmentPoint)   // as the database card's, beside the same title
        mark.contentTintColor = .textOrange
        title.font = .ui(TextSize.body, weight: .semibold)
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.font = .ui(TextSize.row)
        password.placeholderString = String(localized: "Master password")
        (password.target, password.action) = (self, #selector(allowed))
        (password.cell as? NSTextFieldCell)?.sendsActionOnEndEditing = false
        never.title = String(localized: "Don’t Offer Again")
        for (button, action) in [
            (never, #selector(refusedForGood)), (deny, #selector(denied)), (allow, #selector(allowed))
        ] {
            (button.target, button.action) = (self, action)
            button.bezelStyle = .push   // none takes Return: the terminal does
        }
        let head = NSStackView(views: [mark, title])
        head.spacing = Metrics.gap
        buttons.setViews([never, deny, allow], in: .trailing)
        buttons.spacing = Metrics.gapWide
        buttons.setClippingResistancePriority(.init(2), for: .horizontal)   // or it widens its pane, hidden or not
        let rows = [head, detail, accounts, password, buttons]
        let stack = NSStackView.column(rows, spacing: Metrics.gap)
        stack.edgeInsets = NSEdgeInsets(
            top: Metrics.inset, left: Metrics.inset, bottom: Metrics.inset, right: Metrics.inset)
        for view in rows {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * Metrics.inset).isActive = true
        }
        pin(FloatingCard(stack))
        isHidden = true
        track(owner: self) { [app] in
            let row = app.session(session)
            let ask = app.part { LoginAsks() }.current(row)
            return ask?.question ?? (row?.asksPermission == true ? row?.summary : nil) ?? ""
        } changed: { [weak self, app] question in
            self?.show(question, app.part { LoginAsks() }.current(app.session(session)))
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// In a narrow pane the buttons stand one under another, so no word is cut.
    override func layout() {
        super.layout()
        let fits = buttons.lineWidth <= bounds.width - 2 * Metrics.inset   // the stack inside gets its width later
        guard fits != (buttons.orientation == .horizontal) else { return }
        (buttons.orientation, buttons.alignment) = fits ? (.horizontal, .centerY) : (.vertical, .trailing)
    }

    /// Comes in while the row asks for the user's login, and goes the way a row does once it is answered.
    func show(_ question: String, _ ask: LoginAsks.Ask? = nil) {
        let password = PasswordAsk.asks(question)
        self.password.stringValue = ""
        self.ask = ask
        guard ask != nil || password || AgentSites.asksLogin(question) else {
            if !isHidden, let superview { leaveGhost(in: superview) }
            isHidden = true
            return
        }
        title.stringValue = question
        fill(password: password)
        needsLayout = true   // other buttons can need another arrangement, though the card stays as tall
        guard isHidden else { return }
        isHidden = false
        comeIn()
    }

    private func fill(password: Bool) {
        let kind = ask?.kind
        never.isHidden = kind != .offer
        self.password.isHidden = kind != .unlock || ask?.asksItself == true
        deny.title = kind == .offer || kind == .unlock ? String(localized: "Not Now") : String(localized: "Deny")
        allow.title =
            switch kind {
            case .offer: String(localized: "Connect…")
            case .unlock: String(localized: "Unlock (manager)", defaultValue: "Unlock")
            case nil where !password: String(localized: "Allow")
            case .login, .pick, nil: String(localized: "Always Allow")
            }
        say(words(password: password))
        accounts.isHidden = kind != .pick
        accounts.setViews([], in: .top)
        accounts.subviews.forEach { $0.removeFromSuperview() }
        guard let ask, kind == .pick else { return }
        for user in ask.users {
            let account = NSButton(radioButtonWithTitle: user, target: self, action: #selector(picked))
            account.state = user == ask.users.first ? .on : .off
            // An address too long for the pane is cut, or it widened the pane. Its tooltip has it whole.
            (account.lineBreakMode, account.toolTip) = (.byTruncatingMiddle, user)
            account.setContentCompressionResistancePriority(.init(1), for: .horizontal)
            accounts.addArrangedSubview(account)
        }
        accounts.keepFromAgents()   // until the user allows one, the agent hears of no account
    }

    private func words(password: Bool) -> String {
        let own = String(localized: "They never see the password. The Passwords tab keeps your answer.")
        guard let ask else {
            return password
                ? own
                : String(
                    localized:
                        "There it acts as you, with your login from Kelp’s browser. Settings › Browser keeps the site."
                )
        }
        switch ask.kind {
        case .login, .pick:
            guard let manager = ask.manager else { return own }
            return String(
                localized: "From your \(manager). They never see the password. The Passwords tab keeps your answer.")
        case .unlock: return ""
        case .offer:
            let agent = app.session(session).map { app.catalog.name($0.agent) } ?? ""
            return [
                String(localized: "\(agent) needs to sign in there, and Kelp has no password for it."),
                String(localized: "Connect \(ask.manager ?? "") once and agents can ask for a login.")
            ].joined(separator: " ")
        }
    }

    private func say(_ words: String, wrong: Bool = false) {
        detail.stringValue = words
        detail.textColor = wrong ? .textRed : .secondaryLabelColor
        detail.isHidden = words.isEmpty
    }

    /// One of the radio buttons: AppKit turns the others off, as they share this action.
    @objc private func picked() {}

    @objc private func denied() { answer("deny") }
    @objc private func refusedForGood() {
        ask?.stopOffering()
        answer("deny")
    }
    @objc private func allowed() {
        guard let ask else { return answer("allow") }
        switch ask.kind {
        case .login: answer("allow")
        case .pick:
            let on = accounts.arrangedSubviews.firstIndex { ($0 as? NSButton)?.state == .on }
            app.part { LoginAsks() }.asks[session]?.picked = on.map { ask.users[$0] }
            answer("allow")
        case .unlock:
            let typed = password.stringValue
            guard ask.asksItself || !typed.isEmpty, allow.isEnabled else { return }
            Task { await open { await ask.unlock(typed) } }
        case .offer:
            Task {
                await open {
                    let connected = await ask.connect()
                    return connected ? nil : ""
                }
            }
        }
    }

    /// Opens or connects the manager, and answers Allow once it is. What went wrong stays on the card.
    private func open(_ opened: () async -> String?) async {
        allow.isEnabled = false
        defer { allow.isEnabled = true }
        guard let wrong = await opened() else { return answer("allow") }
        password.stringValue = ""
        if !wrong.isEmpty { say(wrong, wrong: true) }
    }

    /// The answer names the login question's run, so it answers that question alone. A row whose words only look
    /// like it (a shell command's permission, worded by the agent) shows the card, but its buttons answer nothing.
    private func answer(_ action: String) {
        guard let question = ask?.question ?? app.session(session)?.summary else { return }
        let run =
            ask != nil || PasswordAsk.asks(question)
            ? PasswordAsk.run(question) : AgentSites.asked(question).map(AgentSites.run)
        guard let run else { return }
        Notifications.answer(app, session, action, question: question, run: run)
    }
}
