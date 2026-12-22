import AppKit
import Core
import DesignKit
import KelpKit

/// The agent's turns, newest first, beside the "Agent’s Last Turn" source. The daemon keeps where each turn started
/// (`SessionTurns`), so any turn can be read again. Each turn is named by the prompt that started it.
extension DiffViewController {
    /// The id of the turn picked, or nil for the last one.
    var chosenTurn: String? {
        guard turnPop.indexOfSelectedItem > 0 else { return nil }
        return (turnPop.selectedItem?.representedObject as? SessionTurns.Mark)?.id
    }

    /// Reads the picker's turns again, keeping the one picked. The picker hides when the agent has no turns yet.
    func readTurns(_ session: String?) async {
        var marks: [SessionTurns.Mark] = []
        if let session { marks = await app.quiet(SessionTurns(id: session)) ?? [] }
        let picked = chosenTurn
        turnPop.removeAllItems()
        for (index, mark) in marks.enumerated() {
            let when = mark.at.formatted(date: .omitted, time: .shortened)
            let title = index == 0 ? String(localized: "Last Turn") : "“\(mark.prompt.prefix(48))” · \(when)"
            turnPop.addItem(withTitle: title)
            turnPop.lastItem?.representedObject = mark
            turnPop.lastItem?.toolTip = mark.prompt
        }
        if let picked, let index = marks.firstIndex(where: { $0.id == picked }) { turnPop.selectItem(at: index) }
        turnBar.isHidden = marks.isEmpty
    }

    func undoTurnButton() -> NSButton {
        let button = TextButton(String(localized: "Undo Turn…")) { [weak self] in self?.undoTurn() }
        button.toolTip = String(localized: "Put the files back as they were before this turn")
        return button
    }

    private func undoTurn() {
        // The turn's own agent undoes it, not whichever agent has the focus now.
        guard let mark = turnPop.selectedItem?.representedObject as? SessionTurns.Mark else {
            NSSound.beep()
            return
        }
        Task {
            let came = await TurnUndo.ask(mark, in: app) { [weak self] in
                self?.status.stringValue = ""
                await self?.load()
            }
            guard let came else { return }
            status.stringValue = came.words
            if came.undone { await load() }
        }
    }
}
