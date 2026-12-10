// A sidebar row's name in ink: its colour says the chat's state, a band crosses it while the chat works, and a line
// under it marks the row you're on (solid) or a chat on screen in another pane (dotted).
import AppKit
import Core
import DesignKit

extension SidebarCell {
    /// The colour a chat's name says its state in: orange while it asks, red when it failed, grey while it is paused,
    /// and the ink otherwise. Working is the shimmer (`paint`), and news is bold.
    func nameColor(_ session: Session) -> NSColor {
        switch session.shownStatus {
        case .waiting: SidebarInk.asks
        case .error: SidebarInk.failed
        case .paused where !session.showsInterrupted: ink(.dim)
        default: ink(.full)
        }
    }

    /// The state that earns a chat a mark on its logo: asking, failed, or done and not looked at. The name says the
    /// rest, and the mark gives the state a shape for eyes that don't tell orange from red.
    static func corner(_ session: Session) -> AgentStatus? {
        let st = session.shownStatus
        return st == .waiting || st == .error || (st == .done && session.unread) ? st : nil
    }

    /// The chats that have something going on (a corner mark, or work), most pressing first: a question or a
    /// failure, then news, then work.
    static func pressing(_ chats: [Session]) -> [Session] {
        let rank: (Session) -> Int = { [.waiting, .error].contains($0.shownStatus) ? 0 : corner($0) != nil ? 1 : 2 }
        return chats.filter { corner($0) != nil || $0.shownStatus == .working }.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    /// Paints a folded row's name as its most pressing chat's: orange or red when one asks or failed, the shimmer
    /// while one works. "+2" after it counts the other chats that have something going on.
    func showFolded(_ chats: [Session]) {
        let live = chats.filter { Self.corner($0) != nil || $0.shownStatus == .working }
        let top = live.first { [.waiting, .error].contains($0.shownStatus) }
        paint(top.map(nameColor) ?? ink(.full), shimmer: top == nil && live.contains { $0.shownStatus == .working })
        trailing.stringValue = live.count > 1 ? "+\(live.count - 1)" : ""
        trailing.textColor = ink(.dim)
    }

    /// A project with nothing in it (no screen with a row, no chat, nothing new) is grey, its logo too, at half, so the
    /// coloured logos left are the projects you're in. The one on screen is in full ink, as the row you're on always
    /// is. A folded project whose chats have only news that isn't a question, a failure or work going on is bold.
    func showQuiet(folded: Bool) {
        let quiet = isQuiet
        if quiet { paint(ink(.dim)) }
        icon.alphaValue = quiet ? 0.5 : 1
        let held = folded ? node.hidden.compactMap(app.session) : []
        let news =
            held.contains(where: \.isNews)
            && held.allSatisfy { ![.waiting, .error, .working].contains($0.shownStatus) }
        title.font = news ? ink.bold : ink.font
    }
    /// Nothing in the project (`showQuiet`). No Project, the chats outside any project, is no project to be quiet.
    var isQuiet: Bool {
        guard case .project(let id) = node.kind, let repo = app.repo(id), !NoProject.holds(repo) else { return false }
        return !node.holds && !selected
    }

    /// Sets the name's colour, and the band of full ink that crosses it while its chat works. On the row you're on, a
    /// grey name is in full ink, as the line under it is.
    func paint(_ color: NSColor, shimmer: Bool = false) {
        nameInk = color
        showRaised()
        showShimmer(shimmer)
        showUnderline()
    }

    /// A grey name in full ink on the row you're on, and under the pointer (`raised`); a name in a state's colour keeps
    /// it.
    func showRaised() {
        let color = nameInk ?? ink(.full)
        title.textColor = (selected || raised) && color == ink(.dim) ? ink(.full) : color
    }

    /// Lays a mask over the name that leaves it at `InkShade.shimmer` but for a band of full ink, which crosses it
    /// every `Motion.shimmer`. Under Reduce Motion the band stands still.
    private func showShimmer(_ on: Bool) {
        guard on else {
            title.layer?.mask = nil
            return
        }
        title.wantsLayer = true
        guard let layer = title.layer else { return }
        let mask = layer.mask as? CAGradientLayer ?? CAGradientLayer()
        mask.frame = layer.bounds
        guard layer.mask !== mask else { return }
        let rest = NSColor.black.ink(.shimmer).cgColor
        mask.colors = [rest, NSColor.black.cgColor, rest]
        mask.startPoint = CGPoint(x: 0, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 0.5)
        mask.locations = [0.2, 0.38, 0.56]
        layer.mask = mask
        guard !Motion.reduced else { return }
        let pass = CABasicAnimation(keyPath: "locations")
        pass.fromValue = [-0.53, -0.35, -0.17]
        pass.toValue = [1.17, 1.35, 1.53]
        pass.duration = Motion.shimmer
        pass.repeatCount = .infinity
        mask.add(pass, forKey: "shimmer")
    }

    /// Draws the line under the name: solid in the name's colour on the row you're on (faint while the window is
    /// behind another), dotted under a chat on screen in another pane, none otherwise. It is as wide as the name.
    func showUnderline() {
        guard !leaving else { return }
        let solid = selected, dotted = !selected && onScreen
        underline.isHidden = !(solid || dotted) || title.isEditable
        guard !underline.isHidden else { return }
        if underline.superlayer == nil {
            wantsLayer = true
            layer?.addSublayer(underline)
        }
        let key = window?.isKeyWindow ?? true, grey = nameInk == ink(.dim)
        let color =
            solid
            ? (key ? (grey ? ink(.full) : nameInk ?? ink(.full)) : ink(.faint)) : grey ? ink(.faint) : ink(.other)
        let frame = title.convert(title.bounds, to: self)   // the name sits in the row's stack
        let text = min(title.attributedStringValue.size().width, frame.width - 4)
        let y = frame.minY + title.lastBaselineOffsetFromBottom + ink.font.descender - 0.5
        let path = CGMutablePath()
        path.move(to: CGPoint(x: frame.minX + 2, y: y))
        path.addLine(to: CGPoint(x: frame.minX + 2 + max(0, text), y: y))
        CATransaction.still {
            underline.frame = bounds
            underline.path = path
            underline.strokeColor = color.cgColor
            underline.lineWidth = Self.underlineWidth
            underline.lineDashPattern = solid ? nil : [Self.underlineWidth, Self.underlineWidth] as [NSNumber]
            underline.fillColor = nil
        }
    }
    static let underlineWidth: CGFloat = 1.5

    /// The line goes to the row picked: the old one runs out to its right, and the new one draws in from the left once
    /// the old is half gone.
    func moveUnderline(selected now: Bool) {
        guard window != nil, !Motion.reduced else { return showUnderline() }
        if now {
            leaving = false
            underline.removeAnimation(forKey: "run")
            showUnderline()
            let draw = CABasicAnimation(keyPath: "strokeEnd")
            draw.fromValue = 0
            draw.toValue = 1
            draw.duration = Motion.appear
            draw.beginTime = CACurrentMediaTime() + Motion.drawInAfter
            draw.fillMode = .backwards
            draw.timingFunction = Motion.soft
            underline.add(draw, forKey: "draw")
            return
        }
        guard leaving else { return showUnderline() }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {   // Core Animation runs the completion on the main thread
                guard let self, self.leaving else { return }
                self.leaving = false
                self.underline.removeAnimation(forKey: "run")
                self.showUnderline()
            }
        }
        let run = CABasicAnimation(keyPath: "strokeStart")
        run.fromValue = 0
        run.toValue = 1
        run.duration = Motion.runOut
        run.timingFunction = CAMediaTimingFunction(name: .easeIn)
        run.fillMode = .forwards
        run.isRemovedOnCompletion = false
        underline.add(run, forKey: "run")
        CATransaction.commit()
    }
}
