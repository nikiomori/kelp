import AppKit
import Core
import DesignKit
import KelpKit

/// A card over the bottom of an agent's terminal while its row asks whether the agent may use the user's login on a
/// site (`kelp browser open --shared`, `AgentSites.question`) or a saved password of theirs (`kelp browser login`,
/// `PasswordAsk.question`): the question, where the answer is kept, Deny and Allow.
/// The row only says the question; this is where it is answered, as a database change is (`DatabaseAskCard`).
@MainActor
final class LoginAskCard: NSView {
    private let app: AppModel, session: String
    private let title = NSTextField(wrappingLabelWithString: ""), detail = NSTextField(wrappingLabelWithString: "")
    private let allow = NSButton()

    init(app: AppModel, session: String) {
        self.app = app
        self.session = session
        super.init(frame: .zero)
        let mark = NSImageView(image: .symbol("person.crop.circle", String(localized: "Your login")))
        mark.symbolConfiguration = .chrome(Metrics.segmentPoint)   // as the database card's, beside the same title
        mark.contentTintColor = .textOrange
        title.font = .ui(TextSize.body, weight: .semibold)
        title.maximumNumberOfLines = 2
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.font = .ui(TextSize.row)
        detail.textColor = .secondaryLabelColor
        detail.maximumNumberOfLines = 3
        let deny = NSButton(title: String(localized: "Deny"), target: self, action: #selector(denied))
        (allow.target, allow.action) = (self, #selector(allowed))
        for button in [deny, allow] { button.bezelStyle = .push }   // neither takes Return: the terminal does
        let head = NSStackView(views: [mark, title])
        head.spacing = Metrics.gap
        let buttons = NSStackView(views: [NSView(), deny, allow])
        buttons.spacing = Metrics.gapWide
        let stack = NSStackView.column([head, detail, buttons], spacing: Metrics.gap)
        stack.edgeInsets = NSEdgeInsets(
            top: Metrics.inset, left: Metrics.inset, bottom: Metrics.inset, right: Metrics.inset)
        for view in [head, detail, buttons] {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * Metrics.inset).isActive = true
        }
        pin(FloatingCard(stack))
        isHidden = true
        track(owner: self) { [app] in
            app.session(session).map { $0.asksPermission ? $0.summary : "" } ?? ""
        } changed: { [weak self] question in
            self?.show(question)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Comes in while the row asks for the user's login, and goes the way a row does once it is answered.
    func show(_ question: String) {
        let password = PasswordAsk.asks(question)
        guard password || AgentSites.asksLogin(question) else {
            if !isHidden, let superview { leaveGhost(in: superview) }
            isHidden = true
            return
        }
        title.stringValue = question
        allow.title = password ? String(localized: "Always Allow") : String(localized: "Allow")
        detail.stringValue =
            password
            ? String(localized: "They never see the password. The Passwords tab keeps your answer.")
            : String(
                localized:
                    "There it acts as you, with your login from Kelp’s browser. Settings › Browser keeps the site."
            )
        guard isHidden else { return }
        isHidden = false
        comeIn()
    }

    @objc private func allowed() { answer("allow") }
    @objc private func denied() { answer("deny") }
    /// The answer names the login question's run, so it answers that question alone. A row whose words only look
    /// like it (a shell command's permission, worded by the agent) shows the card, but its buttons answer nothing.
    private func answer(_ action: String) {
        guard let question = app.session(session)?.summary else { return }
        let run =
            PasswordAsk.asks(question) ? PasswordAsk.run(question) : AgentSites.asked(question).map(AgentSites.run)
        guard let run else { return }
        Notifications.answer(app, session, action, question: question, run: run)
    }
}
