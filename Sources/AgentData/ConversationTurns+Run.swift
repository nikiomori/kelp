import Core
import Foundation

extension ConversationTurns {
    /// Counts the tools an agent used in a row, grouped by what they did.
    struct Run {
        var patterns = 0, commands = 0, others = 0, helpers = 0
        var read: [String] = [], edited: [String] = [], artifacts: [String] = []
        /// The files it waits to be allowed to edit, and how many commands to run.
        var wanted: [String] = [], wantedCommands = 0
        var asks: Bool { !wanted.isEmpty || wantedCommands > 0 }
        /// The ids of the calls, and when the first was made.
        var calls: [String] = [], at: String?

        mutating func note(call id: Any?, at: String?) {
            if self.at == nil { self.at = at }
            if let id = id as? String { calls.append(id) }
        }

        mutating func usedPi(_ name: String?, _ arguments: Any?) {
            if name == "edit", let patch = (arguments as? [String: Any])?["input"] as? String {
                // oh-my-pi's default edit mode puts the paths in the hashline patch, not in a path argument.
                for file in ConversationTurns.files(ofPatch: patch) { note(file, in: &edited) }
            } else {
                used(name, arguments)
            }
        }

        /// Counts one tool call: Claude Code's Read/Grep/Glob/Edit/Write/Bash, or Codex's shell, exec_command,
        /// apply_patch and exec. A plan or a to-do list doesn't count as work done.
        mutating func used(_ name: String?, _ sent: Any?) {
            guard let name = name?.lowercased() else { return }
            if name.hasPrefix("mcp__claude-artifacts__"), let slug = (sent as? [String: Any])?["slug"] as? String {
                return note(slug, in: &artifacts)
            }
            let args = sent as? [String: Any]
            func path() -> String? { (args?["file_path"] ?? args?["notebook_path"] ?? args?["path"]) as? String }
            switch name {
            case "read": note(path(), in: &read)
            case "grep", "glob", "find": patterns += 1
            case "edit", "write", "multiedit", "notebookedit": note(path(), in: &edited)
            case "apply_patch", "exec":
                // Codex's code mode runs its tools from a script (`exec`). A patch in the script names the files it
                // edits, and a script without a patch counts as a command, but not one that asks the user.
                let script = sent as? String ?? args?["input"] as? String ?? args?["patch"] as? String ?? ""
                let files = script.matches(of: ConversationTurns.scriptFile.regex)
                for file in files { note(String(file.1), in: &edited) }
                if files.isEmpty, name == "exec", !script.contains("request_user_input(") { commands += 1 }
            case "bash", "shell", "shell_command", "exec_command", "local_shell":
                let files = WorkLog.patch(inShell: args).map(ConversationTurns.files) ?? []
                for file in files { note(file, in: &edited) }
                if files.isEmpty { commands += 1 }
            case "agent", "task": helpers += (args?["tasks"] as? [Any])?.count ?? 1
            case _ where WorkLog.codexStarts.contains(name): helpers += 1
            case "todowrite", "update_plan", "todo", "wait", "taskcreate", "taskupdate", "tasklist", "taskget",
                "wait_agent", "list_agents", "close_agent", "interrupt_agent", "get_goal", "create_goal", "update_goal":
                break
            default: others += 1
            }
        }

        /// `local://` is where oh-my-pi keeps notes of its own, a plan among them: no file of the user's.
        private func note(_ path: String?, in list: inout [String]) {
            if let path, !path.isEmpty, !path.hasPrefix("local://"), !list.contains(path) { list.append(path) }
        }

        /// What the run did, in the order a line tells it.
        var deeds: [ChatDeed] {
            func names(_ files: [String]) -> [String] { files.map { ($0 as NSString).lastPathComponent } }
            let all = [
                ChatDeed(.searched, patterns), ChatDeed(.read, read.count), ChatDeed(.edited, edited.count),
                ChatDeed(.ran, commands), ChatDeed(.artifacts, artifacts.count), ChatDeed(.agents, helpers),
                ChatDeed(.tools, others), ChatDeed(.wants, wanted.count, names: names(wanted)),
                ChatDeed(.wantsRun, wantedCommands)
            ].filter { $0.count > 0 }
            // When a few files changed and nothing else happened, their names say more than their number.
            if all.count == 1, (1...3).contains(edited.count) {
                return [ChatDeed(.edited, edited.count, names: names(edited))]
            }
            return all
        }

        /// The run as one line, such as "Searched for 2 patterns, read 4 files" or "Edited Queue.swift,
        /// SyncTests.swift". It is nil when nothing was done.
        var line: String? {
            let parts = deeds.map { deed in
                func many(_ one: String) -> String { "\(deed.count) \(one)" + (deed.count == 1 ? "" : "s") }
                let names = deed.names?.joined(separator: ", ")
                return switch deed.kind {
                case .searched: "searched for " + many("pattern")
                case .read: "read " + many("file")
                case .edited: "edited " + (names ?? many("file"))
                case .ran: "ran " + many("command")
                case .artifacts: "used " + many("artifact")
                case .agents: "started " + many("agent")
                case .tools: "used " + many("tool")
                case .wants: "wants to edit " + (names ?? "")
                case .wantsRun: "wants to run " + many("command")
                }
            }
            guard let first = parts.first else { return nil }
            return ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: ", ")
        }
    }
}

extension ConversationTurns {
    // Made once: a literal is parsed again each time its line runs (`HeldRegex`).
    private static let patchFile = HeldRegex(/(?m)^(?:\[([^\r\n]+)#[0-9A-F]{4}\]|@@:open[ \t]+([^\r\n]+?))[ \t]*\r?$/)
    static let scriptFile = HeldRegex(/\*\*\* (?:Update|Add|Delete) File: ([^\\\n"]+)/)

    /// The files a patch names, each once: "*** Update File: a.swift", or an oh-my-pi's "[a.swift#1A2B]" or
    /// "@@:open a.swift", by the model it runs.
    static func files(ofPatch patch: String) -> [String] {
        let named =
            patch.hasPrefix("*** Begin Patch")
            ? patch.matches(of: scriptFile.regex).map { String($0.1) }
            : patch.matches(of: patchFile.regex).compactMap { ($0.1 ?? $0.2).map(String.init) }
        return named.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}
