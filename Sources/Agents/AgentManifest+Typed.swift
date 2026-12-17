import Core
import Foundation

/// An agent typed into a terminal by hand: what the words after its command say.
extension AgentManifest {
    /// The command a terminal knows the agent by: its name alone, wherever the manifest says it is. nil for a name a
    /// shell function can't have.
    public var typedName: String? {
        let name = (command as NSString).lastPathComponent
        return Session.isAgent(id) && name.wholeMatch(of: /[A-Za-z][A-Za-z0-9_-]*/) != nil ? name : nil
    }

    /// Whether `claude <args>` opens a chat, rather than printing something or running a subcommand.
    /// Limit: told by its shape, as the agents' subcommands change with every release. A prompt of one lowercase word
    /// (`claude hello`) reads as a subcommand, and that agent runs as it did before, unrecognized.
    public func opensChat(_ args: [String]) -> Bool {
        var prints: Set = ["--print", "--version", "-v", "-V", "--help", "-h", "--mode", "--list-models", "--export"]
        if id != Session.codexAgent { prints.insert("-p") }   // Codex's is --profile
        let options = args.prefix { $0 != "--" }.map(Self.flag)
        guard !options.contains(where: prints.contains) else { return false }
        guard let first = options.first(where: { !$0.hasPrefix("-") }) else { return true }
        // After an option (an alias's, `claude --verbose mcp list`) the word may be its value: only known ones count.
        guard first == args.first else { return !Self.subcommands.contains(first) }
        guard first.wholeMatch(of: /[a-z][a-z0-9-]*/) != nil else { return true }
        return ["resume", "fork", "session", "chat"].contains(first) || resumeArgs.contains(first)
    }
    private static let subcommands: Set = [
        "agents", "auth", "config", "doctor", "exec", "install", "list", "login", "logout", "mcp", "plugin", "plugins",
        "remove", "run", "serve", "setup-token", "uninstall", "update", "upgrade"
    ]

    /// What an agent typed with `args` runs with (`run`), and what brings the same chat back later (`again`): its
    /// options without the prompt, which was sent once, and its conversation. A new conversation is pinned to `id`.
    /// One the user named themselves stays as typed, and the agent's hooks say later which it is (`following`).
    public func typed(_ args: [String], id: String) -> (run: [String], again: [String]) {
        guard let pin = sessionIdFlag else { return (args, resumes(args) ? args : options(args).kept) }
        let (kept, named) = options(args)
        guard let named else { return ([pin, id] + args, kept + [pin, id]) }
        if transcript == .claude {
            return (args, kept + [pin, named.value.flatMap { UUID(uuidString: $0) == nil ? nil : $0 } ?? id])
        }
        // Without one, a wake takes the latest here.
        guard let value = named.value, let resume = resumeIdFlag else { return (args, kept) }
        return (args, kept + [named.flag == pin ? pin : resume, value])
    }

    /// The options that name a conversation to go on with, for agents with a `sessionIdFlag`, and whether each takes a
    /// value.
    private static let conversation = [
        "-c": false, "--continue": false, "-r": true, "--resume": true, "--session": true, "--session-id": true,
        "--fork": true, "--from-pr": true, "--teleport": true
    ]
    private static func flag(_ arg: String) -> String { String(arg.prefix { $0 != "=" }) }

    /// `args` without its prompt and the conversation it names, and that conversation.
    /// Limit: which options take a value isn't known, so a word after one counts as its value, and a phrase after one
    /// as the prompt, left out together with the option.
    private func options(_ args: [String]) -> (kept: [String], named: (flag: String, value: String?)?) {
        var kept: [String] = [], named: (flag: String, value: String?)?, afterFlag = false, index = 0
        let args = Array(args.prefix { $0 != "--" })
        while index < args.count {
            let arg = args[index], flag = Self.flag(arg)
            index += 1
            if sessionIdFlag != nil, let takesValue = Self.conversation[flag] {
                var value = arg == flag ? nil : String(arg.dropFirst(flag.count + 1))
                if value == nil, takesValue, index < args.count, !args[index].hasPrefix("-") {
                    value = args[index]
                    index += 1
                }
                named = (flag, value)
                afterFlag = false
            } else if arg.hasPrefix("-") {
                kept.append(arg)
                afterFlag = arg == flag
            } else {
                if afterFlag, arg.contains(where: \.isWhitespace) {
                    kept.removeLast()
                } else if afterFlag {
                    kept.append(arg)
                }
                afterFlag = false
            }
        }
        return (kept, named)
    }
}
