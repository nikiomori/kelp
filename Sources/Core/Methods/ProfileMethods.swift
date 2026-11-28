import Foundation

// Methods for Kelp profiles (Settings › Profiles): which profile each project belongs to, the values of a profile's
// variables, and its GitHub login. The list of profiles itself is a setting (`SettingKeys.kelpProfiles`).

/// Returns the Kelp profile of each project, as project id → profile id. A project not listed belongs to the default
/// profile, as does a project whose profile was deleted.
public struct RepoProfiles: InternalMethod {
    public static let name = "repo.profiles"
    public typealias Result = [String: String]
    public init() {}
}

/// Moves project `id` to Kelp profile `profile` (nil: the default profile) and returns every project's profile, as
/// `repo.profiles` does. Its new sessions start under that profile, and those running keep the one they started with.
public struct RepoSetProfile: InternalMethod {
    public static let name = "repo.setProfile"
    public typealias Result = [String: String]
    public var id: String, profile: String?
    public init(id: String, profile: String?) {
        self.id = id
        self.profile = profile
    }
}

/// Stores the value of variable `name` of Kelp profile `profile` in the login keychain, where a session of the profile
/// reads it as it starts. Without `value`, the value is deleted.
public struct ProfileSetSecret: InternalMethod {
    public static let name = "profile.setSecret"
    public typealias Result = Done
    public var profile: String, name: String, value: String?
    public init(profile: String, name: String, value: String? = nil) {
        self.profile = profile
        self.name = name
        self.value = value
    }
}

/// Returns whether gh is installed and who is signed in to it for Kelp profile `profile`, in the profile's own gh
/// folder (gh's own for the default profile), as `github.status` does for gh's own.
public struct ProfileGitHub: InternalMethod {
    public static let name = "profile.github"
    public typealias Result = GitHubStatus.Result
    public var profile: String
    public init(profile: String) { self.profile = profile }
}
