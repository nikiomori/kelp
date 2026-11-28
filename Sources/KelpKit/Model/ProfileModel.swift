import AppKit
import Core

/// Kelp profiles in the window (`Profile`): which profile each project belongs to, and the one whose projects the
/// sidebar lists. With one profile none of it shows: the sidebar lists every project, as it did before profiles.
@MainActor
extension AppModel {
    /// The profiles in Settings › Profiles, the default one first.
    var kelpProfiles: [Profile] { Profile.list(stored: settings[SettingKeys.kelpProfiles]) }
    /// Whether profiles show anywhere (the sidebar's avatars, the title bar's, Profile ▸): once there's a second.
    var showsProfiles: Bool { kelpProfiles.count > 1 }

    /// `id` while it names a profile, or else the default one (nil, or a profile that was deleted).
    private func listed(_ id: String?) -> String {
        id.flatMap { id in kelpProfiles.contains { $0.id == id } ? id : nil } ?? Profile.defaultId
    }
    /// The profile of project `id`: the one it was moved to, or the default one.
    func profileId(ofProject id: String?) -> String { listed(id.flatMap { projectProfiles[$0] }) }
    /// The profile whose projects list a session: its project's, or for a chat outside every project (No Project), the
    /// one it was started in.
    func profileId(of session: Session) -> String {
        let repo = worktree(session.worktreeId)?.repoId
        return NoProject.holds(self.repo(repo)) ? listed(session.kelpProfile) : profileId(ofProject: repo)
    }

    /// The profile the sidebar lists: the one shown last while it's there, and the default one with one profile.
    var shownProfile: String { showsProfiles ? listed(arrangement.profile) : Profile.defaultId }
    /// The projects the sidebar lists: the shown profile's, and No Project, whose chats each have a profile.
    var shownProjects: [Repo] {
        guard showsProfiles else { return projects }
        let shown = shownProfile
        return projects.filter { NoProject.holds($0) || profileId(ofProject: $0.id) == shown }
    }
    /// The sessions the sidebar lists, of those it would: in No Project, only the shown profile's chats.
    func shownChats(_ sessions: [Session]) -> [Session] {
        guard showsProfiles, let loose = repos.first(where: NoProject.holds)?.id else { return sessions }
        let shown = shownProfile
        return sessions.filter { worktree($0.worktreeId)?.repoId != loose || listed($0.kelpProfile) == shown }
    }

    /// Lists profile `id`'s projects in the sidebar. What the window shows stays.
    func showProfile(_ id: String) {
        if arrangement.profile != id { arrangement.profile = id }
    }
    /// Lists the profile after the one shown (`by` 1) or before it (-1), as a swipe across the sidebar does. Past the
    /// last or the first there is none.
    func stepProfile(_ by: Int) {
        let ids = kelpProfiles.map(\.id)
        guard let at = ids.firstIndex(of: shownProfile), ids.indices.contains(at + by) else { return }
        showProfile(ids[at + by])
    }
    /// Lists the profile of what was just opened (from Quick Open, ⌃Tab, the next agent that needs you): the project's
    /// of workspace `id`, or the chat's. In No Project, without a chat, the sidebar stays.
    func followProfile(workspace id: String?, chat: Session? = nil) {
        guard showsProfiles else { return }
        if let chat { return showProfile(profileId(of: chat)) }
        let repo = worktree(id)?.repoId
        if !NoProject.holds(self.repo(repo)) { showProfile(profileId(ofProject: repo)) }
    }

    /// The profile a chat started in workspace `id` asks for: in No Project, the one the sidebar lists. A project's
    /// chats are its profile's (the daemon decides).
    func chatProfile(in id: String?) -> String? {
        guard showsProfiles, NoProject.holds(repo(worktree(id)?.repoId)) else { return nil }
        return shownProfile == Profile.defaultId ? nil : shownProfile
    }

    /// Moves `project` to profile `id`. Its running sessions keep the profile they started in until they end, and a
    /// banner says so, because the project also leaves the list on screen.
    func move(project: Repo, to id: String) async {
        guard profileId(ofProject: project.id) != id,
            let bound = await call(RepoSetProfile(id: project.id, profile: id == Profile.defaultId ? nil : id))
        else { return }
        projectProfiles = bound
        let name = kelpProfiles.first { $0.id == id }?.title ?? id, project = projectName(project.id) ?? project.name
        Banner.show(
            String(localized: "“\(project)” moved to \(name). Its new sessions start under \(name), and those running keep their profile until they end."),
            action: (String(localized: "Show \(name)"), { [weak self] in self?.showProfile(id) }))
    }

    /// Puts a project just added in profile `id` (by default the one the sidebar lists), unless that's the default.
    func place(new project: String, in id: String? = nil) async {
        let id = id ?? shownProfile
        guard id != Profile.defaultId, let bound = await call(RepoSetProfile(id: project, profile: id)) else { return }
        projectProfiles = bound
    }
}
