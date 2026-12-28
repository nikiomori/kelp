import Core
import Foundation

extension Hooks {
    /// `listens` for an agent with a settings file of its own whose menu comes after its hooks
    /// (`HookTransport.menuFollows`), which is Qwen Code: the permission's hook only tells, or its terminal would show
    /// no menu for as long as that waits for Kelp's answer. A tool's end is matched by Qwen Code's names, and the two
    /// hooks it doesn't have are left out, because it says so in a box at each start.
    static let toldOnly = listens.compactMap { listen -> Listen? in
        var listen = listen
        switch listen.hook {
        case "Elicitation", "ElicitationResult": return nil
        case "PermissionRequest": (listen.here, listen.wait) = ("waiting --no-answer", nil)
        case "PostToolUse" where listen.matcher == endsActedOn:
            listen.matcher =
                endsActedOn + "|^(run_shell_command|edit|write_file|notebook_edit|enter_worktree|exit_worktree)$"
        case "PostToolUseFailure": listen.matcher = "^run_shell_command$"
        default: break
        }
        return listen
    }

    public static func writeSettings(to url: URL, menuFollows: Bool = false) throws {
        try Paths.ensure(url.deletingLastPathComponent())
        try settingsJSON(menuFollows: menuFollows).write(to: url, atomically: true, encoding: .utf8)
    }

    /// Writes Kelp's hooks (`toldOnly`) on top of what `base` holds, into a file that stands in for `base`. Everything
    /// in `base` is kept, and its own hooks run too.
    public static func writeSettings(to url: URL, over base: URL) throws {
        guard FileManager.default.fileExists(atPath: base.path) else {
            return try writeSettings(to: url, menuFollows: true)
        }
        // When the file exists but is unreadable (root's only) or isn't plain JSON, standing in for it would drop an
        // admin's policy. So there are no hooks then, and the caller reads the screen.
        guard let data = FileManager.default.contents(atPath: base.path),
            case .object(var all)? = try? JSONDecoder().decode(JSONValue.self, from: data)
        else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: base.path])
        }
        guard
            case .object(let ours)? = try JSONDecoder().decode(
                JSONValue.self, from: Data(settingsJSON(menuFollows: true).utf8))["hooks"]
        else { return }
        var hooks: [String: JSONValue] = if case .object(let existing)? = all["hooks"] { existing } else { [:] }
        for (event, list) in ours { hooks[event] = .array((hooks[event]?.array ?? []) + (list.array ?? [])) }
        all["hooks"] = .object(hooks)
        try Paths.ensure(url.deletingLastPathComponent())
        try JSONEncoder().encode(JSONValue.object(all)).write(to: url, options: .atomic)
    }
}
