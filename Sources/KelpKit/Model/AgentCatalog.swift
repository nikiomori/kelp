import Agents
import AppKit
import Core
import DesignKit
import Foundation
import Observation

/// The agents the UI offers, which are the ones that actually run on this Mac (see AgentAvailability). The app reaches
/// it as `app.catalog`.
@MainActor
package struct AgentCatalog {
    let app: AppModel
    /// The agents (and the terminal) this Mac has.
    package var installed: [AgentManifest] {
        let ok = app.availability.ids
        return all.filter { ok.contains($0.id) }
    }

    /// Returns the agents a new tab in `worktree` can start. For a remote project these are the agents its host has
    /// (once the host has answered, and this call asks it), otherwise this Mac's. A terminal is always among them.
    func startable(in worktree: Worktree?) -> [AgentManifest] {
        guard let worktree, let host = Self.host(worktree) else { return installed }
        app.availability.refreshHost(host, workspace: worktree.id, commands: all.map(\.command))
        guard let there = app.availability.onHost[host] else { return installed }
        return all.filter {
            !Session.isAgent($0.id) || there.contains(($0.command as NSString).lastPathComponent)
        }
    }

    /// The host a remote project's terminals and agents run on; nil for a project on this Mac.
    package static func host(_ worktree: Worktree?) -> String? { worktree.flatMap { RemoteHost.of($0.path)?.host } }
    /// Built-in and user agent manifests plus agents contributed by extensions.
    package var all: [AgentManifest] {
        let base = app.agents
        return base + app.extensions.all.agents.filter { a in !base.contains { $0.id == a.id } }
    }
    /// The agent that "New Agent" starts: the one in the setting if it's installed, else the first installed one. A
    /// terminal is always there, so a setting that names it holds even before the first check of what's installed.
    package var defaultAgent: String {
        let agentId = app.settings[SettingKeys.defaultAgent]
        // Asked by each chat's row: the setting's agent is looked up, not every installed one listed first.
        if agentId == Session.shellAgent
            || app.availability.ids.contains(agentId) && all.contains(where: { $0.id == agentId })
        {
            return agentId
        }
        return installed.first?.id ?? SettingKeys.defaultAgent.fallback
    }
    /// Whether to offer tmux sessions in a workspace. That is when tmux is on this Mac, or the project is on a host,
    /// which usually has tmux (tmux.list says so when it doesn't).
    func hasTmux(_ worktree: Worktree?) -> Bool {
        app.availability.ids.contains("tmux") || Self.host(worktree) != nil
    }
    /// The agent "New Agent" starts in `worktree`: the default when it runs there, else the first agent that does (a
    /// host may lack the agent this Mac has).
    func defaultAgent(in worktree: Worktree?) -> String {
        let there = startable(in: worktree).filter { Session.isAgent($0.id) }, def = defaultAgent
        return there.contains { $0.id == def } ? def : there.first?.id ?? def
    }
    /// The default agent, nil while no agent CLI is found (nothing to start).
    var startable: String? { installed.isEmpty ? nil : defaultAgent }
    package func name(_ id: String?) -> String {
        guard let id else { return "Terminal" }
        if id == Session.shellAgent { return String(localized: "Terminal") }
        return manifest(id)?.name ?? Self.providers[id] ?? id.capitalized
    }
    /// The providers whose limits stand beside the agents' (OpenRouter's free requests, which several agents share).
    /// Their logos ship with the agents' (Resources/AgentLogos).
    private static let providers = ["openrouter": "OpenRouter"]

    /// Returns the session's title, or else the agent's name, numbered when the same agent runs twice in one workspace.
    /// Sidebar, tabs, notifications and menus all use this, so they agree.
    package func displayName(_ session: Session) -> String {
        if !session.title.isEmpty { return session.title }
        let base = name(session.agent)
        // The number comes from an index, because every row and tab asks on every session event.
        guard let number = app.untitledNumber(session.id) else { return base }
        return "\(base) \(number)"
    }

    /// Agent `id`'s own colour (`#rrggbb`), if its manifest has one.
    package func color(_ id: String?) -> String? { manifest(id)?.color }
    /// The agent's colour where it lights something (its pointer on a page, its mark on a tab).
    package func vivid(_ id: String?) -> NSColor { Self.vivid(color(id)) }
    /// Returns a colour that stands out on any page: the agent's own, unless it's grey, nearly black or nearly white.
    package static func vivid(_ hex: String?) -> NSColor {
        guard let color = hex.flatMap(NSColor.init(hex:))?.usingColorSpace(.sRGB), color.saturationComponent > 0.3,
            (0.35...0.95).contains(color.brightnessComponent)
        else { return .systemPurple }
        return color
    }
    /// The manifest of agent `id`, whether it is a preset, a file or an extension's. A bot has one too, for its name
    /// and its face, but isn't among `all`: nothing starts it as an agent.
    func manifest(_ id: String?) -> AgentManifest? {
        id.flatMap { id in all.first { $0.id == id } ?? bot(id) }
    }
    private func bot(_ agent: String) -> AgentManifest? {
        guard let id = Bot.id(ofAgent: agent) else { return nil }
        let bot = app.latest(BotsEvent.self)?.bot(id)
        return AgentManifest(id: agent, name: bot?.name ?? "OpenBot", command: "", color: bot?.color)
    }
    /// Says what an agent is in a few words, shown beside its name in the empty workspace and Settings › Agents.
    package func about(_ id: String) -> String? { manifest(id)?.about.map(loc) }
    /// The agents the empty workspace offers to install when no agent is on this Mac. The rest are in Settings ›
    /// Agent Catalog.
    var suggested: [AgentManifest] {
        all.filter { $0.featured != nil && $0.install != nil }.sorted { ($0.featured ?? 0) < ($1.featured ?? 0) }
    }
    /// Runs the agent's own install command in a terminal tab of `e`, in plain sight: on this Mac, or on the host of a
    /// remote project. Once it ends, the agent is looked for again there. When the installer needs npm or Homebrew and
    /// that machine lacks it, a banner says so instead of the installer failing in its tab.
    package func install(_ agentManifest: AgentManifest, in e: SessionStarter) {
        guard let cmd = agentManifest.install else { return }
        let worktree = e.area.worktree, host = Self.host(worktree)
        Task { [app] in
            if let tool = agentManifest.installNeeds, await !Self.has(tool, app: app, in: worktree) {
                let first =
                    tool == "npm"
                    ? String(localized: "Install Node.js first (nodejs.org, or brew install node).")
                    : String(localized: "Install Homebrew first (brew.sh).")
                let lacks =
                    host.map {
                        String(localized: "\(agentManifest.name) installs with \(tool), which isn’t on \($0). ")
                    } ?? String(localized: "\(agentManifest.name) installs with \(tool), which isn’t on this Mac. ")
                Banner.show(lacks + first, style: .error)
                return
            }
            e.run(command: cmd, title: String(localized: "Install \(agentManifest.name)")) { session in
                app.availability.watchInstall(session.id, agent: agentManifest.id)
            }
        }
    }

    /// Whether `tool` is on the machine `worktree`'s terminals run on. True when that can't be learned, so the
    /// installer runs and says so itself.
    private static func has(_ tool: String, app: AppModel, in worktree: Worktree?) async -> Bool {
        if let worktree, host(worktree) != nil {
            return await app.quiet(HostCommands(worktreeId: worktree.id, commands: [tool]))?.contains(tool) ?? true
        }
        return await app.quiet(ProcessWhich(commands: [tool])).map { $0[tool] != nil } ?? true
    }

    /// The agent's icon without its colours, the same image each time.
    package func greyIcon(_ id: String?, size: CGFloat = Metrics.tileRow) -> NSImage? {
        icon(id, size: size).map(app.agentIcons.grey)
    }

    /// The agent's real icon when there is one (AgentIcons), else its initial on a tile of the same shape; for a
    /// terminal, a terminal symbol. It returns the same image object each time, because a tab's look is compared with
    /// its last look on every change of every session, and a new image never equals the last one. `agentIcons` is still
    /// read, so whoever shows the icon hears when the real icon arrives. A `quiet` one stands in a line of grey words:
    /// a one-colour logo is drawn in their grey, and the others keep their colours.
    package func icon(_ id: String?, size: CGFloat = Metrics.tileRow, grey: Bool = false, quiet: Bool = false)
        -> NSImage?
    {
        if grey { return icon(id, size: size).map(app.agentIcons.grey) }
        guard let id, Session.isAgent(id) else {
            let name = "terminal"
            if let known = app.agentIcons.made[name] { return known.image }
            let image = NSImage.symbol(name)
            app.agentIcons.made[name] = (nil, image)
            return image
        }
        let agent = manifest(id)
        let real = app.agentIcons.image(id, apps: agent?.apps ?? [], site: agent?.site)
        let title = name(id), key = "\(id) \(size) \(title) \(agent?.color ?? "") \(quiet)"
        if let known = app.agentIcons.made[key], known.source === real { return known.image }
        let image: NSImage
        let logo = quiet ? AgentIcons.logo(id, quiet: true) ?? real : real
        if let copy = logo?.copy() as? NSImage {
            copy.size = NSSize(width: size, height: size)
            image = copy
        } else {
            image = IconTile.letter(title, color: agent?.color.flatMap(NSColor.init(hex:)), size: size)
        }
        app.agentIcons.made[key] = (real, image)
        return image
    }
}

/// Which agent CLIs run on this Mac. An agent counts when it is on the login shell's PATH and answers `--version`, so a
/// shim whose binary is gone (a broken npm install) doesn't count. It is checked in the background at launch and when
/// Kelp comes back to the front (at most every few minutes), so newly installed agents show up. The last answer is
/// remembered for the next launch.
@MainActor
@Observable
package final class AgentAvailability {
    @ObservationIgnored let app: AppModel
    init(app: AppModel) { self.app = app }
    private(set) package var ids = Set(UserDefaults.standard.stringArray(forKey: "agents.available") ?? [])
    /// The agent commands each remote host has (`HostCommands`), by host. A host is asked again after five minutes.
    private(set) var onHost: [String: Set<String>] = [:]
    @ObservationIgnored private var hostAsked: [String: Date] = [:]

    func refreshHost(_ host: String, workspace: String, commands: [String]) {
        guard Date().timeIntervalSince(hostAsked[host] ?? .distantPast) > 300 else { return }
        hostAsked[host] = Date()
        Task {
            // tmux too, which isn't an agent: without it, the host's agents end when the connection drops (`tmux`).
            guard let found = await app.quiet(HostCommands(worktreeId: workspace, commands: commands + ["tmux"]))
            else {
                hostAsked[host] = nil   // the host wasn't reached, so ask again next time
                return
            }
            heard(host, found)
        }
    }
    /// Whether `host` has tmux, which keeps its agents running when the connection drops; nil until the host has
    /// said (`refreshHost`).
    package func tmux(on host: String) -> Bool? { onHost[host].map { $0.contains("tmux") } }
    /// Records the agent commands `host` has; what lists agents for its projects follows.
    func heard(_ host: String, _ found: [String]) { onHost[host] = Set(found) }
    @ObservationIgnored private var checkedAt = Date.distantPast
    @ObservationIgnored private var checking = false
    /// A forced check asked for while another check runs. It runs once that one is done, so the end of an installer
    /// isn't missed.
    @ObservationIgnored private var queued: (rereadPath: Bool, expecting: Set<String>)?

    /// The phase of an installer started from Kelp, kept per agent. It is running in its tab, ended without the agent
    /// found, or ended with it found.
    package enum InstallPhase: Equatable { case running(tab: String), notFound(tab: String), done }
    private(set) package var phases: [String: InstallPhase] = [:]

    /// Records that `agent`'s installer runs in session `tab`. When it ends, the agents are looked for again at once,
    /// without waiting for the next check.
    func watchInstall(_ tab: String, agent: String) { phases[agent] = .running(tab: tab) }
    func sessionChanged(_ session: Session) {
        guard session.status == .exited, let agent = phases.first(where: { $0.value == .running(tab: session.id) })?.key
        else {
            return
        }
        // An installer on a remote project's host: that host is asked again, not this Mac.
        if let worktree = app.worktree(session.worktreeId), let host = AgentCatalog.host(worktree) {
            phases[agent] = nil
            hostAsked[host] = nil
            return refreshHost(host, workspace: worktree.id, commands: app.catalog.all.map(\.command))
        }
        refresh(force: true, rereadPath: true, expecting: [agent])
    }

    /// Checks which agents run. Pass `rereadPath` when an installer just ran, so the daemon first reads the login
    /// shell's PATH again and finds the folder the installer added to the profile. `expecting` lists agents whose
    /// installer ended, and one that still isn't found becomes `.notFound`.
    package func refresh(force: Bool = false, rereadPath: Bool = false, expecting: Set<String> = []) {
        let app = self.app
        guard !checking else {
            if force { queued = (rereadPath || queued?.rereadPath == true, expecting.union(queued?.expecting ?? [])) }
            return
        }
        guard force || Date().timeIntervalSince(checkedAt) > 300 else { return }
        checking = true
        let commands = app.catalog.all.filter { $0.id != Session.customAgent }.map { ($0.id, $0.command) }
        let ran = UserDefaults.standard.dictionary(forKey: "agents.ran") as? [String: Double] ?? [:]
        Task.detached(priority: .utility) {
            // The daemon runs the `--version` checks, so without it every agent would look missing. Without a
            // connection nothing is learned, and the next check asks again.
            await app.waitForConnection()
            guard await MainActor.run(body: { app.connected }) else {
                await self.finish(nil, expecting: expecting)
                return
            }
            if rereadPath { _ = await app.quiet(ProcessRefreshPath(), timeout: 20) }   // asking the shell takes ≤ 8 s
            // Ask where the daemon finds the commands on its login-shell PATH ("tmux" too). If that fails, nothing
            // changes.
            guard let paths = await app.quiet(ProcessWhich(commands: commands.map(\.1) + ["tmux"])) else {
                await self.finish(nil, expecting: expecting)
                return
            }
            let found = await withTaskGroup(of: (id: String, binary: String)?.self) { group in
                for (id, command) in commands {
                    if let path = paths[command] {
                        group.addTask { await Self.runs(path, ran: ran, app: app).map { (id, $0) } }
                    }
                }
                var all: [(id: String, binary: String)] = []
                for await result in group { if let result { all.append(result) } }
                return all
            }
            // tmux isn't an agent. "tmux" among the ids says there's a tmux here to attach to (AgentCatalog.hasTmux).
            let tmux = paths["tmux"] != nil
            let ok = Set(found.map(\.id) + (tmux ? ["tmux"] : [])), now = Date().timeIntervalSince1970
            let keep = Dictionary(found.map { ($0.binary, ran[$0.binary] ?? now) }) { a, _ in a }
            await self.finish(ok, expecting: expecting, ran: keep)
        }
    }

    /// Ends a check. `ok` holds the agents found, or nil when that isn't known. Agents whose installer ran become
    /// `.done` when found, and those expected but not found become `.notFound`.
    private func finish(_ ok: Set<String>?, expecting: Set<String>, ran: [String: Double] = [:]) {
        checking = false
        if let ok {
            checkedAt = Date()
            if ok != ids {
                ids = ok
                UserDefaults.standard.set(Array(ok).sorted(), forKey: "agents.available")
            }
            UserDefaults.standard.set(ran, forKey: "agents.ran")
            for (id, p) in phases where ok.contains(id) && p != .done { phases[id] = .done }
        }
        for id in expecting { if case .running(let tab)? = phases[id] { phases[id] = .notFound(tab: tab) } }
        if let next = queued {
            queued = nil
            refresh(force: true, rereadPath: next.rereadPath, expecting: next.expecting)
        }
    }

    /// Runs `<path> --version`. If it exits 0 within a few seconds, returns the binary (its real path and modification
    /// time), else nil. A binary that ran in the last day (`ran`: binary → when) and hasn't changed isn't started
    /// again, because starting a dozen agent CLIs at every launch costs seconds of CPU (one took 2 s). Waits without
    /// holding a thread, since they're all asked at once.
    nonisolated static func runs(_ path: String, ran: [String: Double] = [:], app: AppModel) async -> String? {
        guard let real = Paths.real(path),
            let mtime = (try? FileManager.default.attributesOfItem(atPath: real)[.modificationDate] as? Date)?
                .timeIntervalSince1970
        else { return nil }
        let binary = "\(real)|\(mtime)"
        if let at = ran[binary], Date().timeIntervalSince1970 - at < 86400 { return binary }
        return await Shell.exec(app, [path, "--version"], timeout: 8).code == 0 ? binary : nil   // a hung one is killed
    }
}

/// What a subagent is called where agents are listed (on a card, or in the dots on a row).
extension Subagent {
    /// The subagent's task, or else its kind, or else just "Subagent".
    package var title: String { task ?? (kind.isEmpty ? String(localized: "Subagent") : kind) }
    /// The kind shown beside the task. It is nil for general-purpose, because nine in ten subagents are that kind and
    /// it tells them apart from nothing.
    @_spi(Window) public var shownKind: String? {
        task == nil || kind.isEmpty || kind == "general-purpose" ? nil : kind
    }
}
