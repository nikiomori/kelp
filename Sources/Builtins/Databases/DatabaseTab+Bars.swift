import AppKit
import Core
import DesignKit
import KelpKit

/// The tab's bars. On top, what is shown in full ink ("orders", "Query"), then the environment's word and the server
/// and database in grey, with Data | Structure, Filter, Export…, Refresh and Details on the right. Under a query's
/// statement, the run bar: what came back, or why it couldn't run, with Save Query…, Explain and Run. Under a table,
/// the foot: the rows shown, the edits and their buttons, Add Row, Columns and the pages.
extension DatabaseTab {
    /// Where you are. A click on the name and its facts opens the database's menu.
    func capsuleBar() -> Bar {
        pageTitle.font = .ui(TextSize.body, weight: .semibold)
        pageTitle.lineBreakMode = .byTruncatingMiddle
        pageTitle.setContentHuggingPriority(.required, for: .horizontal)
        pageTitle.setContentCompressionResistancePriority(.init(260), for: .horizontal)
        capsule.font = .ui(TextSize.caption)
        capsule.textColor = .secondaryLabelColor
        capsule.lineBreakMode = .byTruncatingMiddle
        capsule.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        capsuleBox.spacing = Metrics.gap
        capsuleBox.heightAnchor.constraint(equalToConstant: TextSize.of(Metrics.iconButton)).isActive = true
        capsuleButton.layer?.cornerRadius = Metrics.radiusSM
        capsuleButton.onClick = { [weak self] in self?.capsuleClicked() }
        capsuleButton.pin(capsuleBox)
        capsuleButton.toolTip = String(localized: "Its menu: environment, what agents may do, address")
        capsuleButton.setAccessibilityElement(true)   // one button to VoiceOver, named in `capsuleChanged`
        capsuleButton.setAccessibilityRole(.button)
        part.selectedSegment = 0
        part.target = self
        part.action = #selector(partChanged)
        part.setContentHuggingPriority(.required, for: .horizontal)
        return Bar.content(
            [capsuleButton], [part, filterToggle, copyAs, reload, detailsToggle], stretching: capsuleButton)
    }

    /// Under the statement: what came back on the left, Save Query…, Explain and Run (Stop while it runs) on the right.
    func runBar() -> Bar {
        for button in [run, explain, stopButton] { button.setContentHuggingPriority(.required, for: .horizontal) }
        NSButton.primary(run)   // the tab's one main action
        // The keys are the commands' (DatabasesBuiltin), as Settings › Keyboard has them.
        run.toolTip = app.extensions.hint(String(localized: "Run"), "databases.run")
        explain.toolTip = app.extensions.hint(String(localized: "Explain the Statement"), "databases.explain")
        run.keyEquivalent = "\r"
        run.keyEquivalentModifierMask = .command
        stopButton.keyEquivalent = "."   // the button's own, as Save's ⌘S: Run's Stop has ⌘. everywhere else
        stopButton.keyEquivalentModifierMask = .command
        stopButton.toolTip = String(localized: "Stop the Statement") + " (⌘.)"
        stopButton.isHidden = true
        ran.font = .uiDigits(TextSize.caption)
        ran.textColor = .secondaryLabelColor
        ran.lineBreakMode = .byTruncatingTail
        ran.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        ranMark.symbolConfiguration = .chrome()
        ranMark.contentTintColor = .textRed
        ranMark.isHidden = true
        ranAsk.isHidden = true
        runBusy.isHidden = true
        let said = NSStackView(views: [runBusy, ranMark, ran, ranAsk])
        said.spacing = Metrics.gap
        return Bar.content([said], [saveQuery, explain, run, stopButton], stretching: said)
    }

    /// Says what a statement gave ("60 rows · 4 ms"), or, in red with Ask <agent> after it, why it couldn't run.
    func ranSays(_ words: String, failed: Bool = false, ask: (title: String, send: () -> Void)? = nil) {
        ran.stringValue = failed ? String(localized: "Couldn’t run: \(words)") : words
        ran.textColor = failed ? .textRed : .secondaryLabelColor
        ran.toolTip = failed ? words : nil   // a long reason is cut in the bar: whole here, and selectable
        ran.isSelectable = failed
        ranMark.isHidden = !failed
        ranAsk.title = ask?.title ?? ""
        ranAsk.onClick = ask?.send ?? {}
        ranAsk.isHidden = ask == nil
    }

    func footBar() -> Bar {
        save.keyEquivalent = "s"
        save.keyEquivalentModifierMask = .command
        save.toolTip = app.extensions.hint(String(localized: "Save Changes"), "databases.save")
        for label in [rowCount, status] {
            label.font = .uiDigits(TextSize.caption)
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
        }
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        rowCount.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        changes.font = .uiDigits(TextSize.caption, weight: .medium)
        changes.textColor = .textOrange
        busy.isHidden = true
        let bar = Bar.foot(
            [busy, rowCount, status],
            [changes, showSQL, discardButton, save, ask, undoChange, addRow, columnsButton, previous, next])
        bar.stack.setCustomSpacing(0, after: rowCount)   // the status goes on from the count after a " · "
        // Where the edits' buttons leave too little room, Columns and Show SQL (both in the menus too) go before the
        // count is cut.
        for button in [columnsButton, showSQL] { bar.stack.setVisibilityPriority(.detachOnlyIfNecessary, for: button) }
        return bar
    }

    func buildAskBar() {
        askText.font = .ui(TextSize.row, weight: .medium)
        askText.textColor = .textOrange
        askText.lineBreakMode = .byTruncatingTail
        askText.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        let show = NSButton(title: String(localized: "Show Rows"), target: self, action: #selector(showAsked))
        let deny = NSButton(title: String(localized: "Deny"), target: self, action: #selector(denyAsked))
        let allow = NSButton(title: String(localized: "Allow"), target: self, action: #selector(allowAsked))
        for button in [show, deny, allowAll, allow] {
            button.bezelStyle = .push
            button.controlSize = .small
        }
        let mark = NSImageView(image: .symbol("exclamationmark.bubble"))
        mark.symbolConfiguration = .chrome()
        mark.contentTintColor = .textOrange
        for v in [mark, askText, NSView(), show, deny, allowAll, allow] { askBar.addArrangedSubview(v) }
        // In a narrow tab Allow All gives way, or Deny and Allow would go past the edge: the chat's card has it too.
        askBar.setVisibilityPriority(.detachOnlyIfNecessary, for: allowAll)
        askBar.spacing = Metrics.gapWide
        askBar.edgeInsets = NSEdgeInsets(top: 0, left: Metrics.inset, bottom: 0, right: Metrics.inset)
        askBar.heightAnchor.constraint(equalToConstant: TextSize.of(Metrics.contentBar)).isActive = true
        askBar.fill = .fillTint(.systemOrange)   // read again on a light / dark change
        askBar.isHidden = true
    }
}
