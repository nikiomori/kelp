import Core
import CoreDatabases
import CoreMachines
import CorePasswords
import CorePhone
import CoreUsage

/// Every event the daemon sends, from Core and the modules of its parts. It stands above them all, so that a change to
/// one part reaches only those who use it.
public let rpcEvents: [any RPCEvent.Type] = [
    Session.self, OutputEvent.self, DevServerEvent.self, PortBusyEvent.self, ChangedEvent.self, CloneEvent.self,
    AsideEvent.self,
    DiskCleanEvent.self, AutoCleanEvent.self,
    SettingsEvent.self, SettingsProblemEvent.self, UIEvent.self, UIBrowserEvent.self, Repo.self, Worktree.self,
    RemovedEvent.self,
    LandedEvent.self,
    GitEvent.self, PortsEvent.self, ActivityEvent.self, CIEvent.self, PREvent.self, ContextEvent.self,
    LimitsEvent.self, FileEvent.self, FilesEvent.self, CommandsEvent.self, SubagentsEvent.self, EditsEvent.self,
    WorkEvent.self, ConversationEvent.self, RunningEvent.self,
    HostEvent.self,
    RoutinesEvent.self, ArtifactsEvent.self, MachinesEvent.self, MachineEvent.self, DatabasesEvent.self,
    ArtifactCheckEvent.self, PhoneEvent.self, PhonePairedEvent.self, SharedChatsEvent.self, PRsEvent.self,
    PhoneLinkEvent.self, PhoneTranslateEvent.self, SuggestPullEvent.self,
    LSPServerEvent.self, TasksEvent.self, AgentDatabasesEvent.self, IssuesEvent.self, NativeHostEvent.self,
    BotsEvent.self, TreesEvent.self, OverviewIdeasEvent.self, PageEditorProgress.self, PageEditorEvent.self,
    AgentPlacesEvent.self
]

extension RPCClient {
    /// Called on the reader thread with each of the daemon's events, as its own type.
    public var onEvent: (@Sendable (any RPCEvent) -> Void)? {
        get { eventHandler }
        set { hear(rpcEvents, newValue) }
    }
}
