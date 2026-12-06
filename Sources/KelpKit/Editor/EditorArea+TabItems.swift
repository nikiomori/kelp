// What an editor area's tab strip shows of a tab: a run's look, the folder of a tab with the same name, and a tab that
// isn't built yet.
import AppKit
import Core
import DesignKit
import WorkbenchKit

extension EditorArea {
    /// Gives a run's tab (started from the Run menu) its look among the terminals: the symbol of its purpose in colour,
    /// with a glow of that colour. Any session's tab shows the port it serves as a plain label; the capsule in the
    /// title bar is what opens it.
    func runLook(_ item: TabStrip.Item, _ tab: TabRef) -> TabStrip.Item {
        if let driven = app.extensions.tabProvider(for: tab.uri)?.driven { return drivenLook(item, tab, driven) }
        guard TabURI.scheme(tab.uri) == "session", let session = app.session(TabURI.body(tab.uri)),
            session.status != .exited
        else {
            return item
        }
        var item = item
        if !session.isTerminal { item.card = .agent(session.id) }   // an agent's tab shows the sidebar's card; a terminal keeps its tooltip
        item.muted = !session.isTerminal && Mutes.isMuted(session, in: app)
        let runs = app.extensions.all.runs
        if let look = runs?.look(session) {
            item.icon = look.icon
            item.run = look.glow
        }
        if session.isTerminal, let folder = terminalFolders[session.id] {
            item.title += " — " + folder
            item.keepsEnd = true
        }
        if let port = runs?.port(session) { item.title += " · :\(port)" }
        return item
    }

    /// The folder each terminal of this window adds to its name (`folders`), by session.
    var terminalFolders: [String: String] {
        let runs = app.extensions.all.runs
        let terminals = layout.allTabs.compactMap { tab in
            TabURI.scheme(tab.uri) == "session" ? app.session(TabURI.body(tab.uri)) : nil
        }
        return Self.folders(terminals.filter(\.isTerminal)) { runs?.port($0) }
    }

    /// Tells apart terminals that read the same in the window (two "npm run dev" in a monorepo): while another reads
    /// the same, each adds the last part of the folder its shell ran the command in, "npm run dev — web", as namesake
    /// files add theirs. Only a name that is the running command does: one set by hand stays as it is, and terminals
    /// that run it in one folder add nothing. By session; `port` is what the tab adds after the name.
    static func folders(_ terminals: [Session], port: (Session) -> Int? = { _ in nil }) -> [String: String] {
        var out: [String: String] = [:]
        for same in Dictionary(grouping: terminals, by: { "\($0.title) \(port($0) ?? 0)" }).values where same.count > 1
        {
            let dirs = same.map(commandFolder)
            guard Set(dirs).count > 1 else { continue }
            for (session, dir) in zip(same, dirs) {
                if let dir { out[session.id] = dir == NSHomeDirectory() ? "~" : (dir as NSString).lastPathComponent }
            }
        }
        return out
    }

    /// The folder the shell ran the command in that names the terminal (`Session.shellCommand`); nil for a name set by
    /// hand, or one that isn't that command.
    private static func commandFolder(_ session: Session) -> String? {
        guard !session.titleManual, let command = session.shellCommand,
            command.line.split(whereSeparator: \.isNewline).first?.trimmingCharacters(in: .whitespaces)
                == session.title
        else { return nil }
        return command.dir
    }

    /// Gives a tab an agent drives (a page, `TabProvider.driven`) the agent's logo as its icon, the agent's card under
    /// the pointer, a glow in the agent's colour while it acts there, and a person after the title while it acts with
    /// the user's login.
    func drivenLook(
        _ item: TabStrip.Item, _ tab: TabRef,
        _ driven: @MainActor (String) -> [String: (session: String, glow: NSColor?, login: Bool)]
    ) -> TabStrip.Item {
        guard let by = driven(workspaceId)[tab.id], let session = app.session(by.session) else { return item }
        var item = item
        item.icon = app.catalog.icon(session.agent, size: 14) ?? item.icon
        item.card = .agent(session.id)
        item.run = by.glow
        item.trailing = by.login ? .symbol("person.crop.circle", String(localized: "With your login")) : nil
        return item
    }

    /// Tells apart the tabs of two files with one name (README.md twice): each such tab adds its folder,
    /// "README.md — docs", as Xcode does.
    static func disambiguated(_ items: [TabStrip.Item], _ tabs: [TabRef]) -> [TabStrip.Item] {
        let paths = tabs.map { TabURI.scheme($0.uri) == "file" ? TabURI.filePath($0.uri).path as NSString : nil }
        let names = paths.map { $0?.lastPathComponent }
        return zip(items, paths).map { item, path in
            // A tab named otherwise (an agent's page by its title) is told apart by that name already.
            guard let path, item.title == path.lastPathComponent,
                names.filter({ $0 == path.lastPathComponent }).count > 1
            else { return item }
            var item = item
            item.title = path.lastPathComponent + " — " + (path.deletingLastPathComponent as NSString).lastPathComponent
            item.keepsEnd = true
            return item
        }
    }

    /// The strip entry for a tab not built yet, as its provider says it will look. Without a provider's placeholder,
    /// an extension's view shows as its manifest says, and any other tab shows its URI.
    func placeholder(_ tab: TabRef) -> TabStrip.Item {
        if let look = app.extensions.tabProvider(for: tab.uri)?.placeholder?(tab.uri) {
            return .init(id: tab.id, title: look.title, icon: look.icon, toolTip: look.toolTip)
        }
        let info = app.extensions.viewInfo(tab.uri)
        return .init(
            id: tab.id, title: info?.title ?? TabURI.body(tab.uri),
            icon: .symbol(info?.icon ?? "puzzlepiece.extension"), toolTip: tab.uri)
    }
}
