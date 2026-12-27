// When a strip behind a screen edge turns from its tab to a line, a card or a list, and back (`StripSide`).
import AppKit
import Core
import DesignKit
import KelpKit

extension AgentStrip {
    /// Follows the agents while the strip is behind an edge: its mark, the news that comes out as a line, and the card
    /// or the list that is open.
    func refreshSide(at edge: StripEdge, appeared: Bool) {
        if appeared { side.reset(at: edge) }
        side.answered.formIntersection(Set(app.sessions.map(StripModel.key)))
        side.mark(state.items)
        // What finished while the strip was away isn't told one by one as it comes back; its mark says it.
        let away = appeared && state.mode != "needed"
        side.pending += takeNews(upTo: state.mode == "needed" ? StripModel.loudest(state.comesFor) : .done)
            .filter { !(away && $0.cell == .done) }
        switch side.face {
        case .tab: if !side.opened, !side.pending.isEmpty { rest() }
        case .line(let item, _): followLine(item)
        case .list(let shown): if shown != state.items { openList() }
        case .card: followCard()
        }
        put(appearing: appeared)
    }

    private func turn(_ face: StripSide.Face, _ page: NSView? = nil) {
        guard let edge = place?.edge else { return }
        side.show(face, page, at: edge, animated: isShowing && animates)
        if isShowing { put(appearing: false) }
    }

    // MARK: News

    /// Brings the next news that still stands out as a line, or goes back to the tab when there is none.
    private func rest() {
        side.lasting?.invalidate()
        let standing = Set(state.items.map(StripModel.newsKey))
        side.pending = side.pending.filter { standing.contains(StripModel.newsKey($0)) && !isAnswered($0) }
        guard !side.pending.isEmpty else { return turn(.tab) }
        let news = side.pending.removeFirst()
        showLine(news)
        endLine(after: StripModel.stays(news.cell))
    }

    private func endLine(after: TimeInterval) {
        side.lasting = Timer.scheduledTimer(withTimeInterval: after, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.lineOver() }   // the main run loop's timer
        }
    }

    /// The line's time is up.
    func lineOver() {
        guard !side.opened, case .line = side.face else { return }
        rest()
    }

    private func showLine(_ item: StripItem) {
        let face = StripSide.Face.line(item, more: item.cell == .asks ? max(0, asking().count - 1) : 0)
        guard face != side.face, case .line(_, let more) = face else { return }
        turn(face, StripLine(item, more: more, app: app))
    }

    private func followLine(_ item: StripItem) {
        let key = StripModel.newsKey(item)
        if let now = state.items.first(where: { StripModel.newsKey($0) == key }) { return showLine(now) }
        fold()
    }

    // MARK: The pointer

    /// Called as AppKit says the pointer came or left. The strip grows under the pointer, and an exit that comes with
    /// the pointer still on it would shrink it, bring it out again and start the wait to open over, on and on. So an
    /// exit counts only once the pointer is off the strip, which is looked at until then, as another may not come.
    func pointerSide(_ on: Bool) {
        side.watching?.invalidate()
        guard isShowing else { return }
        let isOn = on || side.goal?.contains(pointer()) == true
        if isOn != side.view.pointerOn { hoverSide(isOn) }
        guard isOn, !on else { return }
        side.watching = Timer.scheduledTimer(withTimeInterval: Motion.settle, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerSide(false) }   // the main run loop's timer
        }
    }

    /// Called when the pointer enters or leaves the strip. Resting on it, it opens; away from it, it goes back.
    func hoverSide(_ on: Bool) {
        side.view.pointerOn = on
        if isShowing {   // it answers at once, by coming out a little further
            side.settle(over: animates ? Motion.fast : 0)
            put(appearing: false, over: Motion.fast)
        }
        side.hovering?.invalidate()
        if on {
            side.lasting?.invalidate()   // a line under the pointer stays
        } else if !side.opened {
            if case .line = side.face { endLine(after: Motion.linger) }
        }
        guard on != side.opened else { return }
        side.hovering = Timer.scheduledTimer(
            withTimeInterval: on ? StripModel.opensAfter : Motion.hoverClose, repeats: false
        ) { [weak self] _ in
            MainActor.assumeIsolated { on ? self?.openSide() : self?.leaveSide() }   // the main run loop's timer
        }
    }

    /// Goes back to the edge once the pointer is away, unless a reply is being typed.
    private func leaveSide() {
        guard side.opened, !side.view.pointerOn, !isTyping else { return }
        fold()
    }

    private var isTyping: Bool { panel?.isKeyWindow == true && card?.reply.currentEditor() != nil }

    /// A click on the strip itself: it opens, a line into its agent's card. On an open card, the click takes the
    /// keyboard, which stays with the app in front until then.
    func clickSide() {
        if case .line(let item, _) = side.face { return openCard(item) }
        guard side.opened else { return openSide() }
        guard let card else { return }
        panel?.makeKey()
        if card.reply.superview != nil { panel?.makeFirstResponder(card.reply) }
    }

    /// Opens what the strip's mark, or its line, stands for: a question's or a failure's card, one finished agent's
    /// line, and otherwise the list of who is at work.
    func openSide() {
        guard isShowing, let first = shownItem else { return }
        if first.cell <= .failed { return openCard(first) }
        side.opened = true
        if case .line = side.face { return }
        if first.cell == .done, state.items.count == 1 { showLine(first) } else { openList() }
    }

    /// The agent the strip is about before it is opened: its line's, or else its mark's.
    var shownItem: StripItem? {
        if case .line(let item, _) = side.face { return item }
        let opened = StripModel.opened(state.items)
        return state.items.first { $0.workspace == opened }
    }

    /// Goes back to the edge, and gives the keyboard back if a card had it. News that waited comes out now.
    func fold() {
        side.hovering?.invalidate()
        side.opened = false
        closeCard()
        panel?.yieldKeys()
        rest()
    }

    // MARK: The list and the card

    private func openList() {
        let page = StripList(state.items, app: app, menu: { [weak self] in self?.menu(for: $0) ?? NSMenu() }) {
            [weak self] item in
            if item.cell <= .failed { self?.openCard(item) } else { self?.openInKelp(item) }
        }
        turn(.list(state.items), page)
    }

    private func openInKelp(_ item: StripItem) {
        NSApp.activate()
        app.workbench.focus(session: item.session)
        fold()
    }

    func openCard(_ item: StripItem) {
        guard let session = app.session(item.session) else { return }
        if !side.opened { haptics.perform(.alignment, performanceTime: .now) }
        side.opened = true
        side.hovering?.invalidate()
        side.lasting?.invalidate()
        side.pending.removeAll { $0.session == item.session }
        closeCard()
        let made = StripCard(
            session, app: app, fullScreen: state.fullScreen, group: group(of: item.session),
            heads: { [weak self] in self?.heads(over: session) ?? NSView() }
        ) { [weak self] end in self?.ended(end, session) }
        if made.reply.superview != nil, let draft = side.drafts.removeValue(forKey: session.id) {
            made.reply.stringValue = draft
        }
        made.onResize = { [weak self, weak made] in
            guard let self, let made, made === card else { return }
            turn(side.face, made.content)
        }
        card = made
        turn(.card(session.id), made.content)
        if panel?.isKeyWindow == true, made.reply.superview != nil {
            panel?.makeFirstResponder(made.reply)
        }
    }

    private func heads(over session: Session) -> NSView {
        let made = StripHeads(
            menu: { [weak self] in self?.menu(for: $0) ?? NSMenu() }, pick: { [weak self] in self?.openCard($0) })
        side.heads = made
        updateHeads(session)
        return made
    }

    private func updateHeads(_ session: Session) {
        let asking = asking()
        let index = asking.count > 1 ? SameQuestion.place(of: session.id, in: asking) : nil
        side.heads?.update(
            state.items, shown: session.place ?? "", position: index.map { ($0 + 1, asking.count) }, app: app)
    }

    /// Follows the agent whose card is open: another question from it gets a card of its own, as Allow answers what the
    /// card shows, and one answered elsewhere gives way to the next.
    private func followCard() {
        guard let card else { return fold() }   // put off with Later
        guard let now = app.session(card.session) else { return next() }
        // A card that changed under the words would send the rest of them to another agent, or ⏎ to an Allow. The
        // daemon holds a reply back while its agent asks something.
        if isTyping, !card.reply.stringValue.isEmpty { return updateHeads(now) }
        guard state.items.contains(where: { $0.workspace == now.place }) else { return next() }
        if now.status != card.status || (now.status == .waiting && now.summary != card.question) {
            let cell = StripModel.cell(now, now: Date())
            guard let cell, cell <= .failed, var item = state.items.first(where: { $0.workspace == now.place })
            else { return next() }
            item.session = now.id
            return openCard(item)
        }
        card.regroup(group(of: card.session))
        updateHeads(now)
        turn(side.face, card.content)
    }

    private func ended(_ end: StripCard.End, _ session: Session) {
        switch end {
        case .later: later(session.id)
        case .left: fold()
        case .apart:
            guard let item = state.items.first(where: { $0.workspace == session.place }) else { return fold() }
            takeApart(item)
        case .answered:
            guard card?.session == session.id else {   // it went back before the agent had the words
                side.drafts[session.id] = nil
                return
            }
            for s in card?.members ?? [] { side.answered.insert(StripModel.key(s)) }
            card?.reply.stringValue = ""
            next()
        }
    }

    /// Shows the next question once one is answered, or goes back to the edge when there is none.
    private func next() {
        let waiting = state.items.filter { $0.cell == .asks && !isAnswered($0) }
        if let item = waiting.min(by: { $0.since < $1.since }) { openCard(item) } else { fold() }
    }

    private func isAnswered(_ item: StripItem) -> Bool {
        app.session(item.session).map { side.answered.contains(StripModel.key($0)) } ?? false
    }

    /// The questions that wait, as a card counts them.
    private func asking() -> [[Session]] {
        places(
            state.items.filter { $0.cell == .asks && !isAnswered($0) }.compactMap { app.session($0.session) })
    }
}
