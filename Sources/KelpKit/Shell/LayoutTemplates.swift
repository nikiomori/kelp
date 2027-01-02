import AppKit
import Core
import DesignKit
import WorkbenchKit
import os

/// A project's group templates (`LayoutTemplate`), kept with the daemon's state under the project (`templates/<repo>`).
/// A template is saved from a group's row and listed on a group's empty screen. A click on it there arranges the group
/// as the template says.
@MainActor
@_spi(Window) public struct LayoutTemplates {
    package let app: AppModel
    package init(app: AppModel) { self.app = app }

    func all(_ repoId: String) -> [LayoutTemplate] {
        guard let saved = app.uiState[Self.key(repoId)] else { return [] }
        return Self.log.attempt("reading templates") { try saved.decode([LayoutTemplate].self) } ?? []
    }

    /// The project's own templates, from the `layout.<name>` lines of its .kelp.yaml. They are listed by name before
    /// the file is trusted, and using one asks for that trust first (`use`), as running one of its commands does.
    func fromFile(_ worktree: Worktree) async -> [LayoutTemplate] {
        guard let config = await app.quiet(ScriptsList(worktreeId: worktree.id)) else { return [] }
        let agents = Set(app.catalog.all.map(\.id)).subtracting([Session.shellAgent])
        let commands = Set(config.scripts.map(\.name))
        return (config.layouts ?? []).map {
            LayoutTemplate(name: $0.name, spec: $0.command, agents: agents, commands: commands)
        }
    }

    /// Save Layout as Template… on a group's row. It saves the group's panes and what runs in them, under a name, and
    /// replaces a template of that name (which is how a template is changed: arrange a group, save it again). A group
    /// in its own window now makes a template that opens in its own window.
    package func save(from id: String) async {
        guard let worktree = app.worktree(id) else { return }
        let layout = app.workbench.layouts[id]
        guard !layout.allTabs.isEmpty,
            let name = await prompt(
                String(localized: "Save Layout as Template"),
                String(localized: "New groups in this project can open with these panes and what runs in them."),
                initial: app.groupName(worktree) ?? "", action: String(localized: "Save")),
            !name.trimmingCharacters(in: .whitespaces).isEmpty
        else { return }
        let place = LayoutTemplate.Place(workspace: id, folder: worktree.path)
        // The page a run serves is kept as that run's page, because the new group's run gets a port of its own.
        var ports: [String: Int] = [:]
        for tab in layout.allTabs where TabURI.scheme(tab.uri) == "session" {
            ports[tab.uri] = app.session(TabURI.body(tab.uri)).flatMap { app.extensions.all.runs?.port($0) }
        }
        let own = app.workbench.inOwnWindow(id)
        let made = LayoutTemplate(name: name, from: layout, in: place, ownWindow: own, ports: ports) { uri in
            app.session(TabURI.body(uri)).map(Self.running)
        }
        store(all(worktree.repoId).filter { $0.name != name } + [made], worktree.repoId)
    }

    func delete(_ name: String, in repoId: String) { store(all(repoId).filter { $0.name != name }, repoId) }

    /// Arranges the empty group `id` as `template` says, and starts again what ran there, each in its own tab. A
    /// command of the project's (from a .kelp.yaml template) first asks for trust in the file, as Run does, and then
    /// runs by name.
    func use(_ template: LayoutTemplate, in id: String) async {
        // Run once only. A double click, or a second click while the first click's sessions start, does nothing.
        guard let worktree = app.worktree(id), app.workbench.layouts[id].allTabs.isEmpty, Self.using.insert(id).inserted
        else { return }
        defer { Self.using.remove(id) }
        if template.runs.contains(where: { Self.run($0.uri).script != nil }) {
            guard await KelpFile(app: app).trusted(id) else { return }
        }
        var started: [String: String] = [:]
        for tab in template.runs {
            let run = Self.run(tab.uri)
            let session: Session?
            if let script = run.script {
                session = await KelpFile(app: app).run(id, script)
            } else {
                session = await app.call(
                    app.workbench.sized(
                        SessionCreate(
                            worktreeId: id, agent: run.agent, command: run.command, tmux: run.tmux, title: run.title)))
            }
            if let session {
                app.upsert(session)
                // When its last copy was put away in the Run menu, the run stays there, with no tab.
                if !app.workbench.isHidden(session.id) { started[tab.id] = TabURI.session(session.id) }
            }
        }
        // What was opened in the group while its sessions started stays, beside what the template arranges.
        var arranged = template.filled(started, in: .init(workspace: id, folder: worktree.path))
        arranged.small = app.workbench.layouts[id].small
        for tab in app.workbench.layouts[id].paneTabs where arranged.tab(uri: tab.uri) == nil {
            arranged.add(tab.uri, select: false)
        }
        app.workbench.layouts[id] = arranged
        for page in template.pages {
            guard let session = started[page.run].map(TabURI.body) else { continue }
            openWhenServed(page.tab, path: page.path, by: session, in: id)
        }
        if template.ownWindow, !app.workbench.inOwnWindow(id) { app.workbench.moveToOwnWindow(id) }
    }

    /// Opens a run's page in the blank tab kept for it, once the run serves (it printed its address, or listens),
    /// because the template was the click that asked for it. It gives up when the run ends or the tab was closed
    /// meanwhile.
    private func openWhenServed(_ tab: TabRef, path: String, by session: String, in id: String) {
        let app = app, blank = LayoutTemplate.waiting(tab), wait = NSObject()
        Self.waits[tab.id] = wait
        track(owner: wait) {
            let run = app.session(session)
            return run.map { $0.status == .exited ? -1 : app.extensions.all.runs?.port($0) ?? 0 } ?? -1
        } changed: { port in
            guard port != 0 else { return }
            Self.waits[tab.id] = nil
            guard port > 0 else { return }
            var layout = app.workbench.layouts[id]
            if layout.replace(blank, with: "http://localhost:\(port)\(path)") != nil {
                app.workbench.layouts[id] = layout
            }
        }
    }
    private static var waits: [String: NSObject] = [:]

    /// The template's summary on the empty screen: "Claude · npm run dev · localhost:3000".
    func summary(_ template: LayoutTemplate) -> String {
        template.layout.allTabs.compactMap { tab -> String? in
            let uri = tab.uri, c = URLComponents(string: uri)
            func value(_ name: String) -> String? { c?.queryItems?.first { $0.name == name }?.value }
            switch TabURI.scheme(uri) {
            case "agent": return app.catalog.name(TabURI.body(uri))
            case "terminal": return value("title") ?? value("cmd") ?? value("tmux") ?? String(localized: "Terminal")
            case "file": return URL(fileURLWithPath: TabURI.filePath(uri).path).lastPathComponent
            case "runpage": return String(localized: "Page")
            case "diff": return String(localized: "Changes")
            default:
                return URL(string: TabURI.pageURL(uri)).flatMap { u in
                    u.host.map { $0 + (u.port.map { ":\($0)" } ?? "") }
                }
            }
        }.joined(separator: " · ")
    }

    /// What runs again for a session's tab: its agent started anew, its command (for a Run command), or a shell in the
    /// same folder.
    static func running(_ session: Session) -> String {
        if session.isAgent, let agent = session.agent { return TabURI.agent(agent) }
        if let line = session.customCommand { return TabURI.terminal(["cmd": line, "title": session.title]) }
        if let tmux = Tmux.session(session.argv) { return TabURI.terminal(["tmux": tmux]) }
        return TabURI.terminal()
    }

    /// What a run URI starts (as `EditorArea.runURI` reads it). `script` is one of the project's commands, by name.
    static func run(_ uri: String) -> (agent: String?, command: String?, title: String?, tmux: String?, script: String?)
    {
        let components = URLComponents(string: uri)
        func value(_ name: String) -> String? { components?.queryItems?.first { $0.name == name }?.value }
        if TabURI.scheme(uri) == "agent" { return (TabURI.body(uri), nil, nil, nil, nil) }
        if let tmux = value("tmux") { return (nil, nil, nil, tmux, nil) }
        if let script = value("script") { return (nil, nil, value("title"), nil, script) }
        if let cmd = value("cmd") { return (nil, cmd, value("title"), nil, nil) }
        return (Session.shellAgent, nil, nil, nil, nil)
    }

    private static var using: Set<String> = []
    private static let log = Logger.kelp("templates")
    private static func key(_ repoId: String) -> String { "templates/" + repoId }
    private func store(_ templates: [LayoutTemplate], _ repoId: String) {
        app.uiState[Self.key(repoId)] =
            templates.isEmpty ? nil : Self.log.attempt("saving templates") { try JSONValue.from(templates) }
    }
}
