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
        let provider = app.extensions.tabProvider(for: tab.uri)
        if let driven = provider?.driven { return drivenLook(item, tab, driven) }
        if let glow = provider?.glow {
            var item = item
            item.glow = glow(tab.uri)
            return item
        }
        guard TabURI.scheme(tab.uri) == "session", let session = app.session(TabURI.body(tab.uri)),
            session.status != .exited
        else {
            return item
        }
        var item = item
        if !session.isTerminal { item.card = .agent(session.id) }   // an agent's tab shows the sidebar's card; a terminal keeps its tooltip
        item.mark = app.extensions.rowMarks(.agent(session.id)).first { $0.place == .tab }
        item.muted = Mutes.isMuted(session, in: app)
        let runs = app.extensions.all.runs
        if let look = runs?.look(session) {
            item.icon = look.icon
            item.run = look.glow
        }
        if session.isTerminal { item.folder = terminalFolders[session.id] }
        if let port = runs?.port(session) { item.title += " · :\(port)" }
        return item
    }

    /// What agents' work with something shows on this window's tabs: the marks after the agents' names, and the glows
    /// (`TabProvider.glow`). A change of it draws the tabs again.
    var workLooks: [WorkLook] {
        layout.allTabs.map { tab in
            let agent = TabURI.scheme(tab.uri) == "session" ? TabURI.body(tab.uri) : nil
            return WorkLook(
                mark: agent.flatMap { app.extensions.rowMarks(.agent($0)).first { $0.place == .tab } },
                glow: app.extensions.tabProvider(for: tab.uri)?.glow?(tab.uri))
        }
    }
    struct WorkLook: Equatable { let mark: RowMark?, glow: NSColor? }

    /// The folder each terminal of this window adds to its name (`folders`), by session.
    var terminalFolders: [String: String] {
        let runs = app.extensions.all.runs
        let terminals = layout.allTabs.compactMap { tab in
            TabURI.scheme(tab.uri) == "session" ? app.session(TabURI.body(tab.uri)) : nil
        }
        return Self.folders(terminals.filter(\.isTerminal)) { runs?.port($0) }
    }

    /// Tells apart terminals that read the same in the window (two "npm run dev" in a monorepo): while another reads
    /// the same, each adds the folder its shell ran the command in, from its last part up until they differ
    /// ("apps/web", "examples/web"), as namesake files add theirs. Only a name that is the running command does: one
    /// set by hand stays as it is, and terminals that run it in one folder add nothing. By session; `port` is what the
    /// tab adds after the name.
    static func folders(_ terminals: [Session], port: (Session) -> Int? = { _ in nil }) -> [String: String] {
        var out: [String: String] = [:]
        for same in Dictionary(grouping: terminals, by: { "\($0.title) \(port($0) ?? 0)" }).values where same.count > 1
        {
            let dirs = same.map(commandFolder)
            guard Set(dirs).count > 1 else { continue }
            let named = zip(same, dirs).compactMap { session, dir in dir.map { (session.id, $0) } }
            for (id, tail) in zip(named.map(\.0), tails(named.map(\.1))) { out[id] = tail }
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
    /// the pointer, the working light across its title while the agent acts there, as the agent's own tab has, the
    /// outline it shares with its pane while the agent has the page, and a person after the title while it acts with
    /// the user's login.
    func drivenLook(
        _ item: TabStrip.Item, _ tab: TabRef,
        _ driven: @MainActor (String) -> [String: (session: String, hold: PageHold?, login: Bool)]
    ) -> TabStrip.Item {
        guard let by = driven(workspaceId)[tab.id], let session = app.session(by.session) else { return item }
        var item = item
        item.icon = app.catalog.icon(session.agent, size: 14) ?? item.icon
        item.card = .agent(session.id)
        if by.hold == .acting { item.badge = TabBadge(status: .working) }
        if by.hold == .asks { item.badge = TabBadge(status: .waiting) }   // the title and its line in orange
        item.hold = by.hold
        item.trailing = by.login ? .symbol("person.crop.circle", String(localized: "With your login")) : nil
        return item
    }

    /// The chats whose page asks the user from the front of a pane here: the page lights up for them (`HoldOutline`).
    func pagesAsking() -> Set<String> {
        let shown = zoomed.map { [$0] } ?? layout.root?.sessions ?? []
        let driven = app.extensions.all.tabs.compactMap(\.driven).reduce(into: [:]) { all, driven in
            all.merge(driven(workspaceId)) { first, _ in first }
        }
        return Self.asking(front: Set(shown.compactMap { layout.groups[$0]?.selectedTab?.id }), driven)
    }

    /// The chats of the pages in `front` (tab ids) that ask the user, of the pages agents drive (`driven`, by tab id).
    nonisolated static func asking(
        front: Set<String>, _ driven: [String: (session: String, hold: PageHold?, login: Bool)]
    ) -> Set<String> {
        Set(driven.filter { front.contains($0.key) && $0.value.hold == .asks }.map(\.value.session))
    }

    /// Whether the pane showing `tab` may glow when its tab calls for the user. A chat that asks through its page
    /// doesn't while that page is in front of a pane: the user answers in the page, which lights up, and two frames
    /// side by side read as one thick line. A change of that, from a tab chosen in another pane, redraws the others.
    func callsFor(_ tab: TabRef?) -> Bool {
        let now = pagesAsking()
        if now != asking {
            asking = now
            groupViews.keys.forEach { refreshGroup($0) }
        }
        guard let chat = tab.flatMap(Self.chat(in:)) else { return true }
        return !now.contains(chat)
    }

    /// Tells apart the tabs of two files with one name (README.md twice): each such tab adds its folder, from its last
    /// part up until they differ, "index.ts — src/auth" and "index.ts — test/auth", as Xcode does. A copy of a host's
    /// file names the host instead, "error.log — devbox", so nobody takes it for the host's file, a version out of git
    /// its hash, and one out of an archive the archive.
    static func disambiguated(_ items: [TabStrip.Item], _ tabs: [TabRef]) -> [TabStrip.Item] {
        let paths = tabs.map { TabURI.scheme($0.uri) == "file" ? TabURI.filePath($0.uri).path as NSString : nil }
        return zip(items, paths).map { item, path in
            if let from = path.map({ $0 as String }).flatMap({
                RemoteHost.copied($0) ?? GitPicture.version(at: $0) ?? ArchiveCopies.origin($0)?.archive
            }) {
                var item = item
                item.folder = from
                return item
            }
            // A tab named otherwise (an agent's page by its title) is told apart by that name already.
            let dirs = paths.compactMap { $0?.lastPathComponent == path?.lastPathComponent ? $0 : nil }
                .map(\.deletingLastPathComponent)
            guard let path, item.title == path.lastPathComponent, dirs.count > 1,
                let mine = dirs.firstIndex(of: path.deletingLastPathComponent)
            else { return item }
            var item = item
            item.folder = tails(dirs)[mine]
            return item
        }
    }

    /// The end of each folder that tells it apart from the others: its last part, and the parts before it until no
    /// other folder ends the same way ("apps/web" and "examples/web"). A folder in the home folder reads from "~".
    static func tails(_ dirs: [String]) -> [String] {
        let parts = dirs.map { ($0 as NSString).abbreviatingWithTildeInPath.split(separator: "/") }
        return parts.map { mine in
            var k = 1
            while k < mine.count, parts.contains(where: { $0 != mine && $0.suffix(k).elementsEqual(mine.suffix(k)) }) {
                k += 1
            }
            return mine.isEmpty ? "/" : mine.suffix(k).joined(separator: "/")
        }
    }

    /// The strip entry for a tab not built yet, as its provider says it will look. Without a provider's placeholder,
    /// an extension's view shows as its manifest says, and any other tab shows its URI.
    func placeholder(_ tab: TabRef) -> TabStrip.Item {
        if let page = app.workbench.pageLooks[tab.id] {   // a page that sleeps
            return .init(id: tab.id, title: page.title, icon: page.icon, toolTip: page.toolTip)
        }
        if let look = app.extensions.tabProvider(for: tab.uri)?.placeholder?(tab.uri) {
            return .init(id: tab.id, title: look.title, icon: look.icon, toolTip: look.toolTip)
        }
        let info = app.extensions.viewInfo(tab.uri)
        return .init(
            id: tab.id, title: info?.title ?? TabURI.body(tab.uri),
            icon: .symbol(info?.icon ?? "puzzlepiece.extension"), toolTip: tab.uri)
    }
}
