import Foundation

/// What a terminal was before the agent the user typed into it, kept while that agent runs (`Session.typed`). The
/// session is that agent's chat until it ends, and then the terminal again.
public struct TypedAgent: Codable, Sendable, Equatable {
    /// The agent's process. The session is a terminal again once it ends.
    public var pid: Int32
    /// The shell's own `argv`, `cwd` and `env`, which the record holds the agent's of meanwhile.
    public var argv: [String], cwd: String, env: [String: String]?
    public init(pid: Int32, argv: [String], cwd: String, env: [String: String]? = nil) {
        self.pid = pid
        self.argv = argv
        self.cwd = cwd
        self.env = env
    }
}

extension Session {
    /// This terminal's record while the agent `agent` runs in it, started by hand as `pid` in `cwd`. Its `argv` is the
    /// caller's to fill in.
    public func typing(agent: String, cwd: String, env: [String: String]?, pid: Int32) -> Session {
        var chat = same(agent: agent, argv: [], cwd: cwd, env: env)
        chat.typed = TypedAgent(pid: pid, argv: self.argv, cwd: self.cwd, env: self.env)
        if !titleManual { chat.title = "" }   // the shell's folder names no chat: its first prompt does
        return chat
    }

    /// The terminal's record again, once the agent typed into it ended. nil when none was.
    public var afterTyped: Session? {
        guard let typed else { return nil }
        var shell = same(agent: Self.shellAgent, argv: typed.argv, cwd: typed.cwd, env: typed.env)
        if !titleManual { shell.title = "" }
        return shell
    }

    /// The same session with another program in front: what it is (its id, its place, its name, whose it is) stays, and
    /// nothing of what the last program did.
    private func same(agent: String, argv: [String], cwd: String, env: [String: String]?) -> Session {
        var next = Session(
            id: id, worktreeId: worktreeId, cwd: cwd, command: argv.joined(separator: " "), agent: agent, pid: pid,
            createdAt: createdAt, title: title, titleManual: titleManual, argv: argv)
        next.statusAt = Date()
        (next.revision, next.profile, next.kelpProfile) = (revision, profile, kelpProfile)
        (next.parent, next.startedBy, next.role, next.origin) = (parent, startedBy, role, origin)
        (next.env, next.pages) = (env, pages)
        return next
    }
}
