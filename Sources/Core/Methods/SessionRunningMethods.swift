import Foundation

// What a chat's agent left running, such as a dev server, and stopping it.

/// The commands the agent sent to the background that still run (`Session.background`), oldest first
/// (`WatchTopic.running`). Those of a remote project aren't known here.
public struct RunningEvent: RPCEvent, Equatable {
    public static let name = "event.running"
    public var session: String, commands: [Command]
    public init(session: String, commands: [Command]) {
        self.session = session
        self.commands = commands
    }
    public struct Command: Codable, Sendable, Equatable, Identifiable {
        /// The shell that runs it.
        public var pid: Int32
        public var command: String, since: Date
        /// The ports it listens on, it or what it started.
        public var ports: [PortsList.Port]
        /// The last lines it printed, when they go to a file.
        public var printed: String?
        public var id: Int32 { pid }
        public init(pid: Int32, command: String, since: Date, ports: [PortsList.Port] = [], printed: String? = nil) {
            self.pid = pid
            self.command = command
            self.since = since
            self.ports = ports
            self.printed = printed
        }
    }
}

/// Ends one of them (`pid`) with all it started. To the agent it is as if the command had ended.
public struct SessionRunningStop: InternalMethod {
    public static let name = "session.runningStop"
    public typealias Result = Done
    public var id: String, pid: Int32
    public init(id: String, pid: Int32) {
        self.id = id
        self.pid = pid
    }
}
