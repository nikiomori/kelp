// Who has an agent's page. It is the agent, or the user who took the page with a click, a key or Take Over, or the
// user because the agent asked them to do something there (`kelp browser ask`).
import AppKit
import Core
import DesignKit
import KelpKit

extension BrowserTab {
    /// How long the user may leave a page they took before the strip asks whether to hand it back.
    static let remindAfter: TimeInterval = 120

    /// Watches the user's own clicks and keys in the page while an agent drives it. The first click or key takes the
    /// page, but scrolling and pointing don't. A key with ⌘ is a shortcut (copy, find), not typing into the page.
    func watchUser() {
        guard userWatch == nil else { return }
        userWatch = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) {
            [weak self] event in
            self?.userActed(event)
            return event
        }
    }

    func stopWatchingUser() {
        if let userWatch { NSEvent.removeMonitor(userWatch) }
        userWatch = nil
    }

    func userActed(_ event: NSEvent) {
        // A frame drawn over the page (PageCut.swift) does nothing to it.
        guard drive != nil, signInCover == nil, words.cut == nil, let window = web.window, event.window === window
        else { return }
        let inPage =
            event.type == .keyDown
            ? !event.modifierFlags.contains(.command)
                && (window.firstResponder as? NSView)?.isDescendant(of: web) == true
            : web.bounds.contains(web.convert(event.locationInWindow, from: nil))
        guard inPage else { return }
        userTakes()
        // Show the reminder once the user has left the page alone for `remindAfter`.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.remindAfter + 1) { [weak self] in
            MainActor.assumeIsolated { self?.showAgentBar() }   // asyncAfter runs on the main queue
        }
    }

    /// The page is the user's until they hand it back. On a site they didn't give, the agent waits by itself instead,
    /// and goes on once the page is back.
    func userTakes() {
        guard let drive else { return }
        drive.userAt = Date()
        guard !drive.takenOver, strayed == nil else { return }
        drive.takenOver = true
        showAgentBar()
    }

    /// Handles `kelp browser ask`. With `text`, the page goes to the user and the strip on the page asks them. With
    /// `ended`, the question is over, and the page goes back to the agent when the user said Done (`allow`). The answer
    /// says where the page is now.
    func ask(_ args: JSONValue) async throws -> JSONValue {
        guard let drive else { throw RPCError.invalidParams("That tab shows no page of an agent’s.") }
        if let text = args["text"]?.string {
            drive.asked = (text, args["askingSession"]?.string ?? args["session"]?.string ?? "")
            drive.takenOver = true
            drive.userAt = Date()
            showAgentBar()
            return .object(["asked": .string(text)])
        }
        let done = args["ended"]?.string == "allow"
        drive.asked = nil
        drive.takenOver = !done
        showAgentBar()
        return try await settled()
    }

    /// Handles Done on the strip. It answers the agent's question (as Allow on the agent's row would) and gives the
    /// page back to the agent.
    func done() {
        guard let asked = drive?.asked else { return }
        drive?.takenOver = false
        showAgentBar()
        let question = UIBrowserAsk.rowQuestion(asked.text)
        Task { await app.call(SessionChoose(id: asked.session, answer: "allow", question: question)) }
    }

    /// Names who drives the page, for the user. A subagent (`who`) is named by the task it was given, otherwise the
    /// name is the agent's.
    func driverName(_ who: String) -> String {
        let session = (drive?.driver ?? giving.grant?.session).flatMap { app.session($0) }
        guard !who.isEmpty else { return session.map { app.catalog.name($0.agent) } ?? String(localized: "The agent") }
        let run = session?.runningSubagents.first { $0.id == who }
        return run.flatMap { $0.task ?? ($0.kind.isEmpty ? nil : $0.kind) } ?? String(localized: "A subagent")
    }

    /// What the bar says, and its button. `text` is its first line, who has the page; `detail` its second while the
    /// agent doesn't act. While it acts, the second line is its step and then `takes`, what a click in the page does
    /// (nil where a click doesn't take the page). `second` is a button before the other, and a bar that `asks` waits
    /// for the user, so it is orange, as a question on the agent's row and in its card.
    struct StripLook {
        let text: String, button: String, tip: String
        var detail = "", takes: String?
        /// Whether the button takes the page from the agent (Take Over, Take Back): it shows a hand on the page.
        var hand = false
        var second: (title: String, tip: String)?
        var asks = false
        init(_ text: String, _ button: String, _ tip: String) {
            (self.text, self.button, self.tip) = (text, button, tip)
        }
    }

    /// What the bar says and offers now: who has the page, what that means, and the one thing to do about it.
    func stripLook() -> StripLook {
        if giving.signingIn, let grant = giving.grant { return givenLook(grant, driverName("")) }
        guard let drive else { return StripLook("", "", "") }
        let who = driverName(drive.subagent ?? "")
        if let asked = drive.asked {
            var look = StripLook(
                String(localized: "\(who) asks you"), String(localized: "Done"),
                String(localized: "Give the page back to \(who): it goes on from here"))
            look.detail = asked.text
            look.asks = true
            return look
        }
        if drive.takenOver {
            let idle = Date().timeIntervalSince(drive.userAt) >= Self.remindAfter
            var look = StripLook(
                String(localized: "You have this page"), String(localized: "Hand Back"),
                String(localized: "Let \(who) click and type here again"))
            look.detail =
                idle
                ? String(localized: "\(who) still waits: hand it back?")
                : String(localized: "\(who) waits until you hand it back")
            if giving.grant != nil {
                look.second = (String(localized: "Keep It"), String(localized: "The page is only yours again"))
            }
            return look
        }
        if let grant = giving.grant { return givenLook(grant, who) }
        if let site = loginSite {
            guard Self.allowsLogin(site, in: app) else {
                var look = StripLook(
                    String(localized: "Agents no longer use your login on \(site)"),
                    loginStopped != nil ? String(localized: "Undo") : String(localized: "Take Over"),
                    String(localized: "Let agents use your login on \(site) again"))
                look.detail = look.tip
                return look
            }
            var look = StripLook(
                String(localized: "\(who) uses your login on \(site)"), String(localized: "Stop"),
                String(localized: "Agents stop using your login on \(site); the page stays yours"))
            look.detail = look.tip
            look.takes = String(localized: "click in the page to take over")
            return look
        }
        var look = StripLook(
            String(localized: "\(who) is using this page"), String(localized: "Take Over"),
            String(localized: "Your first click or key in the page takes it too; scrolling doesn’t"))
        look.detail = String(localized: "Your click or key in the page takes it over")
        look.takes = String(localized: "click in the page to take over")
        look.hand = true
        return look
    }

    private func givenLook(_ grant: PageGrant, _ who: String) -> StripLook {
        if let site = strayed {
            var look = StripLook(
                String(localized: "\(who) went on to \(site)"),
                String(localized: "Give This Too"), String(localized: "\(who) goes on with your login on \(site)"))
            look.detail = String(localized: "Give it this site too, or go back to the page you gave?")
            look.second = (String(localized: "Go Back"), String(localized: "Back to the last page you gave"))
            look.asks = true
            return look
        }
        guard !giving.signingIn else {
            var look = StripLook(
                Self.signingInWords(who), String(localized: "Cancel"), String(localized: "The page is only yours again")
            )
            look.detail = String(localized: "Sign in on the page as you always do")
            return look
        }
        let has =
            givenLogin.map { login in
                login.name.map { String(localized: "\(who) has this page, with your login \($0)") }
                    ?? String(localized: "\(who) has this page, with your login on \(login.site)")
            } ?? String(localized: "\(who) has this page")
        var look = StripLook(
            has, String(localized: "Take Back"), String(localized: "The page is only yours again"))
        look.detail = String(localized: "Your click or key in the page takes it back")
        look.takes = String(localized: "click in the page to take it back")
        look.hand = true
        return look
    }

    /// Shows the bar of a page an agent drives in its current state, and puts it away once none does.
    func showAgentBar() {
        guard drive != nil || giving.signingIn else {
            show(hold: nil)
            return agentSlot.reveal(agentSlotHeight, open: false)
        }
        if agentSlot.subviews.isEmpty { makeAgentBar() }
        if drive != nil { watchUser() }
        let away = strayed, held = drive?.takenOver == true
        let pages = AgentPages.of(app)
        pages.change(pageId) {
            $0.holder =
                drive?.asked.map { .asked($0.text) }
                ?? (held ? .user : away.map { .away(site: $0) } ?? .agent)
            $0.login = loginSite ?? givenLogin?.site
        }
        checkLogin()
        showLoginChip()
        followSteps()
        let look = stripLook()
        // Over the pages' half the address's plate says it, and the page stays where it is. A question is a line of its
        // own there too.
        let inPlate = plate != nil && !look.asks
        changed.show(inPlate ? conditions.words : [])   // the line says the page's conditions too
        agentSlot.reveal(agentSlotHeight, open: !inPlate)   // the page under it moves down, as the pages' row does
        // While the agent acts, the second line says its last step, under the light a working name has.
        let step = look.takes == nil || !pages.lit.contains(pageId) ? nil : drive?.lastStep.map(Self.sentence)
        agentLabel.stringValue = look.text
        agentLabel.textColor = look.asks ? .textOrange : .labelColor
        agentStep.isHidden = step == nil
        agentStep.stringValue = step ?? ""
        agentStep.working = step != nil
        agentDetail.attributedStringValue = PageLine.text(
            step == nil ? look.detail : " · " + (look.takes ?? ""), conditions.words,
            color: look.asks ? .labelColor : .secondaryLabelColor)
        let session = (drive?.driver ?? giving.grant?.session).flatMap { app.session($0) }
        // Grey while the user holds the page; a question is the agent's, in its colour.
        agentIcon.image = app.catalog.icon(session?.agent, size: Metrics.iconMenu, grey: held && drive?.asked == nil)
        agentButton.title = look.button
        agentButton.image = look.hand ? .symbol(Self.takeSymbol) : nil
        agentButton.imagePosition = look.hand ? .imageLeading : .noImage
        agentButton.toolTip = look.tip
        giving.second.isHidden = look.second == nil
        giving.second.title = look.second?.title ?? ""
        giving.second.toolTip = look.second?.tip
        for button in [giving.second, agentButton] { tint(button, asks: look.asks) }
        show(hold: inPlate ? hold(look, step: step == nil ? nil : drive?.lastStep) : nil)
    }

    private func hold(_ look: StripLook, step: String?) -> PlaceAddress.Hold {
        .init(
            logo: agentIcon.image, words: step.map { driverName(drive?.subagent ?? "") + " " + $0 } ?? look.text,
            tip: look.detail, acts: step != nil,
            take: .init(title: look.button, tip: look.tip) { [weak self] in self?.toggleTakeOver() },
            second: look.second.map { choice in
                .init(title: choice.title, tip: choice.tip) { [weak self] in self?.secondChoice() }
            }, hand: look.hand)
    }
    /// The site alone stands before what the plate says.
    private func show(hold: PlaceAddress.Hold?) {
        guard let plate else { return }
        plate.show(hold: hold)
        if address.currentEditor() == nil, previewFile == nil, let url = page.url { showAddress(url) }
    }

    /// The hand on Take Over and Take Back: the user's own, reaching into the page.
    static let takeSymbol = "hand.point.up.left"

    /// Starts a step's words with a capital, as the second line of the bar does: "clicks “Pay”" says "Clicks “Pay”".
    nonisolated static func sentence(_ step: String) -> String { step.prefix(1).uppercased() + step.dropFirst() }

    /// Shows the bar again when the agent takes a step here, or 10 s after its last one, when the light goes out.
    private func followSteps() {
        guard !followsSteps else { return }
        followsSteps = true
        let pages = AgentPages.of(app), id = pageId
        track(owner: self, now: false) {
            Values(pages.lit.contains(id), pages.pages[id]?.steps.last?.text)
        } changed: { [weak self] _ in
            self?.showAgentBar()
        }
    }

    /// The bar's buttons in orange while it asks, as a question's are on the agent's row.
    private func tint(_ button: PointerButton, asks: Bool) {
        button.restFill = asks ? .fillTint(.needsYou) : .fillRest
        button.contentTintColor = asks ? .textOrange : .labelColor   // the hand in the words' ink
        button.attributedTitle = NSAttributedString(
            string: button.title,
            attributes: [.font: NSFont.ui(TextSize.body), .foregroundColor: asks ? NSColor.textOrange : .labelColor])
    }

    private func makeAgentBar() {
        agentIcon.imageScaling = .scaleProportionallyUpOrDown
        NSLayoutConstraint.activate([
            agentIcon.widthAnchor.constraint(equalToConstant: Metrics.iconMenu),
            agentIcon.heightAnchor.constraint(equalToConstant: Metrics.iconMenu)
        ])
        agentLabel.font = .ui(TextSize.body, weight: .semibold)
        for label in [agentStep, agentDetail] { label.font = .ui(TextSize.row) }
        agentDetail.textColor = .secondaryLabelColor
        for label in [agentLabel, agentDetail] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let second = NSStackView(views: [agentStep, agentDetail])
        second.spacing = 0
        second.detachesHiddenViews = true
        let lines = NSStackView(views: [agentLabel, second])
        lines.orientation = .vertical
        lines.alignment = .leading
        lines.spacing = Metrics.lineGap
        lines.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // Without it the lines may drift apart to the bar's edges.
        for stack in [second, lines] { stack.setHuggingPriority(.defaultHigh, for: .vertical) }
        for button in [giving.second, agentButton] {
            button.padding = Metrics.inset
            button.imageHugsTitle = true
            button.restFill = .fillRest
            button.heightAnchor.constraint(equalToConstant: Metrics.control).isActive = true
        }
        agentButton.onClick = { [weak self] in self?.toggleTakeOver() }
        giving.second.onClick = { [weak self] in self?.secondChoice() }
        agentSlot.pinBottom(Bar.tall([agentIcon, lines], [giving.second, agentButton]))
    }
}

extension BrowserTab {
    /// Whether agents may still use the user's login on `site` (Settings › Browser, a page's Stop).
    static func allowsLogin(_ site: String, in app: AppModel) -> Bool {
        AgentSites.allowed(site, in: AgentSites.entries(app.settings[SettingKeys.agentSites])) != nil
    }

    /// The strip's first button, on a page the user gave: Keep It while they have it, else Go Back.
    private func secondChoice() {
        if drive?.takenOver == true { takeBack() } else { goBackToGiven() }
    }

    /// The strip's button: Done on an agent's question, Take Back or Give This Too on a page the user gave, Stop or
    /// Undo on a page with the user's login, else Take Over or Hand Back.
    func toggleTakeOver() {
        if drive?.asked != nil { return done() }
        if giving.grant != nil, drive?.takenOver != true {
            return strayed == nil ? takeBack() : giveThisSiteToo()
        }
        if stopOrUndoLogin() { return }
        drive?.takenOver.toggle()
        showAgentBar()
    }

    /// Stop and Undo on the strip of a page with the user's login: Stop takes the site out of the list, so the agent's
    /// next command there is refused, and Undo puts it back. Returns whether the click was one of them.
    /// Each is one change on the daemon's list, so a site kelpd allows meanwhile stays.
    func stopOrUndoLogin() -> Bool {
        guard let site = loginSite, drive?.takenOver != true else { return false }
        let change: SettingsAgentSite
        if Self.allowsLogin(site, in: app) {
            loginStopped = app.settings[SettingKeys.agentSites].first { $0["site"]?.string == site }
            change = SettingsAgentSite(site: site)
        } else if let stopped = loginStopped {
            change = SettingsAgentSite(site: site, entry: stopped)
            loginStopped = nil
        } else {
            return false
        }
        Task { [weak self] in
            await self?.app.call(change)
            self?.showAgentBar()
        }
        return true
    }

    /// The chip before the address on a page with the user's login. It takes the host chip's place: a page driven from
    /// a host never has the login.
    func showLoginChip() {
        guard let site = loginSite, !requiresHostNetwork else { return }
        if !followsLogins {   // the strip says whether the site is still allowed: Stop, Settings › Browser, kelpd
            followsLogins = true
            track(owner: self, now: false) { [app] in
                app.settings[SettingKeys.agentSites]
            } changed: { [weak self] _ in
                self?.showAgentBar()
            }
        }
        hostChip.title = String(localized: "Your login")
        hostChip.toolTip = String(localized: "Agents use your login from Kelp’s browser on \(site): Settings › Browser")
        hostChip.onClick = { [weak self] in self?.app.workbench.open("settings:browser") }
        hostChip.isHidden = false
    }
}
