import Core
import CryptoKit
import Foundation
import os

/// The editor of pages from claude.ai: fetched when the user asks (`PageEditorTool`), run while a page is open in it
/// (`PageEditorBridge`), each page in a copy of its own (`PageEditorCopy`). It gets a home folder in Kelp's, so it
/// neither finds nor writes the agents' own config, and joins no editor the user runs apart from Kelp.
final class PageEditor: Sendable {
    private struct State {
        /// By the agent's name: the editor calls an agent what its bridge says, so each agent with a page open has one.
        var bridges: [String: Task<PageEditorBridge, Error>] = [:]
        var getting: Task<Void, Error>?
        /// The open views, with the artifact's folder each shows and the agent it names.
        var views: [String: (folder: String, agent: String)] = [:]
        /// How many views of each agent's pages are about to open.
        var opening: [String: Int] = [:]
        /// Each page opened, by its copy's id, which is the editor's name for its chat.
        var pages: [String: Page] = [:]

        /// Leaves no bridge and no view, so a bridge that ends has no page to tell of it.
        mutating func takeBridges() -> [Task<PageEditorBridge, Error>] {
            defer { (bridges, views) = ([:], [:]) }
            return Array(bridges.values)
        }
    }
    private struct Page {
        /// The artifact's folder, and its record when it was opened.
        var folder: String, record: ArtifactRecord
        /// The page as the editor calls it, and its agent, for calls of the editor's tools.
        var url: String, caller: JSONValue
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let tool: PageEditorTool, data: URL
    /// Runs what starts a program.
    private let offloads: Slots
    /// Tells every client of an event.
    private let tell: @Sendable (any RPCEvent) -> Void
    /// The copies are read and written one call at a time.
    private let copying = DispatchQueue(label: "kelp.pageEditor.copies")

    /// `home` is the editor's folder in Kelp's home.
    init(
        home: URL, tool: PageEditorTool? = nil, offloads: Slots, tell: @escaping @Sendable (any RPCEvent) -> Void
    ) {
        self.offloads = offloads
        self.tool = tool ?? PageEditorTool(home: home)
        data = home.appendingPathComponent(PageEditorTool.data)
        self.tell = tell
    }

    func check() async throws -> PageEditorCheck.Result {
        try await offloads.run { [tool] in
            .init(ready: tool.isHere, bytes: tool.missing().map(\.bytes).reduce(0, +))
        }
    }

    /// Downloads the editor. Calls made while it downloads wait for the same one.
    func get() async throws {
        let (tool, tell, offloads) = (tool, tell, offloads)
        let task = state.withLock { state in
            if let getting = state.getting { return getting }
            let made = Task {
                try await tool.get(offloads) { tell(PageEditorProgress(done: $0, total: $1)) }
            }
            state.getting = made
            return made
        }
        defer { state.withLock { if $0.getting == task { $0.getting = nil } } }
        try await task.value
    }

    /// Removes the editor from this Mac, once what runs of it has saved and ended.
    func remove() async throws {
        for bridge in state.withLock({ $0.takeBridges() }) {
            do { try await bridge.value.stop() } catch { Log.rpc.notice("the page editor hadn't started") }
        }
        let (tool, home) = (tool, data.appendingPathComponent("home"))
        try await offloads.run {
            Log.rpc.attempt("ending the page editor's server") { try Self.endServer(tool, home: home) }
            try tool.remove()
        }
    }
    /// The server outlives its bridges by a minute (`environment`). Told to end, it saves what it holds first.
    private static func endServer(_ tool: PageEditorTool, home: URL) throws {
        guard let node = tool.program() else { return }
        let told = try Subprocess.run(
            [node, tool.file(of: tool.package).path, "daemon", "stop"], cwd: home.path,
            env: environment(node: node, home: home), timeLimit: 10)
        guard let pid = try JSONDecoder().decode(JSONValue.self, from: told.stdout)["stopped"]?.int else { return }
        let end = Date().addingTimeInterval(5)
        while kill(pid_t(pid), 0) == 0, Date() < end { usleep(50_000) }
    }

    func open(_ page: PageEditorOpen) async throws -> PageEditorOpen.Result {
        state.withLock { $0.opening[page.agent, default: 0] += 1 }
        defer { leave(page.agent) { $0.opening[page.agent, default: 0] -= 1 } }
        let (copy, record, changes) = try await copied(page.folder) { copy, record in
            let newer = try copy.prepare()
            return (copy, record, try Self.told(copy, record, newer: newer))
        }
        let bridge = try await running(page.agent)
        let caller: [String: JSONValue] = ["session": .string(copy.id), "workspace": .string(copy.page.path)]
        _ = try await bridge.call(
            "session.attach", .object(caller.merging(["title": .string(record.title), "status": "idle"]) { $1 }))
        let type = "open-artifacts://type/" + (copy.isCanvas ? "design" : "page")
        let adopted = try await bridge.call(
            "tools.call",
            .obj([
                "name": "Artifact", "caller": .object(caller),
                "arguments": .obj(["action": "adopt", "folder": .string(copy.page.path), "type_url": .string(type)])
            ]))
        let words = String(decoding: try JSONEncoder().encode(adopted), as: UTF8.self)
            .replacingOccurrences(of: "\\/", with: "/")
        guard let url = words.firstMatch(of: /open-artifacts:\/\/artifact\/\w+/).map({ String($0.output) }) else {
            throw RPCError.internalError(String(localized: "The page editor couldn’t open this page."))
        }
        let opened = try await bridge.call("view.open", .obj(["url": .string(url)]))
        guard let view = opened["view"]?.string, let address = opened["embed_url"]?.string else {
            throw RPCError.internalError(String(localized: "The page editor couldn’t open this page."))
        }
        state.withLock { state in
            state.views[view] = (page.folder, page.agent)
            state.pages[copy.id] = Page(folder: page.folder, record: record, url: url, caller: .object(caller))
        }
        try await look(view, dark: page.dark)
        return .init(view: view, address: address, changes: changes)
    }

    /// Tells the page who takes its comments, and Kelp's appearance.
    func look(_ view: String, dark: Bool) async throws {
        guard let agent = state.withLock({ $0.views[view]?.agent }) else { return }   // closed meanwhile
        let hello: JSONValue = .obj([
            "openArtifacts": "host_hello", "protocol": 1, "harness": .string(Self.name), "agentName": .string(agent),
            "theme": .obj(["scheme": dark ? "dark" : "light", "accent": "#8e8e93"]),
            "caps": .obj(["sessions": true, "toolbar": true, "switcher": true])
        ])
        _ = try await running(agent).call("shell.command", .obj(["view": .string(view), "command": hello]))
    }
    private static let name = "kelp"

    /// Answers the comments that were sent to the page's agent and have no answer.
    func answer(_ folder: String, _ text: String) async throws {
        let open = state.withLock { state in
            (state.views.values.first { $0.folder == folder }?.agent, state.pages.values.first { $0.folder == folder })
        }
        guard case (let agent?, let page?) = open else { return }
        let bridge = try await running(agent)
        func comments(_ arguments: [String: JSONValue]) async throws -> JSONValue {
            let all = JSONValue.object(arguments.merging(["url": .string(page.url)]) { $1 })
            return try await bridge.call(
                "tools.call", .obj(["name": "ArtifactComments", "caller": page.caller, "arguments": all]))
        }
        for thread in try await comments(["action": "read"])["threads"]?.array ?? []
        where thread["agent"]?["status"]?.string == "delivered" {
            guard let id = thread["id"] else { continue }
            _ = try await comments(["action": "reply", "thread_id": id, "text": .string(text)])
        }
    }

    func close(_ view: String) {
        guard let agent = state.withLock({ $0.views[view]?.agent }) else { return }
        leave(agent) { $0.views[view] = nil }
    }

    /// Ends the bridge of `agent` if `change` leaves it no page, open or about to be.
    private func leave(_ agent: String, _ change: @Sendable (inout State) -> Void) {
        let last = state.withLock { state -> Task<PageEditorBridge, Error>? in
            change(&state)
            let isUsed = state.opening[agent, default: 0] > 0 || state.views.values.contains { $0.agent == agent }
            return isUsed ? nil : state.bridges.removeValue(forKey: agent)
        }
        if let last { Task { try await last.value.stop() } }
    }

    /// Ends the bridges before this returns: the daemon stops next.
    func stop() {
        let bridges = state.withLock { state in
            state.getting?.cancel()
            return state.takeBridges()
        }
        guard !bridges.isEmpty else { return }
        let ended = DispatchSemaphore(value: 0)
        Task {
            for bridge in bridges {
                do { try await bridge.value.stop(now: true) } catch {
                    Log.rpc.notice("the page editor hadn't started")
                }
            }
            ended.signal()
        }
        _ = ended.wait(timeout: .now() + 2)
    }

    func changes(_ folder: String) async throws -> PageEditorChanges.Result {
        try await copied(folder) { copy, record in try Self.told(copy, record, newer: try copy.prepare()) }
    }
    func sent(_ folder: String, _ message: String) async throws {
        try await copied(folder) { copy, record in
            guard try Self.told(copy, record, newer: try copy.prepare()).message == message else { return }
            try copy.sent()
        }
    }
    func showNewer(_ folder: String) async throws { try await copied(folder) { copy, _ in try copy.showNewer() } }

    /// Runs `body` with the copy of the page in `folder`, after any other call's.
    private func copied<T: Sendable>(
        _ folder: String, _ body: @escaping @Sendable (PageEditorCopy, ArtifactRecord) throws -> T
    ) async throws -> T {
        let data = data
        return try await withCheckedThrowingContinuation { continuation in
            copying.async {
                continuation.resume(
                    with: Result {
                        let place = try Artifacts.servicePage(in: folder)
                        return try body(
                            PageEditorCopy(source: place.folder, root: place.root, data: data), place.record)
                    })
            }
        }
    }

    private static func told(
        _ copy: PageEditorCopy, _ record: ArtifactRecord, newer: Bool
    ) throws -> PageEditorChanges.Result {
        let changes = try copy.changes()
        guard !changes.isEmpty else { return .init(newer: newer) }
        let first =
            "I changed the canvas “\(record.title)” (\(record.url ?? "")) by hand, in Kelp's copy of it. Put these "
            + "changes on claude.ai with your artifact tools, and leave everything else on it as it is."
        // Aside or waiting, the user's changes are to an older version than the site's.
        let older =
            newer || copy.hasAside
            ? " It has a newer version than the one I changed: read what is there now, and put my changes into it." : ""
        let list = changes.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n\n")
        return .init(count: changes.count, message: first + older + "\n\n" + list, newer: newer)
    }

    /// The bridge for the pages of `agent`, started unless it runs.
    private func running(_ agent: String) async throws -> PageEditorBridge {
        let task = state.withLock { state in
            if let bridge = state.bridges[agent] { return bridge }
            let made = Task { try await self.start(agent) }
            state.bridges[agent] = made
            return made
        }
        do { return try await task.value } catch {
            state.withLock { if $0.bridges[agent] == task { $0.bridges[agent] = nil } }   // the next open tries again
            throw error
        }
    }

    private func start(_ agent: String) async throws -> PageEditorBridge {
        let (tool, home) = (tool, data.appendingPathComponent("home"))
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        Log.start.attempt("linking the page editor") { try tool.link(into: Self.own(home)) }
        guard let node = try await offloads.run({ tool.program() }) else {
            throw RPCError.internalError(String(localized: "The page editor isn’t on this Mac."))
        }
        let id = SHA256.hash(data: Data(agent.utf8)).prefix(4).map { String($0, radix: 16) }.joined()
        let name = "\(Self.name)-\(id)"   // a name may be in any script, and the editor takes Latin letters
        let bridge = try PageEditorBridge(
            [node, tool.file(of: tool.package).path, "harness", "--stdio", "--harness", name], cwd: home.path,
            env: Self.environment(node: node, home: home),
            asked: { [weak self] in self?.asked($0, $1) ?? .null }, ended: { [weak self] in self?.ended(agent) })
        _ = try await bridge.call(
            "hello",
            .obj([
                "harness": .string(name),
                "caps": .obj([
                    "agentName": .string(agent), "tools": "native", "wake": .obj([:]),
                    "open": .obj(["embed": "view", "origins": .array([])])
                ])
            ]))
        return bridge
    }

    /// The folder the editor keeps its files in, in its `home`.
    private static func own(_ home: URL) -> URL { home.appendingPathComponent("editor") }

    /// The editor's whole environment: a home and a port of its own, no statistics, no update by itself, and a server
    /// that ends a minute after its last page.
    static func environment(node: String, home: URL) -> [String: String] {
        [
            "PATH": (node as NSString).deletingLastPathComponent + ":/usr/bin:/bin", "HOME": home.path,
            "TMPDIR": NSTemporaryDirectory(), "OPEN_ARTIFACTS_HOME": own(home).path,
            "OPEN_ARTIFACTS_STATISTICS": "off", "OPEN_ARTIFACTS_RUNTIME_UPDATE": "off",
            "OPEN_ARTIFACTS_BROWSER": "none",
            "OPEN_ARTIFACTS_IDLE_MS": "60000", "OPEN_ARTIFACTS_PORT": "\(Unix.freePort() ?? 48_123)"
        ]
    }

    /// What the editor asks of Kelp: to hand over a comment, or to hear of a page's changes.
    private func asked(_ method: String, _ params: JSONValue) -> JSONValue {
        switch method {
        case "wake.deliver":
            guard let page = params["session"]?.string.flatMap({ id in state.withLock { $0.pages[id] } }),
                let text = PageComment.message(params["source"], page.record)
            else { return .obj(["status": "failed"]) }   // it stays in the editor's inbox
            tell(PageEditorEvent(folder: page.folder, kind: .comment, text: text))
            return .obj(["status": "delivered"])
        case "shell.event":
            if params["event"]?["openArtifacts"]?.string == "saved", params["event"]?["state"]?.string == "saved",
                let folder = params["view"]?.string.flatMap({ view in state.withLock { $0.views[view]?.folder } })
            {
                tell(PageEditorEvent(folder: folder, kind: .saved))
            }
            return .obj(["ok": true])
        default: return .obj(["opened": true])
        }
    }

    /// The bridge of `agent` has ended. With pages still open it wasn't Kelp that ended it, and their tabs hear of it.
    private func ended(_ agent: String) {
        let folders = state.withLock { state in
            let lost = state.views.filter { $0.value.agent == agent }
            for view in lost.keys { state.views[view] = nil }
            if !lost.isEmpty { state.bridges[agent] = nil }
            return Set(lost.values.map(\.folder))
        }
        for folder in folders { tell(PageEditorEvent(folder: folder, kind: .ended)) }
    }
}

extension PageEditorCheck: AsyncHandled {
    func handle(_ editor: PageEditor) async throws -> Result { try await editor.check() }
}
extension PageEditorGet: AsyncHandled {
    func handle(_ editor: PageEditor) async throws -> Done {
        try await editor.get()
        return Done()
    }
}
extension PageEditorRemove: AsyncHandled {
    func handle(_ editor: PageEditor) async throws -> Done {
        try await editor.remove()
        return Done()
    }
}
extension PageEditorOpen: AsyncHandled {
    func handle(_ editor: PageEditor) async throws -> Result { try await editor.open(self) }
}
extension PageEditorLook: AsyncHandled {
    func handle(_ editor: PageEditor) async throws -> Done {
        try await editor.look(view, dark: dark)
        return Done()
    }
}
extension PageEditorAnswer: AsyncHandled {
    func handle(_ editor: PageEditor) async throws -> Done {
        try await editor.answer(folder, text)
        return Done()
    }
}
extension PageEditorClose: AsyncHandled {
    func handle(_ editor: PageEditor) async throws -> Done {
        editor.close(view)
        return Done()
    }
}
extension PageEditorChanges: AsyncHandled {
    func handle(_ editor: PageEditor) async throws -> Result { try await editor.changes(folder) }
}
extension PageEditorSent: AsyncHandled {
    func handle(_ editor: PageEditor) async throws -> Done {
        try await editor.sent(folder, message)
        return Done()
    }
}
extension PageEditorShowNewer: AsyncHandled {
    func handle(_ editor: PageEditor) async throws -> Done {
        try await editor.showNewer(folder)
        return Done()
    }
}

extension Methods {
    static let pageEditorMethods: [any Answered.Type] = [
        PageEditorCheck.self, PageEditorGet.self, PageEditorRemove.self, PageEditorOpen.self, PageEditorLook.self,
        PageEditorAnswer.self, PageEditorClose.self, PageEditorChanges.self, PageEditorSent.self,
        PageEditorShowNewer.self
    ]
}
