import Core
import Foundation
import GitKit

/// What a method's handler is given (`Handled.Service`), by the type it names (`handle(_ sessions: Sessions)`): one of
/// the daemon's services, never the daemon itself. Each service says once, here, which part of the daemon it is.
protocol DaemonService { static func of(_ daemon: Daemon) -> Self }

/// For a method that needs nothing of the daemon's.
struct NoService: DaemonService { static func of(_ daemon: Daemon) -> NoService { NoService() } }

extension FileService: DaemonService { static func of(_ daemon: Daemon) -> FileService { daemon.files } }
extension TypedAgents: DaemonService { static func of(_ daemon: Daemon) -> Self { daemon.sessions.typedAgents } }
extension Watches: DaemonService { static func of(_ daemon: Daemon) -> Watches { daemon.watches } }
extension AgentUsage: DaemonService { static func of(_ daemon: Daemon) -> AgentUsage { daemon.agentUsage } }
extension SettingsStore: DaemonService { static func of(_ daemon: Daemon) -> SettingsStore { daemon.settings } }
extension Remotes: DaemonService { static func of(_ daemon: Daemon) -> Remotes { daemon.remotes } }
extension Sessions: DaemonService { static func of(_ daemon: Daemon) -> Sessions { daemon.sessions } }
extension ChatMoves: DaemonService {
    static func of(_ daemon: Daemon) -> ChatMoves { .init(workspaces: daemon.workspaces, sessions: daemon.sessions) }
}
extension BotDoor: DaemonService { static func of(_ d: Daemon) -> Self { .init(d.sessions.bots, d.agentUsage) } }
extension ChatReopening: DaemonService { static func of(_ d: Daemon) -> Self { .init(sessions: d.sessions) } }
extension AgentAddons: DaemonService {
    static func of(_ daemon: Daemon) -> AgentAddons { .init(setup: daemon.sessions.setup, live: daemon.sessions.live) }
}
extension ChatSearch: DaemonService {
    static func of(_ d: Daemon) -> Self { .init(setup: d.sessions.setup, start: d.sessions.spawn) }
}
extension SessionSetup: DaemonService { static func of(_ daemon: Daemon) -> SessionSetup { daemon.sessions.setup } }
extension SessionProcesses: DaemonService { static func of(_ d: Daemon) -> SessionProcesses { d.sessions.processes } }
extension Turns: DaemonService { static func of(_ daemon: Daemon) -> Turns { daemon.sessions.turns } }
extension SessionTable: DaemonService { static func of(_ daemon: Daemon) -> SessionTable { daemon.sessions.live } }
extension PermissionWaits: DaemonService { static func of(_ d: Daemon) -> PermissionWaits { d.sessions.permissions } }
extension Workspaces: DaemonService { static func of(_ daemon: Daemon) -> Workspaces { daemon.workspaces } }
extension Routines: DaemonService { static func of(_ daemon: Daemon) -> Routines { daemon.workspaces.routines } }
extension PageEditor: DaemonService { static func of(_ d: Daemon) -> PageEditor { d.workspaces.pageEditor } }
extension CommitPlans: DaemonService { static func of(_ d: Daemon) -> CommitPlans { d.workspaces.commitPlans } }
extension Store: DaemonService { static func of(_ daemon: Daemon) -> Store { daemon.store } }
extension DiskUsage: DaemonService { static func of(_ d: Daemon) -> Self { .init(workspaces: d.workspaces) } }
extension SourceControl: DaemonService { static func of(_ daemon: Daemon) -> SourceControl { daemon.sourceControl } }
extension DiffFiles: DaemonService { static func of(_ d: Daemon) -> Self { .init(d.files, d.sourceControl.diffPlace) } }
extension WorkReader: DaemonService { static func of(_ d: Daemon) -> Self { .init(d.sessions.live, d.agentUsage) } }
extension Forges: DaemonService { static func of(_ daemon: Daemon) -> Forges { daemon.forges } }
extension Databases: DaemonService { static func of(_ daemon: Daemon) -> Databases { daemon.workspaces.databases } }
extension VMService: DaemonService { static func of(_ daemon: Daemon) -> VMService { daemon.vms } }
extension VMAsking: DaemonService {
    static func of(_ d: Daemon) -> VMAsking { .init(vms: d.vms, asks: d.sessions.asks, offloads: d.offloads) }
}
extension Speakers: DaemonService { static func of(_ d: Daemon) -> Speakers { d.sessions.asides.speakers } }
extension Asides: DaemonService { static func of(_ d: Daemon) -> Asides { d.sessions.asides } }
extension PRFollows: DaemonService { static func of(_ daemon: Daemon) -> PRFollows { daemon.follows } }
extension ForgeAsking: DaemonService { static func of(_ d: Daemon) -> Self { .init(d.forges, d.sessions.asks) } }
extension ArchiveAsking: DaemonService { static func of(_ d: Daemon) -> Self { .init(.of(d), d.sessions.asks) } }
extension PhoneBridge: DaemonService { static func of(_ daemon: Daemon) -> PhoneBridge { daemon.sessions.phone } }
extension Clients: DaemonService { static func of(_ daemon: Daemon) -> Clients { daemon.clients } }
extension ClientGrants: DaemonService { static func of(_ daemon: Daemon) -> ClientGrants { daemon.callers.grants } }
extension Holding: DaemonService { static func of(_ d: Daemon) -> Self { .init(d.sessions.live, d.store, d.clients) } }
extension ChatReading: DaemonService {
    static func of(_ d: Daemon) -> ChatReading {
        .init(
            store: d.store, live: d.sessions.live, conversations: d.agentUsage.conversations,
            printed: d.sessions.printed, edit: d.sessions.edit)
    }
}
extension LSPHost: DaemonService { static func of(_ daemon: Daemon) -> LSPHost { daemon.lsp } }
extension SettingsEvents: DaemonService { static func of(_ daemon: Daemon) -> SettingsEvents { daemon.settingsEvents } }
extension UIStore: DaemonService { static func of(_ d: Daemon) -> Self { .init(store: d.store, clients: d.clients) } }
extension BrowserRelay: DaemonService {
    static func of(_ d: Daemon) -> BrowserRelay { .init(ui: .of(d), asks: d.sessions.asks, settings: .of(d)) }
}
extension ForgeWork: DaemonService {
    static func of(_ d: Daemon) -> Self { .init(forges: d.forges, workspaces: d.workspaces, offloads: d.offloads) }
}
extension Shutdown: DaemonService {
    static func of(_ daemon: Daemon) -> Shutdown {
        Shutdown { [weak daemon] in
            daemon?.drainReplies()
            daemon?.stop()
            exit(0)
        }
    }
}
extension Upgrade: DaemonService {
    static func of(_ daemon: Daemon) -> Upgrade {
        let root = daemon.root, offloads = daemon.offloads, store = daemon.store
        return Upgrade(
            executable: Daemon.executable, root: root,
            adoptable: { Handover.adoptable(Daemon.executable, home: root, store: store.copy) },
            waitIdle: { offloads.waitIdle(seconds: 5) }
        ) { [weak daemon] in daemon?.upgrade(checked: true) }
    }
}
