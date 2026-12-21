import Core
import Foundation

extension TaskGroup: Handled {
    static let agents = AgentAccess.acts
    var fence: Fence { Fence(writesInFolder: cwd) }

    func handle(_ store: Store) throws -> TaskPage {
        TaskLines.lock.lock()
        defer { TaskLines.lock.unlock() }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        guard !title.isEmpty else { throw RPCError.invalidParams("a group needs a name") }
        let items = TaskLines.items(lines)
        let agent = try TaskStore.agent(store)
        // The person's group may start empty: the chosen lines move into it (⌥⌘G).
        guard !items.isEmpty || agent == nil else {
            throw RPCError.invalidParams("a group needs its tasks, one a line")
        }
        let repo = try TaskStore.repo(store, repoId: repoId, cwd: cwd)
        let pages = TaskStore.pages(root: repo.path)
        var at: Double?
        if let agent {
            guard try TaskStore.ownRepo(store, agent: agent)?.id == repo.id else {
                throw RPCError.refused("an agent makes groups only in the project it works in: leave out repoId")
            }
            guard items.count <= Self.most else {
                throw RPCError.refused("a group holds \(Self.most) tasks at most: make the rest a second group")
            }
            let since = try TaskStore.turnStart(store, agent)
            guard TaskStore.proposals(pages, by: agent, since: since) < TaskAdd.proposalsPerTurn else {
                throw RPCError.refused(
                    "\(TaskAdd.proposalsPerTurn) proposals per turn: ask the person instead of proposing more")
            }
            at = Date().timeIntervalSince1970.rounded(.down)
        }
        // The files are checked before anything is written: a group is made whole or not at all.
        let sources = try TaskAttach.sources(files ?? [], agent: agent, store: store)
        try TaskStore.ensureArtifacts(root: repo.path)
        let chat = try agent.flatMap { try TaskStore.session(store, $0)?.id }
        let page = try Artifacts.create(.doc, title: title, root: repo.path, session: chat)
        var taken = Set(pages.flatMap { $0.tasks.compactMap(\.id) })
        let written = items.map { words in
            var task = TaskLine(id: TaskLines.newId(taken: taken), text: words)
            taken.insert(task.id ?? "")
            if let at {
                task.proposed = true
                task.by = agent
                task.at = at
            }
            return TaskLines.written(task)
        }
        let notes = (notes ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let text =
            "# \(title)\n\(TaskLines.groupMark)\n\n" + (notes.isEmpty ? "" : notes + "\n\n")
            + "## \(heading ?? TaskListNames.english.title)\n" + written.joined(separator: "\n") + "\n"
        try TaskStore.write(text, to: page.path)
        _ = try TaskAttach.copy(sources, into: page.deletingLastPathComponent())
        guard let made = TaskStore.pages(root: repo.path).first(where: { $0.path == page.path }) else {
            throw RPCError.internalError("the group's page vanished")
        }
        return made
    }
}

/// No folder fence: the page is in the project's own folder, as the list is. The handler holds an agent to its own
/// project's pages, and to files inside its project (`sources`).
extension TaskAttach: Handled {
    static let agents = AgentAccess.acts

    func handle(_ store: Store) throws -> [String] {
        let agent = try TaskStore.agent(store)
        if let agent { try TaskStore.ensureOwn(store, agent: agent, path: path) }
        let sources = try Self.sources(files, agent: agent, store: store)
        guard !sources.isEmpty else { throw RPCError.invalidParams("no files to attach") }
        let text = try TaskStore.read(path)
        var page = path
        if let task {
            let lines = text.components(separatedBy: "\n")
            guard let line = TaskLines.line(lines[try TaskLines.index(of: task, in: lines)]) else {
                throw TaskLines.Failure.noTask(task)
            }
            var link = line.page
            if link == nil {
                guard agent == nil else {
                    throw RPCError.refused("only the person makes a task a page: ask the person in your chat")
                }
                let grown = try TaskChange(
                    path: path, task: task, grow: grow ?? "Plan", goalLabel: goalLabel ?? "Done when"
                ).handle(store)
                link = grown?.page
            }
            guard let link else { throw RPCError.internalError("the task's page wasn't made") }
            page =
                URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent(link)
                .standardizedFileURL.path
            _ = try TaskStore.read(page)
        } else if TaskStore.isList(path) {
            throw RPCError.invalidParams("attach files to a task or a group, not to the list")
        }
        let folder = URL(fileURLWithPath: page).deletingLastPathComponent()
        // A task's link is text an agent can write, and may lead to another project; so may a link in place of `files`.
        if let agent {
            let kept = folder.appendingPathComponent(TaskLines.filesFolder)
            try TaskStore.ensureOwn(store, agent: agent, path: kept.path)
        }
        return try Self.copy(sources, into: folder)
    }

    /// The files to copy, as they really are. Each must be a file; an agent's must be inside the project it works in
    /// (its own folder or its branch's), so Kelp copies nothing the agent's own rules keep it from reading.
    static func sources(_ files: [String], agent: String?, store: Store) throws -> [String] {
        var folders: [String] = []
        if let agent {
            let worktree = try TaskStore.session(store, agent)?.worktreeId.flatMap { try store.worktree($0) }
            let repo = try TaskStore.ownRepo(store, agent: agent)
            folders = [worktree?.path, repo?.path].compactMap { $0.map(Paths.realNearest) }
        }
        return try files.map { file in
            let real = Paths.realNearest(file)
            var folder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: real, isDirectory: &folder) else {
                throw RPCError.invalidParams("no file \(file)")
            }
            guard !folder.boolValue else { throw RPCError.invalidParams("\(file) is a folder: attach its files") }
            if agent != nil, !folders.contains(where: { Paths.within(real, $0) }) {
                throw RPCError.refused(
                    "an agent attaches only files inside the project it works in: "
                        + "copy \(file) into your workspace first")
            }
            return real
        }
    }

    /// Copies `sources` into `files` of a page's `folder`, a name taken already getting a number (`call 2.vtt`).
    static func copy(_ sources: [String], into folder: URL) throws -> [String] {
        let fm = FileManager.default, kept = folder.appendingPathComponent(TaskLines.filesFolder)
        if !sources.isEmpty { try fm.createDirectory(at: kept, withIntermediateDirectories: true) }
        return try sources.map { source in
            let name = (source as NSString).lastPathComponent
            let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
            var target = kept.appendingPathComponent(name), n = 2
            while fm.fileExists(atPath: target.path) {
                target = kept.appendingPathComponent(ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)")
                n += 1
            }
            try fm.copyItem(atPath: source, toPath: target.path)
            return target.path
        }
    }
}
