import Core

/// The name of a skill, a command, a file or an issue at the end of a message. An agent opens a list there, and the
/// Return that is to send the message goes to that list: it completes the name, or puts one like it in its place (Grok
/// makes "/timestamps" of "/tmp"). The message stays in the agent's field, and the next one is added to it.
extension AgentManifest {
    /// `words` as they are typed, with the spaces that have the agent take them as they are meant. One goes before them
    /// after a picture, or when they start with a path, which isn't a command. One goes after the name they end with,
    /// which closes its list. Claude Code sends all the same.
    public func spaced(_ words: String, afterPicture: Bool = false) -> String {
        // OpenCode and Kilo name a command with its folder ("/team/review"), and take a path as words.
        let isCommand = ClaudeCommands.parse(words) != nil || words.hasPrefix("/") && ["opencode", "kilo"].contains(id)
        let start = words.lastIndex(where: \.isWhitespace).map(words.index(after:)) ?? words.startIndex
        let last = words[start...]   // empty when a space is there already
        let before = !words.isEmpty && (afterPicture || words.hasPrefix("/") && !isCommand)
        let after =
            isCommand && start == words.startIndex && !afterPicture
            ? Self.runFromList[id]?.contains(String(last.dropFirst())) == false
            : id != Session.claudeAgent && last.first.map { "/$@#~.".contains($0) } == true
        return (before ? " " : "") + (id == "muse" ? MusePath.marked(words) : words) + (after ? " " : "")
    }

    /// The commands that these agents run from the list, by all their names. With a space after it, such a one goes to
    /// the model as words. Any other name alone is a command or a skill that the list only completes. The agents that
    /// aren't here take a name alone as it is.
    /// Limit: by hand, of OpenCode 1 and 2.6.7, Kilo 7.11.3 and Cursor Agent 2026.12.23. A newer command of theirs goes
    /// to the model as words until it is here.
    private static let runFromList: [String: Set<String>] = {
        func names(_ all: String) -> Set<String> { Set(all.split(whereSeparator: \.isWhitespace).map(String.init)) }
        let openCode = names(
            """
            agents approve-all approveall auth auto-approve autoapprove btw caffeinate caffenate cd clear compact
            connect continue copy copy-session cost cost-alert debug diff editor effort exit export find fork help
            highlights login mcps mem memory mo models move new open org orgs pair plugins process processes project
            projects q quit redo reload rename restart resume sandbox sessions settings share skills stats status
            summarize switch-org terminal themes thinking timeline timestamps toggle-thinking toggle-timestamps undo
            unshare update usage variants vim warp web workspaces worktree worktrees
            """)
        let cursor = names(
            """
            about add-dir ask auto-review bedrock branch btw changes clear cli-config clipboard clone command
            commands commit compact compress config context continue copy copy-conversation-id copy-request-id
            cursor debug detach duplicate exit fast feedback fork full-conversation goal help history jobs
            line-numbers lines load-workspace logout logs max-mode mcp model name new new-chat newchat numbers open
            paste plan plugin preferences quit recent rename restore resume rewind rule run-everything sandbox
            save-workspace settings setup-terminal shell show-thinking skills static-indicator status-indicators
            summarize sync-theme team thinking thinking-blocks thoughts title undo update usage vim zen zen-mode
            """)
        return ["opencode": openCode, "kilo": openCode, "cursor": cursor]
    }()
}
