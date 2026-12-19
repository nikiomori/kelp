import Core
import Foundation
import os

/// Kelp profiles in the daemon (`Profile`): which profile each project belongs to (`daemonState` under `key`), and what
/// a session of a profile, or Kelp's own git and gh in a project of one, gets in its environment.
/// Limit: a remote project's sessions get none of it (`SessionSetup.hostEnv`): they sign in on the host.
final class Profiles: Sendable {
    static let key = "profiles.projects"
    let root: URL, store: Store, settings: SettingsStore
    /// The project → profile map as kept, read once: only `move` writes it.
    private let kept = OSAllocatedUnfairLock<[String: String]?>(initialState: nil)
    /// Each workspace folder's real path, resolved once: every git run asks which workspace holds its folder.
    /// Limit: a workspace folder later replaced by a link elsewhere keeps its old real path until kelpd restarts.
    private let reals = OSAllocatedUnfairLock<[String: String]>(initialState: [:])

    init(root: URL, store: Store, settings: SettingsStore) {
        self.root = root
        self.store = store
        self.settings = settings
        ProjectEnv.answer(for: self) { [weak self] folder in self?.kelpsOwn(in: folder) ?? [:] }
    }
    deinit { ProjectEnv.forget(self) }

    var all: [Profile] { Profile.list(stored: settings[SettingKeys.kelpProfiles]) }
    func profile(_ id: String?) -> Profile? { all.first { $0.id == (id ?? Profile.defaultId) } }

    /// Every project's profile, as project id → profile id. Projects of a profile that was deleted belong to the
    /// default one again, which isn't listed.
    func projects() throws -> [String: String] {
        let ids = Set(all.map(\.id)).subtracting([Profile.defaultId])
        return try map().filter { ids.contains($0.value) }
    }

    /// `projects()`, or none when the store can't say (logged).
    private var bound: [String: String] {
        Log.session.attempt("reading the projects' profiles") { try projects() } ?? [:]
    }

    private func map() throws -> [String: String] {
        if let map = kept.withLock({ $0 }) { return map }
        let map = try store.daemonState(Self.key, as: [String: String].self) ?? [:]
        kept.withLock { $0 = map }
        return map
    }

    /// Moves project `repo` to profile `id` (nil: the default one) and returns every project's profile.
    func move(_ repo: String, to id: String?) throws -> [String: String] {
        guard try store.repo(repo) != nil else { throw RPCError.invalidParams("No project \(repo).") }
        guard profile(id) != nil else {
            throw RPCError.invalidParams("No profile \(id ?? ""): Settings › Profiles lists them.")
        }
        var map = try projects()
        map[repo] = id == Profile.defaultId ? nil : id
        try store.setDaemonState(Self.key, map.isEmpty ? nil : map)
        let now = map
        kept.withLock { $0 = now }
        return now
    }

    /// The profile a session in workspace `worktree` starts under: its project's, or in No Project, where chats belong
    /// to no project, `asked` while it's a profile. nil is the default one.
    func of(worktree: String?, asked: String? = nil) -> String? {
        guard let worktree, let found = store.look("a workspace", { try $0.worktree(worktree) }) else { return nil }
        guard ScratchChats(root: root).holds(found.path) else { return bound[found.repoId] }
        return asked.flatMap { profile($0)?.isDefault == false ? $0 : nil }
    }

    /// The account profile that profile `id` runs `agent` under, nil for the agent's own login.
    func account(_ id: String?, agent: String) -> String? { profile(id)?.accounts?[agent] }

    /// What a session of profile `id` gets in its environment: the commit identity, GH_CONFIG_DIR (its folder made),
    /// and with `secrets` its variables, whose values `keychain` reads.
    func env(_ id: String?, secrets: Bool = true, keychain: (String) -> String? = Keychain.get) -> [String: String] {
        guard let profile = profile(id) else { return [:] }
        var env = identity(profile)
        if let dir = env["GH_CONFIG_DIR"] {
            Log.session.attempt("making profile \(profile.name)'s gh folder") {
                try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            }
        }
        for name in secrets ? profile.env ?? [] : [] {
            if let value = keychain(Profile.secretAccount(profile.id, name)) { env[name] = value }
        }
        return env
    }

    /// The commit identity and GH_CONFIG_DIR of `profile`, what Kelp's own git and gh runs get too.
    private func identity(_ profile: Profile) -> [String: String] {
        var env = profile.gitIdentity
        env["GH_CONFIG_DIR"] = Profile.ghConfigDir(profile.id, home: root)
        return env
    }

    /// What Kelp's own git and gh get in `folder`: its project's profile's identity, none outside every project. With
    /// nothing that any profile would add, it reads nothing.
    private func kelpsOwn(in folder: String) -> [String: String] {
        let all = all, map = bound
        guard !map.isEmpty || all.contains(where: { $0.isDefault && !$0.gitIdentity.isEmpty }) else { return [:] }
        let real = Paths.realNearest(folder)
        guard
            let worktree = (store.look("the workspaces") { try $0.worktrees() } ?? [])
                .filter({ Paths.within(real, realPath($0.path)) }).max(by: { $0.path.count < $1.path.count }),
            let profile = all.first(where: { $0.id == map[worktree.repoId] ?? Profile.defaultId })
        else { return [:] }
        return identity(profile)
    }

    private func realPath(_ path: String) -> String {
        if let known = reals.withLock({ $0[path] }) { return known }
        let real = Paths.realNearest(path)
        reals.withLock { $0[path] = real }
        return real
    }
}
