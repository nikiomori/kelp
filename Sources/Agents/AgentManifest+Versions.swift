import Foundation

extension AgentManifest {
    /// The version in what an agent's `--version` printed: "claude 2.1.3 (Claude Code)" → "2.1.3".
    public static func semver(_ output: String) -> String? {
        output.firstMatch(of: /\d+\.\d+\.\d+/).map { String($0.output) }
    }

    /// The package manager that the install command needs, when it isn't one every Mac has (npm, Homebrew).
    public var installNeeds: String? {
        guard let first = install?.split(separator: " ").first.map(String.init), ["npm", "brew"].contains(first) else {
            return nil
        }
        return first
    }
}
