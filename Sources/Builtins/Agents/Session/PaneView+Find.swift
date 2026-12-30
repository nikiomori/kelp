// Find in an agent's terminal: Edit › Find through the responder chain, the find bar and its matches.
import AppKit
import Core
import DesignKit
import KelpKit
import TerminalKit

extension PaneView {
    // MARK: find (Edit › Find reaches the pane through the responder chain)
    @objc func performFindPanelAction(_ sender: Any?) {
        let action = NSFindPanelAction(rawValue: UInt((sender as? NSMenuItem)?.tag ?? 1))
        if let chat { return chat.finder.perform(action) }
        guard let terminal = ghostty else { return }
        switch action {
        case .next?: terminal.stepSearch(forward: true, clearOf: findBar)
        case .previous?: terminal.stepSearch(forward: false, clearOf: findBar)
        // Ghostty answers with start_search and the selected text
        case .setFindString?: terminal.perform(action: "search_selection")
        default: showFind(nil)
        }
    }

    func showFind(_ needle: String?) {
        guard let terminal = ghostty else { return }
        let bar =
            findBar
            ?? {
                let card = FindCard()
                card.onSearch = { terminal.perform(action: "search:" + $0) }
                card.onStep = { [weak card] in terminal.stepSearch(forward: $0, clearOf: card) }
                card.onClose = { [weak self] in
                    terminal.perform(action: "end_search")
                    self?.focus()
                }
                card.float(in: self, top: terminal)
                findBar = card
                return card
            }()
        bar.begin(needle)
    }

    /// Opens the find bar on `needle` with its newest match chosen, the line ⌘P showed for it (`OutputRows`): Ghostty
    /// steps from the newest match back, and its first step picks the newest. A search already open is dropped first,
    /// because it would keep the match it had chosen.
    func findNewest(_ needle: String) {
        guard let terminal = ghostty else { return }
        terminal.perform(action: "search:")
        findBar?.field.stringValue = ""   // so the card searches again, though `needle` may be what it holds
        showFind(needle)
        terminal.stepSearch(forward: true, clearOf: findBar)
    }

    /// Shows the chat, not its terminal, with its find on the newest `needle` said in it (`SaidRows`).
    func findSaid(_ needle: String) {
        showChat(true)
        chat?.finder.find(needle)
    }

    func searchEvent(_ event: GhosttyTerminalView.SearchEvent) {
        switch event {
        // Ghostty says so from inside its own binding action (Use Selection for Find), and the card searches and
        // takes the focus, both calls back into the surface: so it shows after that call returns, as `overLink` does.
        case .started(let needle): Task { @MainActor [weak self] in self?.showFind(needle) }
        case .ended:
            guard let bar = findBar, !bar.isHidden else { return }
            bar.crossfade()   // it fades away, as when closed from the card
            bar.isHidden = true
        case .total(let count): findBar?.total = count
        case .selected(let count): findBar?.selected = count
        }
    }
}
