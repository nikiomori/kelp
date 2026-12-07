import Foundation
import TestSupport
import Testing

@testable import Core

/// The starter's list command must print one JSON object per line using only stock tools.
@Test func scaffoldedExtensionWorks() throws {
    let dir = tmp().appendingPathComponent("kx-\(UUID().uuidString.prefix(8))")
    let folder = try ExtensionFiles.scaffoldExtension(id: "files", name: nil, description: "Top-level files", in: dir)
    #expect(
        try String(contentsOf: dir.appendingPathComponent("EXTENSIONS.md"), encoding: .utf8)
            == ExtensionFiles.extensionGuide)
    #expect(ExtensionFiles.extensionGuide.hasPrefix("# Writing Kelp extensions"))   // found in Core's resource bundle
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("README.md").path))
    let m = try JSONDecoder().decode(
        JSONValue.self, from: Data(contentsOf: folder.appendingPathComponent("extension.json")))
    #expect(m["id"] == "files" && m["description"] == "Top-level files")
    let command = try #require(m["contributes"]?["panels"]?.array?.first?["list"]?["command"]?.string)

    let work = dir.appendingPathComponent("work")
    try Paths.ensure(work)
    try "hi".write(to: work.appendingPathComponent("a b.txt"), atomically: true, encoding: .utf8)
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/zsh")
    p.arguments = ["-c", command]
    p.currentDirectoryURL = work
    let out = Pipe()
    p.standardOutput = out
    try p.run()
    p.waitUntilExit()
    let rows = (String(bytes: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "").split(
        separator: "\n"
    )
    .compactMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) }
    #expect(rows == [.obj(["name": "./a b.txt", "size": 2])])

    #expect(throws: RPCError.self) {
        try ExtensionFiles.scaffoldExtension(id: "files", name: nil, description: nil, in: dir)
    }   // exists
    #expect(
        !ExtensionFiles.isValidExtensionID("Bad_ID") && !ExtensionFiles.isValidExtensionID("..")
            && ExtensionFiles.isValidExtensionID("docker.compose-2")
    )
}

@Test func openTargets() {
    #expect(IDE.uri(for: "https://x.dev/a", cwd: "/w") == "https://x.dev/a")
    #expect(IDE.uri(for: "a/b.swift", cwd: "/w") == "/w/a/b.swift")
    #expect(IDE.uri(for: "/abs/../c.swift", cwd: "/w") == "/c.swift")
    #expect(IDE.uri(for: "my file.swift:7", cwd: "/w") == "file:///w/my%20file.swift#L7")
    #expect(IDE.uri(for: "session:abc-def", cwd: "/w") == "session:abc-def")
}

@Test func droppedPathsAreBackslashEscaped() {
    #expect(ShellQuote.escapedPath("/tmp/My File's (1).png") == #"/tmp/My\ File\'s\ \(1\).png"#)
    #expect(ShellQuote.escapedPath(#"/a\b"#) == #"/a\\b"#)
    #expect(ShellQuote.escapedPath("/plain/path.txt") == "/plain/path.txt")
}

/// Workspaces of a project share its folder: `kelp open` from an agent means that agent's own workspace.
@Test func workspaceOfTheCallingAgent() {
    let dir = tmp().path
    let all = [
        Worktree(id: "w1", repoId: "r", branch: "main", path: dir),
        Worktree(id: "w2", repoId: "r", branch: "main", path: dir),
        Worktree(id: "w3", repoId: "r", branch: "main", path: "/nowhere")
    ]
    #expect(IDE.workspace(cwd: dir, among: all, own: "w2")?.id == "w2")
    #expect(IDE.workspace(cwd: dir, among: all, own: nil)?.id == "w1")
    #expect(IDE.workspace(cwd: dir, among: all, own: "w3")?.id == "w1")   // its workspace isn't here
    #expect(IDE.workspace(cwd: "/elsewhere", among: all, own: "w2") == nil)
}

/// A worktree inside the project's folder (`.claude/worktrees/x`): a command run in it means that one, not the project.
@Test func theDeepestWorkspaceHoldingTheFolderIsMeant() throws {
    let dir = tmp().appendingPathComponent("ide-\(UUID().uuidString.prefix(6))").path
    let inner = dir + "/.claude/worktrees/x"
    try FileManager.default.createDirectory(atPath: inner + "/src", withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: dir) }
    let all = [
        Worktree(id: "main", repoId: "r", branch: "main", path: dir),
        Worktree(id: "x", repoId: "r", branch: "x", path: inner)
    ]
    #expect(IDE.workspace(cwd: inner + "/src", among: all, own: nil)?.id == "x")
    #expect(IDE.workspace(cwd: inner + "/src", among: all, own: "main")?.id == "main", "its own wins")
    #expect(IDE.workspace(cwd: dir, among: all, own: nil)?.id == "main")
}

/// "Is this path in that folder" by what the paths are, not how they're spelled.
@Test func aPathIsInsideAFolderAsItReallyIs() throws {
    let base = tmp().appendingPathComponent("in-\(UUID().uuidString.prefix(6))").path
    let folder = base + "/a/b"
    try FileManager.default.createDirectory(atPath: folder + "/c", withIntermediateDirectories: true)
    try FileManager.default.createDirectory(atPath: base + "/a/bc", withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(atPath: base + "/link", withDestinationPath: folder)
    try FileManager.default.createSymbolicLink(atPath: folder + "/out", withDestinationPath: base + "/a/bc")
    defer { try? FileManager.default.removeItem(atPath: base) }
    #expect(Paths.inside(folder, folder) && Paths.inside(folder + "/", folder) && Paths.inside(folder, folder + "/"))
    #expect(Paths.inside(folder + "/c/f.txt", folder) && Paths.inside(folder + "/not/there/yet.md", folder))
    #expect(!Paths.inside(base + "/a/bc", folder) && !Paths.inside(base + "/a/bc/f.txt", folder))   // a sibling named alike
    #expect(!Paths.inside(base + "/a", folder) && !Paths.inside("/", folder))
    #expect(Paths.inside(folder + "/c/../c/f", folder) && !Paths.inside(folder + "/../bc/f", folder))   // `..` followed
    #expect(Paths.inside(base + "/link/c", folder) && Paths.inside(folder + "/c", base + "/link"))   // through a link
    #expect(Paths.inside(base + "/link/new/x.md", folder))   // through a link, not there yet
    #expect(!Paths.inside(folder + "/out/f", folder))   // a link out of the folder
    let real = try #require(Paths.real(folder)), plain = real.replacingOccurrences(of: "/private/", with: "/")
    #expect(Paths.inside(plain + "/c", real) && Paths.inside(real + "/new", plain))   // /tmp is /private/tmp
    #expect(Paths.inside("x/../y", FileManager.default.currentDirectoryPath))   // relative: from the current folder
    #expect(Paths.inside("/a/b", "/") && !Paths.inside("/", "/a"))
}

/// The daemon's placeholder is a new chat to people; a name someone gave it, or a first prompt did, stays.
@Test func aWorkspaceNobodyNamedIsANewChat() {
    func workspace(_ note: String) -> Worktree { Worktree(repoId: "r", branch: "main", path: "/p", note: note) }
    #expect(workspace("Workspace 3").isUnnamed && workspace("Workspace 3").displayName != "Workspace 3")
    #expect(!workspace("Workspace plans").isUnnamed && workspace("Workspace plans").displayName == "Workspace plans")
    #expect(!workspace("").isUnnamed && workspace("").displayName == "main")
}

/// A dropped file's name types no line break and no mark that turns text around: a newline in it would press Return in
/// the agent's prompt, and a direction mark would show a name other than the one typed.
@Test(arguments: [
    ("/tmp/a\nb.png", #"/tmp/a\ b.png"#),
    ("/tmp/a\rb", #"/tmp/a\ b"#),
    ("/tmp/report\u{202E}fdp.exe", "/tmp/reportfdp.exe"),
    ("/tmp/\u{2066}x\u{2069}\u{200E}\u{200F}", "/tmp/x")
])
func aDroppedNameTypesOnePlainLine(name: String, typed: String) {
    #expect(ShellQuote.escapedPath(name) == typed)
}
