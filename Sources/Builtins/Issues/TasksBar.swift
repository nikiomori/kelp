import AppKit
import DesignKit
import KelpKit

/// The panel's bar: the switch between its lists, a tracker's filter as title words, and ⋯.
extension TasksViewController {
    func makeBar() -> NSView {
        // A popup that reads as a title word, not as a button the width of the panel.
        filter.controlSize = .small
        filter.isBordered = false
        filter.font = .ui(TextSize.row)
        filter.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        filter.isHidden = true   // until a tracker is the list
        source.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        more.onClick = { [weak self] in
            guard let self else { return }
            more.popUpMenuBelow(moreMenu())
        }
        // An inspector panel: its bar (the switch, ⋯) over the list and the details. The failure line keeps its own
        // room under it, as under every panel's header.
        return failureBar.under(Bar.panel([source, filter], [more]))
    }

    /// ⋯: Refresh, the list's page on the project's site, and where to connect Linear or Jira while one isn't.
    func moreMenu() -> NSMenu {
        let menu = NSMenu()
        menu.add(String(localized: "Refresh")) { [weak self] in self?.reload() }
        menu.addItem(.separator())
        if shown == .issues {
            menu.add(String(localized: "Open Issues on \(site)")) { [app] in Forge.open(app, \.issues) }
        } else {
            menu.add(String(localized: "Open Pull Requests on \(site)")) { [app] in Forge.open(app, \.pulls) }
        }
        if trackerMissing {
            menu.add(String(localized: "Connect Linear or Jira…")) { [app] in
                app.extensions.run("workbench.openSettings", ["section": .string("integrations")])
            }
        }
        return menu
    }
}

/// With no rows, the list gives way to the empty state, with the button that helps (show all, sign in).
extension TasksViewController {
    /// Shows `text` instead of the list, with the buttons that aren't hidden; nil shows the list.
    func showEmpty(_ text: String?, symbol: String = "tray") {
        showList(text == nil)
        emptyView.show(text, symbol: symbol, buttons: [setupButton].filter { !$0.isHidden })
    }

    /// Shows the list, or makes room for the empty state in its place.
    func showList(_ on: Bool) {
        loadingView.show(nil)
        // The rows fade in over what stood in their place (the loading rows fading away).
        if on, split.isHidden { split.fadeIn() } else { split.isHidden = !on }
        placeDivider()
    }
}

extension TasksViewController {
    /// A read that failed with no rows to keep: the error takes the list's place, with what sets it right (a tool to
    /// set up, a remote to add, Try Again).
    func showFailure(_ message: String, of src: Source) {
        rows = []
        lines = []
        listed = nil
        failureBar.show(nil)
        filter.isHidden = src.filters.isEmpty
        showList(false)
        let failed = String(localized: "Couldn’t Load the List")
        if src.needsRemote {
            setup = emptyView.showForge(
                message, failed: failed, hint: nil,
                noRemote: (
                    String(
                        localized:
                            "Pull requests and GitHub issues show here once this project has a remote on GitHub. Linear and Jira work without one."
                    ), nil,
                    // Linear and Jira still work without a remote: this opens where they are connected.
                    ClosureButton(title: String(localized: "Integrations…")) { [weak self] in
                        self?.app.workbench.open("settings:integrations")
                    }
                ), setupButton: setupButton, checkAgain: checkAgain)
        } else {
            // Linear and Jira are only listed once connected, so a failed read is the network or the token: its own
            // words, and Try Again.
            setup = nil
            setupButton.isHidden = true
            emptyView.showError(failed, text: message, buttons: [checkAgain])
        }
        table.reloadData()
        showDetail(nil)
    }

    /// Shows the rows a read brought. When they are the list already on show, a few that came or went move the others
    /// instead of jumping them.
    func show(_ rows: [Row], of src: Source, filter filterIndex: Int, picked: Int?) {
        let key = listKey(src, filterIndex)
        let places = listed == key ? table.rowPlaces(lineKey) : [:], old = Self.keys(self.rows)
        self.rows = rows
        lines = lined(rows)
        listed = key
        failureBar.show(nil)
        filter.isHidden = src.filters.isEmpty
        setupButton.isHidden = true
        // Closed pull requests alone still make a list: their folded heading.
        showEmpty(lines.isEmpty ? src.none ?? String(localized: "Nothing Here") : nil)
        let now = Self.keys(rows)
        table.reloadSettling(from: places, came: now.subtracting(old), gone: old.subtracting(now), lineKey) {
            table.reloadData()
            if picked != nil { reselect(picked) } else { showDetail(nil) }
        }
        look()
    }

    /// A line's name across a refresh: a pull request's or an issue's number, a heading's words. A tracker's task has
    /// none, and just shows.
    func lineKey(_ index: Int) -> String? {
        guard lines.indices.contains(index) else { return nil }
        switch lines[index] {
        case .heading(let text, _): return "heading \(text)"
        case .ready: return "ready"
        case .part(let part, _): return "#\(part.number)"
        case .closed: return "closed"
        case .row(let row): return Self.number(row).map { "#\($0)" }
        }
    }
    static func keys(_ rows: [Row]) -> Set<String> { Set(rows.compactMap(number).map { "#\($0)" }) }

    /// Shows the spinner every panel waits with, as CI Runs does, when the list is on its way and there are no rows to
    /// keep showing.
    func showLoading() {
        showEmpty(nil)
        split.isHidden = true
        loadingView.show(String(localized: "Reading the list…"))
    }

    /// Shows the wait for a list on its way. The forge won't answer within the moment a quick answer takes, so with no
    /// rows to keep showing the wait shows at once. A refresh nobody asked for says nothing for the first second: the
    /// task that would say it is the one to cancel.
    func showWait(quietly: Bool) -> Task<Void, Never>? {
        if rows.isEmpty, !quietly {
            showLoading()
            return nil
        }
        return whileSlow { [weak self] in
            guard let self, rows.isEmpty else { return }
            showLoading()
        }
    }
}
