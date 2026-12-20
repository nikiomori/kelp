import Core
import Foundation

/// `kelp task list|show|add|group|attach|done|reopen|cancel`: the project's tasks, `- [ ]` lines on its pages in
/// .kelp/artifacts. An agent's `add` or `group` is a proposal the person takes or not (three a turn at most), and only
/// the person closes a task line: an agent ticks the steps under one.
extension Main {
    static func tasks(_ sub: String?, _ client: RPCClient) async throws {
        let cwd = FileManager.default.currentDirectoryPath
        let pages = { try await client.call(TaskList(cwd: cwd)) }
        switch sub {
        case "list":
            let every = has("--all"), json = has("--json")
            let listed = try await pages().map { page in
                var page = page
                page.tasks = page.tasks.filter { every || $0.state == .open }
                return page
            }
            if json {
                show(listed)
                return
            }
            let lines = listed.flatMap { page in page.tasks.map { Self.row($0, page) } }
            print(lines.isEmpty ? "No open tasks." : lines.joined(separator: "\n"))
        case "show":
            let (task, page) = try await find(try await pages())
            print(Self.row(task, page))
            if let issue = task.issue { print("issue: \(issue)") }
            if page.group == true { print("group: \(page.title) (\(page.path))") }
            if let chats = task.chats { print("chats: \(chats.joined(separator: " "))") }
            if let linked = task.page {
                let path = URL(fileURLWithPath: page.path).deletingLastPathComponent().appendingPathComponent(linked)
                    .standardizedFileURL.path
                print("page: \(path)")
                let grown = try await pages().first { $0.path == path }
                for step in grown?.tasks ?? [] { print("  " + Self.row(step, nil)) }
                for file in grown?.filePaths ?? [] { print("file: \(file)") }
            }
        case "add":
            let page = flag("--page"), under = flag("--under"), issue = flag("--issue")
            guard let text = args.first, !text.hasPrefix("-") else {
                fail("task add \"<words>\" [--page <name>] [--under <heading>] [--issue <url>]")
            }
            var path: String?
            if let page {
                guard let found = try await pages().first(where: { $0.slug == page || $0.path == page }) else {
                    fail("no page \(page) with tasks (see kelp task list)")
                }
                path = found.path
            }
            let made = try await client.call(TaskAdd(cwd: cwd, path: path, under: under, text: text, issue: issue))
            let word = made.task.proposed == true ? "proposed" : "added"
            print("\(word) \(made.task.id ?? "") → \(made.task.section ?? (made.path as NSString).lastPathComponent)")
        case "group":
            let notes = flag("--notes"), files = all("--file").map { Self.absolute($0, cwd) }
            guard let title = args.first, !title.hasPrefix("-") else {
                fail("task group \"<name>\" [--notes <file>] [--file <path>]… < tasks, one a line")
            }
            guard isatty(0) == 0 else { fail("task group reads its tasks from stdin, one a line") }
            let lines = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
            guard !TaskLines.items([lines]).isEmpty else { fail("a group needs its tasks, one a line") }
            var text: String?
            if let notes {
                guard let data = FileManager.default.contents(atPath: Self.absolute(notes, cwd)) else {
                    fail("can't read \(notes)")
                }
                text = String(decoding: data, as: UTF8.self)
            }
            let page = try await client.call(
                TaskGroup(cwd: cwd, title: title, lines: [lines], notes: text, files: files.isEmpty ? nil : files))
            let word = page.tasks.first?.proposed == true ? "proposed" : "made"
            print("\(word) group \(page.slug) with \(page.tasks.count) tasks: \(page.path)")
            for task in page.tasks { print(Self.row(task, nil)) }
        case "attach":
            guard args.count >= 2, let name = args.first else { fail("task attach <id|page> <file>…") }
            let files = args.dropFirst().map { Self.absolute($0, cwd) }
            let listed = try await pages()
            let change: TaskAttach
            if let page = listed.first(where: { $0.slug == name && $0.isList != true }) {
                change = TaskAttach(path: page.path, files: files)
            } else {
                let (task, page) = try await find(listed)
                change = TaskAttach(path: page.path, task: TaskRef(task), files: files)
            }
            for copy in try await client.call(change) { print(copy) }
        case "done", "reopen", "cancel":
            let (task, page) = try await find(try await pages())
            let state: TaskState = sub == "done" ? .done : sub == "reopen" ? .open : .cancelled
            let line = try await client.call(TaskChange(path: page.path, task: TaskRef(task), state: state))
            print("\(sub == "reopen" ? "reopened" : sub == "done" ? "done" : "cancelled") \(line?.id ?? "")")
        default: misuse("task", sub)
        }
    }

    /// The task the first argument names by its id (or the start of one), and its page.
    private static func find(_ pages: [TaskPage]) async throws -> (TaskLine, TaskPage) {
        guard let prefix = args.first, !prefix.isEmpty else { fail("a task's id required (see `kelp task list`)") }
        // A line with no id yet is named by its page and line: tasks:12.
        if let colon = prefix.lastIndex(of: ":"), let n = Int(prefix[prefix.index(after: colon)...]),
            let page = pages.first(where: { $0.slug == prefix[..<colon] }),
            let task = page.tasks.first(where: { $0.line == n })
        {
            return (task, page)
        }
        let tasks = pages.flatMap(\.tasks)
        let id = unique(prefix, among: tasks.compactMap(\.id), "task") { id in tasks.first { $0.id == id }?.text ?? "" }
        for page in pages { if let task = page.tasks.first(where: { $0.id == id }) { return (task, page) } }
        fail("no task \(prefix)")
    }

    /// `path` as written on the command line, from `cwd` when relative.
    private static func absolute(_ path: String, _ cwd: String) -> String {
        URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: cwd, isDirectory: true)).standardizedFileURL.path
    }

    /// One task as a line of `list`: id, box, words, and where it is.
    static func row(_ task: TaskLine, _ page: TaskPage?) -> String {
        let box = task.state == .open ? (task.proposed == true ? "( )" : "[ ]") : task.state == .done ? "[x]" : "[-]"
        let place = page.map { [$0.slug, task.section].compactMap { $0 }.joined(separator: " › ") } ?? ""
        let name = task.id ?? page.map { "\($0.slug):\(task.line)" } ?? "-"
        return [name, box, task.title, place].filter { !$0.isEmpty }.joined(separator: "\t")
    }
}
