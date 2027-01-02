import AppKit
import Core

/// Kelp profiles in the window (`Profile`): which profile each project belongs to (`projectProfiles`), and the one
/// whose projects the sidebar lists (`profile`). With one profile none of it shows: the sidebar lists every project, as
/// it did before profiles.
@MainActor
extension Arrangement {
    /// The profiles in Settings › Profiles, the default one first.
    package var profiles: [Profile] { Profile.list(stored: app.settings[SettingKeys.kelpProfiles]) }
    /// Whether profiles show anywhere (the sidebar's avatars, the title bar's, Profile ▸): once there's a second.
    @_spi(Window) public var showsProfiles: Bool { profiles.count > 1 }

    /// `id` while it names a profile, or else the default one (nil, or a profile that was deleted).
    private func listed(_ id: String?) -> String {
        id.flatMap { id in profiles.contains { $0.id == id } ? id : nil } ?? Profile.defaultId
    }
    /// The profile of project `id`: the one it was moved to, or the default one.
    @_spi(Window) public func profileId(ofProject id: String?) -> String { listed(id.flatMap { projectProfiles[$0] }) }
    /// The profile a session runs as: its project's, or for a chat outside every project (No Project), the one it was
    /// started in.
    @_spi(Window) public func profileId(of session: Session) -> String {
        let repo = app.worktree(session.worktreeId)?.repoId
        return NoProject.holds(app.repo(repo)) ? listed(session.kelpProfile) : profileId(ofProject: repo)
    }

    /// The profile `session` runs as, for what names it away from the list (a banner). Nil with one profile.
    package func profile(of session: Session) -> Profile? {
        guard showsProfiles else { return nil }
        let id = profileId(of: session)
        return profiles.first { $0.id == id }
    }
    /// That profile when the sidebar lists another one's projects, for a chat named beside the list (a count's card).
    package func otherProfile(of session: Session) -> Profile? {
        profile(of: session).flatMap { $0.id == shownProfile ? nil : $0 }
    }
    /// Where a chat's banner says it is, the profile first: "Work · Fix login · Billing". `group` nil leaves that out.
    func place(of session: Session, group: Bool = true) -> String {
        let worktree = app.worktree(session.worktreeId)
        let parts = [
            profile(of: session)?.title, group ? app.groupName(worktree) : nil, app.projectName(worktree?.repoId)
        ]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    /// The profile the sidebar lists: the one shown last while it's there, and the default one with one profile.
    @_spi(Window) public var shownProfile: String { showsProfiles ? listed(profile) : Profile.defaultId }
    /// The projects the sidebar lists: the shown profile's, and No Project, whose chats (Chats, under the projects) are
    /// every profile's.
    @_spi(Window) public var shownProjects: [Repo] {
        guard showsProfiles else { return app.projects }
        let shown = shownProfile
        return app.projects.filter { NoProject.holds($0) || profileId(ofProject: $0.id) == shown }
    }
    /// Lists profile `id`'s projects in the sidebar. What the window shows stays.
    @_spi(Window) public func showProfile(_ id: String) {
        if profile != id { profile = id }
    }
    /// Lists the profile after the one shown (`by` 1) or before it (-1), as a swipe across the sidebar does. Past the
    /// last or the first there is none.
    @_spi(Window) public func stepProfile(_ by: Int) {
        let ids = profiles.map(\.id)
        guard let at = ids.firstIndex(of: shownProfile), ids.indices.contains(at + by) else { return }
        showProfile(ids[at + by])
    }
    /// Lists the profile of what was just opened (from Quick Open, ⌃Tab, the next agent that needs you): the project's
    /// of workspace `id`. Chats outside every project are listed in every profile, so for them the sidebar stays.
    func followProfile(workspace id: String?) {
        guard showsProfiles else { return }
        let repo = app.worktree(id)?.repoId
        if !NoProject.holds(app.repo(repo)) { showProfile(profileId(ofProject: repo)) }
    }

    /// The profile a chat started in workspace `id` asks for: in No Project, the one the sidebar lists. A project's
    /// chats are its profile's (the daemon decides).
    func chatProfile(in id: String?) -> String? {
        guard showsProfiles, NoProject.holds(app.repo(app.worktree(id)?.repoId)) else { return nil }
        return shownProfile == Profile.defaultId ? nil : shownProfile
    }

    /// Moves `project` to profile `id`. Its running sessions keep the profile they started in until they end, and a
    /// banner says so, because the project also leaves the list on screen.
    @_spi(Window) public func move(project: Repo, to id: String) async {
        guard profileId(ofProject: project.id) != id,
            let bound = await app.call(RepoSetProfile(id: project.id, profile: id == Profile.defaultId ? nil : id))
        else { return }
        projectProfiles = bound
        let name = profiles.first { $0.id == id }?.title ?? id, project = app.projectName(project.id) ?? project.name
        Banner.show(
            String(
                localized:
                    "“\(project)” moved to \(name). Its new sessions start under \(name), and those running keep their profile until they end."
            ),
            action: (String(localized: "Show \(name)"), { [weak self] in self?.showProfile(id) }))
    }

    /// Puts a project just added in profile `id` (by default the one the sidebar lists), unless that's the default.
    func place(new project: String, in id: String? = nil) async {
        let id = id ?? shownProfile
        guard id != Profile.defaultId, let bound = await app.call(RepoSetProfile(id: project, profile: id)) else {
            return
        }
        projectProfiles = bound
    }
}
