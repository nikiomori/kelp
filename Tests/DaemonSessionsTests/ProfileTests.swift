import Agents
import Core
import Foundation
import GitKit
import Testing

@testable import Daemon
@testable import DaemonTestKit

// Kelp profiles (Settings › Profiles): the list in settings.json, which project is whose (`repo.profiles`), and what a
// session of a profile's project, and Kelp's own git there, run under.

/// Prints the variables a profile sets, then waits.
private let fake = AgentManifest(
    id: "claude", name: "Claude", command: "/bin/zsh",
    args: [
        "-c",
        #"echo "A=$CLAUDE_CONFIG_DIR N=$GIT_AUTHOR_NAME E=$GIT_COMMITTER_EMAIL G=$GH_CONFIG_DIR T=$WORK_TOKEN."; exec cat"#,
        "x"
    ])

private func setProfiles(_ c: RPCClient, _ profiles: [Profile]) async throws {
    _ = try await c.call(
        SettingsSet(key: SettingKeys.kelpProfiles.key, value: .array(try profiles.map { try JSONValue.from($0) })))
}

/// The list reads back as it was saved, the default profile first: there unsaved, or as it was changed.
@Test func theProfileListRoundTrips() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    var work = Profile(name: "Work", color: ProjectColor.teal.rawValue)
    (work.accounts, work.gitName, work.gitEmail, work.env) = (["claude": "work"], "Ada", "ada@work.example", ["KEY"])
    var home = Profile.personal
    home.name = "Home"
    let rows: [(saved: [Profile], read: [Profile], why: String)] = [
        ([], [.personal], "nothing saved: the default profile"),
        ([work], [.personal, work], "the default first, unsaved"),
        ([work, home], [home, work], "the default as it was changed, still first")
    ]
    for row in rows {
        try await setProfiles(w.c, row.saved)
        let read = SettingKeys.kelpProfiles.read(in: try await w.c.call(SettingsGet()))
        #expect(Profile.list(stored: read) == row.read, "\(row.why)")
    }
    #expect(Profile.list(stored: [.string("not a profile"), try JSONValue.from(work)]) == [.personal, work])
}

/// A project's profile is read back as it was set; a project or a profile that isn't there is refused; and deleting a
/// profile moves its projects to the default one, whose sessions then start under it.
@Test func aProjectsProfileReadsBackAndGoesWithItsProfile() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let work = Profile(name: "Work")
    #expect(try await w.c.call(RepoProfiles()) == [:])
    await #expect(throws: RPCError.self) { try await w.c.call(RepoSetProfile(id: w.repo.id, profile: work.id)) }
    try await setProfiles(w.c, [work])
    #expect(try await w.c.call(RepoSetProfile(id: w.repo.id, profile: work.id)) == [w.repo.id: work.id])
    #expect(try await w.c.call(RepoProfiles()) == [w.repo.id: work.id])
    await #expect(throws: RPCError.self) { try await w.c.call(RepoSetProfile(id: "no-such", profile: work.id)) }
    let workspace = try await firstWorkspace(w)
    #expect(try await w.c.call(SessionCreate(worktreeId: workspace.id, command: "cat")).kelpProfile == work.id)
    try await setProfiles(w.c, [])
    #expect(try await w.c.call(RepoProfiles()) == [:])
    #expect(try await w.c.call(SessionCreate(worktreeId: workspace.id, command: "cat")).kelpProfile == nil)
    try await setProfiles(w.c, [work])   // the profile back: its projects aren't, once moved
    #expect(try await w.c.call(RepoSetProfile(id: w.repo.id, profile: nil)) == [:])
    #expect(try await w.c.call(RepoProfiles()) == [:])
}

/// A session in a project of profile P, an agent's or a terminal's, runs on P's account for that agent, P's commit
/// identity, P's own gh folder and P's variables (their values from the keychain). The default profile's add none of
/// them. A session running when its project moves keeps P until it ends.
@Test func aSessionRunsUnderItsProjectsProfile() async throws {
    let w = try await world(agents: [fake])
    defer { w.d.stop() }
    let account = tmp().path + "/work-account"
    var work = Profile(id: "work-\(UUID().uuidString)", name: "Work")
    (work.accounts, work.gitName, work.gitEmail, work.env) = (
        ["claude": "work"], "Ada", "ada@work.example", ["WORK_TOKEN"]
    )
    _ = try await w.c.call(
        SettingsSet(
            key: SettingKeys.accounts.key,
            value: .array([.obj(["name": "work", "agent": "claude", "dir": .string(account)])])))
    try await setProfiles(w.c, [work])
    _ = try await w.c.call(ProfileSetSecret(profile: work.id, name: "WORK_TOKEN", value: "s3cret"))
    defer { Keychain.delete(Profile.secretAccount(work.id, "WORK_TOKEN")) }
    _ = try await w.c.call(RepoSetProfile(id: w.repo.id, profile: work.id))
    let other = try await w.c.call("repo.add", .obj(["path": .string(try makeRepo())]), as: Repo.self)
    func workspace(of repo: String) async throws -> String {
        try #require(try await w.c.call("worktree.list", as: [Worktree].self).first { $0.repoId == repo }).id
    }
    func says(_ session: Session, _ line: String) async throws -> Bool {
        try await waitFor(10) { try await w.c.call(SessionRead(id: session.id)).contains(line) }
    }
    let gh = w.root.path + "/profiles/\(work.id)/gh"
    let mine = try await w.c.call(SessionCreate(worktreeId: try await workspace(of: w.repo.id), agent: "claude"))
    #expect(mine.kelpProfile == work.id && mine.profile == "work")
    #expect(try await says(mine, "A=\(account) N=Ada E=ada@work.example G=\(gh) T=s3cret."))
    #expect(FileManager.default.fileExists(atPath: gh))
    let terminal = try await w.c.call(
        SessionCreate(
            worktreeId: try await workspace(of: w.repo.id), command: #"echo "N=$GIT_AUTHOR_NAME T=$WORK_TOKEN.""#))
    #expect(try await says(terminal, "N=Ada T=s3cret."))
    let theirs = try await w.c.call(SessionCreate(worktreeId: try await workspace(of: other.id), agent: "claude"))
    #expect(theirs.kelpProfile == nil && theirs.profile == nil)
    #expect(try await says(theirs, "G= T=."))
    let added = w.d.sessions.setup.hookedEnv(fake, try #require(try w.d.store.session(theirs.id)))
    for key in ["CLAUDE_CONFIG_DIR", "GIT_AUTHOR_NAME", "GIT_COMMITTER_EMAIL", "GH_CONFIG_DIR", "WORK_TOKEN"] {
        #expect(added[key] == nil, "the default profile sets \(key)")
    }
    _ = try await w.c.call(RepoSetProfile(id: w.repo.id, profile: nil))
    let kept = w.d.sessions.setup.hookedEnv(fake, try #require(try w.d.store.session(mine.id)))
    #expect(kept["GIT_AUTHOR_NAME"] == "Ada" && kept["GH_CONFIG_DIR"] == gh)   // a wake or a restart's start
}

/// A profile's variables are read from the keychain (here a stand-in), each by its own account, and not at all where
/// no secrets are read (a running session taken over).
@Test func aProfilesVariablesComeFromTheKeychain() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    var work = Profile(name: "Work")
    work.env = ["API_KEY", "MISSING"]
    try await setProfiles(w.c, [work])
    var asked: [String] = []
    let env = w.d.sessions.setup.profiles.env(work.id) { account in
        asked.append(account)
        return account == Profile.secretAccount(work.id, "API_KEY") ? "k" : nil
    }
    #expect(env["API_KEY"] == "k" && env["MISSING"] == nil)
    #expect(asked == [Profile.secretAccount(work.id, "API_KEY"), Profile.secretAccount(work.id, "MISSING")])
    #expect(w.d.sessions.setup.profiles.env(work.id, secrets: false) { _ in "k" }["API_KEY"] == nil)
    #expect(w.d.sessions.setup.profiles.env(Profile.defaultId) { _ in "k" }.isEmpty)
}

/// Kelp's own commit in a profile's project is by the profile's identity; in the default profile's, by git's own.
@Test func kelpsOwnCommitsInAProfilesProjectAreByItsIdentity() async throws {
    let w = try await world()
    defer { w.d.stop() }
    var work = Profile(name: "Work")
    (work.gitName, work.gitEmail) = ("Ada", "ada@work.example")
    try await setProfiles(w.c, [work])
    let workspace = try await firstWorkspace(w)
    func commit(_ text: String) async throws -> String {
        try text.write(toFile: w.repo.path + "/a.txt", atomically: true, encoding: .utf8)
        _ = try await w.c.call(GitCommit(id: workspace.id, message: text, all: true))
        return try Git.line(["log", "-1", "--format=%an <%ae> %cn"], cwd: w.repo.path, remotes: .none)
    }
    #expect(try await commit("one\n") == "t <t@t> t")
    _ = try await w.c.call(RepoSetProfile(id: w.repo.id, profile: work.id))
    #expect(try await commit("two\n") == "Ada <ada@work.example> Ada")
}

/// A chat outside every project (No Project) starts under the profile asked for while it is one, a restart keeps it,
/// and an agent's own chat there is in that agent's; a project's session is under the project's, whatever is asked.
@Test func aChatOutsideEveryProjectStartsUnderTheProfileAsked() async throws {
    let w = try await world(agents: [fake])
    defer { w.d.stop() }
    let work = Profile(name: "Work")
    try await setProfiles(w.c, [work])
    let loose = try await w.c.call(ScratchEnsure()), own = try await firstWorkspace(w)
    func start(in workspace: Worktree, asking: String?, parent: String? = nil) async throws -> Session {
        var create = SessionCreate(worktreeId: workspace.id, agent: "claude", parent: parent)
        create.kelpProfile = asking
        return try await w.c.call(create)
    }
    let rows: [(in: Worktree, asked: String?, runs: String?, why: String)] = [
        (loose, work.id, work.id, "No Project: the profile asked for"),
        (loose, nil, nil, "No Project, none asked: the default"),
        (loose, Profile.defaultId, nil, "the default asked: none kept"),
        (loose, "no-such", nil, "a profile that isn't there: the default"),
        (own, work.id, nil, "a project of the default profile: its own, not the one asked")
    ]
    for row in rows {
        #expect(try await start(in: row.in, asking: row.asked).kelpProfile == row.runs, "\(row.why)")
    }
    let chat = try await start(in: loose, asking: work.id)
    #expect(try await start(in: loose, asking: nil, parent: chat.id).kelpProfile == work.id)
    #expect(try await w.c.call(SessionRestart(id: chat.id, resume: false)).kelpProfile == work.id)
}
