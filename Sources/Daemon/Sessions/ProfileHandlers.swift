import Core
import Foundation
import Integrations

// Kelp profiles (`Profiles`): which is each project's, its variables' values, its GitHub login. None is an agent's to
// call (`AgentAccess.none`): which identity a project's agents, commits and GitHub calls use is the user's to pick.

extension RepoProfiles: Handled {
    static var quick: Bool { true }
    func handle(_ setup: SessionSetup) throws -> [String: String] { try setup.profiles.projects() }
}

extension RepoSetProfile: Handled {
    static var quick: Bool { true }
    static var inOrder: Bool { true }   // two moves of one project: the last one sent stays
    func handle(_ setup: SessionSetup) throws -> [String: String] { try setup.profiles.move(id, to: profile) }
}

extension ProfileSetSecret: Handled {
    func handle(_: NoService) throws -> Done {
        guard RemoteHost.isName(name) else { throw RPCError.invalidParams("“\(name)” isn't a variable's name.") }
        let account = Profile.secretAccount(profile, name)
        if let value, !value.isEmpty { try Keychain.set(value, account: account) } else { Keychain.delete(account) }
        return Done()
    }
}

extension ProfileGitHub: Handled {
    func handle(_ setup: SessionSetup) throws -> Result {
        let account = GitHub.account(configDir: Profile.ghConfigDir(profile, home: setup.root))
        return Result(installed: account.installed, user: account.user)
    }
}

extension Methods {
    static let profileMethods: [any Answered.Type] = [
        RepoProfiles.self, RepoSetProfile.self, ProfileSetSecret.self, ProfileGitHub.self
    ]
}
