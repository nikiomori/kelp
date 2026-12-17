import Foundation

/// The user typed an agent into a terminal. Kelp's shell integration runs `kelp __agent` in the agent's place, which
/// asks this and then becomes the agent, in the same process. The session is that agent's chat until it ends. Returns
/// how to start it with Kelp's hooks and skills, or nil for a command that opens no chat (`claude mcp list`,
/// `claude -p`), which runs as typed.
public struct SessionTyped: InternalMethod {
    public static let name = "session.typed"
    /// The agent waits for this to start, so a busy daemon is given up on and the agent starts as typed.
    public static var timeout: TimeInterval? { 8 }
    public struct Start: Codable, Sendable, Equatable {
        /// The agent's arguments, what the user typed among them.
        public var args: [String]
        /// Variables to add. One the terminal has already keeps its value.
        public var env: [String: String]
        public init(args: [String], env: [String: String]) {
            self.args = args
            self.env = env
        }
    }
    public typealias Result = Start?
    /// The terminal's session, the command's name (`claude`), and what was typed after it.
    public var id: String, command: String, args: [String]
    public init(id: String, command: String, args: [String]) {
        self.id = id
        self.command = command
        self.args = args
    }
}
