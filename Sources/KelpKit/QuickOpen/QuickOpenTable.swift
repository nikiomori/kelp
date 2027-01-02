// The palette's keys and table: up, down, return and escape, drawing the rows, and fading away.
import AppKit
import Core
import DesignKit

extension QuickOpen {
    public func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        command(sel, event: NSApp.currentEvent)
    }
    /// The field's command `sel`, from the key `event`. ⌘↑ and ⌘↓ go to the list's ends, and ⌥↑ and ⌥↓ a page, which
    /// the field sends as two moves each (`moveBackward`, then `moveToBeginningOfParagraph`): the second one moves
    /// the list.
    func command(_ sel: Selector, event: NSEvent?) -> Bool {
        let optionArrow =
            event?.modifierFlags.contains(.option) == true && [.upArrow, .downArrow].contains(event?.specialKey)
        switch sel {
        case #selector(NSResponder.moveDown(_:)):
            move(1)
            return true
        case #selector(NSResponder.moveUp(_:)):
            move(-1)
            return true
        case #selector(NSResponder.moveToBeginningOfDocument(_:)):
            select(0, step: 1)
            return true
        case #selector(NSResponder.moveToEndOfDocument(_:)):
            select(rows.count - 1, step: -1)
            return true
        case #selector(NSResponder.moveToBeginningOfParagraph(_:)) where optionArrow:
            page(-1)
            return true
        case #selector(NSResponder.moveToEndOfParagraph(_:)) where optionArrow:
            page(1)
            return true
        case #selector(NSResponder.moveBackward(_:)) where optionArrow,
            #selector(NSResponder.moveForward(_:))
        where optionArrow:
            return true
        case #selector(NSResponder.insertNewline(_:)):
            let split = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
            whenListed { [weak self] in self?.choose(split: split) }
            return true
        case #selector(NSResponder.deleteBackward(_:))
        where commandsOnly && choosing == nil && field.stringValue.isEmpty:
            commandsOnly = false   // ⌫ past the start goes back to everything, like deleting VS Code's ">"
            list(query: "")
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            if let setting = choosing {
                back = setting.title
                list(query: setting.query)
                return true
            }   // in a setting's choices, go back to the list, on that setting, and put the old value back
            panel.floatAway()
            NSApp.mainWindow?.makeKeyAndOrderFront(nil)
            return true   // and the keys go back to the terminal
        default: return false
        }
    }
    /// Up and down skip the groups' headings.
    private func move(_ step: Int) { select(table.selectedRow + step, step: step) }
    /// Selects the item at `row`, or the next one past the headings there, going by `step`. Returns false when there
    /// is none.
    @discardableResult private func select(_ row: Int, step: Int) -> Bool {
        var row = row
        while rows.indices.contains(row), case .heading = rows[row] { row += step }
        guard rows.indices.contains(row) else { return false }
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
        return true
    }
    /// Moves a page of rows (as many as show, less one), or to the list's end when less is left.
    private func page(_ step: Int) {
        let shown = max(1, table.rows(in: table.visibleRect).length - 1)
        let row = min(max(table.selectedRow + step * shown, 0), rows.count - 1)
        if !select(row, step: step) { select(row, step: -step) }
    }
    @objc func activate() { choose(split: false) }
    /// Runs `pick` once what was typed is scored or read (symbols, a built-in's list), so ↩ right after typing picks
    /// from it.
    private func whenListed(_ pick: @escaping @MainActor () -> Void) {
        let pending = [scoring, symbolLoad, prefixedLoad].compactMap { $0 }
        guard !pending.isEmpty else { return pick() }
        Task {
            for task in pending { await task.value }
            pick()
        }
    }
    /// ⌘↩ does the selected row's other thing (`Item.alternate`), and on a row without one what ↩ does.
    func chooseAlternate() -> Bool {
        whenListed { [weak self] in
            guard let self else { return }
            let row = table.selectedRow
            guard rows.indices.contains(row), case .item(let it) = rows[row], let other = it.alternate else {
                return choose(split: false)
            }
            panel.floatAway()
            NSApp.mainWindow?.makeKeyAndOrderFront(nil)
            other()
        }
        return true
    }
    private func spin(_ spinner: Spinner, _ on: Bool) {
        spinner.isHidden = !on
        if on { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }
    /// A click only selects a row (a double-click opens it), but with ⇧ it opens the row beside, in a split, as ⇧↩
    /// does. A row with nothing to open beside (a command, a setting) stays selected.
    @objc func clicked() { click(with: NSApp.currentEvent?.modifierFlags ?? []) }
    func click(with flags: NSEvent.ModifierFlags) {
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard flags.contains(.shift), rows.indices.contains(row), case .item(let it) = rows[row], it.split != nil
        else { return }
        choose(split: true)
    }
    private func choose(split: Bool) {
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard rows.indices.contains(row), case .item(let it) = rows[row] else { return }
        Self.remember(it)
        if it.value != nil {
            it.action()
            return
        }   // a setting with choices lists them, and the palette stays
        choosing = nil   // the choice is kept, so closing mustn't put the old value back
        // The choice happens at once, without waiting for the fade; opening the panel meanwhile turns it back.
        panel.floatAway()
        NSApp.mainWindow?.makeKeyAndOrderFront(nil)
        if split, let openSplit = it.split { openSplit() } else { it.action() }
    }
    @objc func panelResignedKey(_ notification: Notification) {
        stopChoosing()
        panel.floatAway()
    }

    public func numberOfRows(in table: NSTableView) -> Int { rows.count }
    public func tableView(_ table: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .item = rows[row] { true } else { false }
    }
    public func tableView(_ table: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard case .item(let it) = rows[row] else { return TextSize.of(Metrics.rowSection) }
        return TextSize.of(it.line == nil ? Metrics.rowMenu : Metrics.rowTwoLine)
    }
    public func tableView(_ table: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard case .item(let it) = rows[row] else {
            guard case .heading(let group) = rows[row] else { return nil }
            // The symbols being read have a spinner beside their heading.
            let spinner = Spinner.mini()   // a row's wait, inline
            spin(spinner, group == Self.readingSymbols)
            let heading = SectionHeading(loc(group), trailing: [spinner])
            // At the rows' left edge, the palette's one edge.
            heading.leadingInset = Metrics.gapWide
            heading.trailingInset = Metrics.gapWide
            return heading
        }
        if let line = it.line {
            let cell = table.makeView(withIdentifier: QuickLineCell.id, owner: nil) as? QuickLineCell ?? QuickLineCell()
            cell.show(it, line, typed: field.stringValue)
            return cell
        }
        let cell = table.makeView(withIdentifier: QuickOpenCell.id, owner: nil) as? QuickOpenCell ?? QuickOpenCell()
        var icon = it.image ?? (it.kind == "File" ? app.fileIcons.image(it.title) : NSImage.symbol(it.icon, it.kind))
        if it.image == nil, let session = it.session, let logo = app.catalog.icon(session.agent, size: Metrics.iconMenu)
        {
            icon = logo
        }
        cell.show(lead: icon, session: it.session)
        cell.title.attributedStringValue = .found(it.title, by: field.stringValue, mono: it.mono)
        cell.show(folder: it.folder)
        cell.detail.stringValue = it.detail
        cell.detail.lineBreakMode = it.kind == "Setting" ? .byTruncatingTail : .byTruncatingMiddle   // paths keep both ends, prose its start
        // With the field empty, the agents on ⌘1–⌘6 show their shortcut (counted past the heading).
        let index = itemIndex.indices.contains(row) ? itemIndex[row] : 0
        let shortcut = showingRecents && index < 6 && it.kind != "Group" ? "⌘\(index + 1)  " : ""
        cell.kind.stringValue = shortcut + (showingRecents ? loc(it.kind) : it.value ?? it.note)
        cell.chevron.isHidden = showingRecents || it.value == nil
        cell.tick.isHidden = !it.checked   // the choice in effect gets a tick at the end, as in a menu
        cell.key.stringValue = it.key   // a command's shortcut sits at the end of the title's line, as in a menu
        cell.key.isHidden = it.key.isEmpty
        cell.show(accessory: it.accessory?())
        return cell
    }
}
