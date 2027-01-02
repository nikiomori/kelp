import AppKit
import Core
import GitKit
import TestSupport

@testable import Daemon
@_spi(Window) @testable import KelpKit

/// KelpApp code reads `Paths` (scratch, extensions, skills) and agents' folders: the process is isolated (TestIsolation).
let testHome: String = {
    _ = TestIsolation.root
    _ = PagesLeft.closed
    _ = questionsWithNoWindow
    return String(cString: getenv("KELP_HOME"))
}()

/// A question that finds no window to stand on runs a loop of its own until someone answers. Nobody does in a test program,
/// and a whole run stood still for its half hour. Here it gets a no, and the run's log says what asked: such a question
/// comes seconds after the page was closed, so the test that runs then is seldom the one that left it.
private let questionsWithNoWindow: Void = {
    guard let method = class_getInstanceMethod(NSAlert.self, #selector(NSAlert.runModal)) else { return }
    let answer: @convention(block) (NSAlert) -> Int = { alert in
        let asked = MainActor.assumeIsolated { alert.messageText }   // an alert runs on the main thread
        let callers = Thread.callStackSymbols.filter { $0.contains("Tests") }.dropFirst().prefix(8)
        print("No window for the question “\(asked)”, answered with a no")
        print(callers.joined(separator: "\n"))
        return NSApplication.ModalResponse.abort.rawValue
    }
    method_setImplementation(method, imp_implementationWithBlock(answer))
}()

/// What the app of these tests is made of. Each test module declares it once, as `@objc(TestedApp)`: a feature's own has
/// the shell and that feature alone, so that its tests are built without the others.
@MainActor protocol TestedFeatures { static var builtins: [Builtin] { get } }

extension Builtins {
    static let tested: [Builtin] = {
        guard let app = NSClassFromString("TestedApp") as? any TestedFeatures.Type else {
            preconditionFailure("no TestedApp in this test module")
        }
        return app.builtins
    }()
}

/// Agents that are installed as far as the app knows, until it's gone.
@MainActor final class KnownAgents {
    private let kept = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
    init(_ agents: [String]) {
        UserDefaults.standard.setVolatileDomain(
            kept.merging(["agents.available": agents]) { $1 }, forName: UserDefaults.argumentDomain)
    }
    func end() { UserDefaults.standard.setVolatileDomain(kept, forName: UserDefaults.argumentDomain) }
}

/// A daemon of the test's own in a short temp folder (its socket path must fit 104 bytes), a git repository with `files`
/// committed and added as its project, and an app of the test's own pointed at both. `done()` stops the daemon and
/// removes the folder.
@MainActor
final class AppRig {
    /// The app the views under test are given.
    let app: AppModel
    let root: URL, daemon: Daemon, client: RPCClient
    let repo: String, project: Repo, workspace: Worktree
    private var windows: [NSWindow] = []

    init(files: [String: String] = ["f.txt": "a\n"]) async throws {
        _ = testHome
        _ = NSApplication.shared   // a banner looks for its windows
        app = AppModel(builtins: Builtins.tested)
        root = URL(fileURLWithPath: "/tmp/kr-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        daemon = try Daemon(root: root)
        let chats = daemon.agentUsage.conversations   // ⌘P looks through them, and the user's are none of a test's
        chats.homes.withLock { [root] in $0 = (root.appendingPathComponent("projects"), root) }
        chats.otherPlaces.withLock { $0 = { [] } }
        try daemon.start()
        client = try RPCClient(socket: root.appendingPathComponent("kelp.sock").path)
        repo = root.appendingPathComponent("repo").path
        try FileManager.default.copyItem(atPath: try Self.empty.get(), toPath: repo)
        for (name, text) in files { try text.write(toFile: repo + "/" + name, atomically: true, encoding: .utf8) }
        if !files.isEmpty {
            try Git.run(["add", "."], cwd: repo, remotes: .none)
            try Git.run(["commit", "-qm", "init"], cwd: repo, remotes: .none)
        }
        project = try await client.call(RepoAdd(path: repo))
        guard let w = try await client.call(WorktreeList(repoId: project.id)).first else {
            throw RPCError.internalError("no workspace")
        }
        workspace = w
        let m = app, wb = app.workbench
        m.daemon.use(client)
        m.listen(client)
        m.repos = [project]
        m.worktrees = [workspace]
        wb.workspaceId = workspace.id
    }

    /// An empty repository, made once in a run and copied for every rig: its three git runs were a third of a rig's
    /// time. The files are committed afresh, so a commit is as new as its rig (`Git.made` reads its time).
    private static let empty: Result<String, Error> = Result {
        let repo = tmp().path
        try FileManager.default.createDirectory(atPath: repo, withIntermediateDirectories: true)
        for a in [["init", "-q", "-b", "main"], ["config", "user.email", "t@t"], ["config", "user.name", "t"]] {
            try Git.run(a, cwd: repo, remotes: .none)
        }
        return repo
    }

    func write(_ name: String, _ text: String) throws {
        try text.write(toFile: repo + "/" + name, atomically: true, encoding: .utf8)
    }
    func git(_ args: String...) throws { try Git.run(args, cwd: repo, remotes: .none) }

    /// `vc` in a window that's never shown, at that size, kept until `done()`.
    func show(_ vc: NSViewController, _ w: CGFloat, _ h: CGFloat) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: w, height: h), styleMask: [.titled], backing: .buffered, defer: true)
        window.contentViewController = vc
        windows.append(window)
    }

    func done() {
        daemon.stop()
        try? FileManager.default.removeItem(at: root)
    }
}

/// An app of the test's own that knows one project and its workspace at `repo`, and no daemon: for a test of what only
/// reads what the app holds. `AppRig` is for one that asks the daemon or reads the folder.
@MainActor
struct BareApp {
    let app = AppModel(builtins: Builtins.tested)
    let repo = "/tmp/kelp-bare/project", project: Repo, workspace: Worktree

    init() {
        _ = testHome
        project = Repo(name: "project", path: repo)
        workspace = Worktree(repoId: project.id, branch: "main", path: repo)
        app.repos = [project]
        app.worktrees = [workspace]
    }
}

/// Until what the main actor was given before now has run (a task, and the one that task began): what a check that
/// nothing happened there reads after.
@MainActor func mainActorTurns() async { for _ in 0..<2 { await Task {}.value } }
